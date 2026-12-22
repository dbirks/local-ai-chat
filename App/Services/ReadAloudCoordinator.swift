import Foundation
import Observation
import LACModels
import LAAudio
import LAFeatureState
import LANetworking
import LAPersistence

/// Coordinates speech synthesis, playback, and the observable mini-player state.
/// The player remains the source of truth for progress and interruption changes.
@Observable
@MainActor
public final class ReadAloudCoordinator {
    public var state: ReadAloudState = .idle
    public var activeMessagePreview: String = ""
    public var isVisible: Bool { state != .idle }

    private let appCoordinator: AppCoordinator
    private let player: any ReadAloudPlayingService
    private let injectedStreaming: (any ChatStreamingServicing)?
    private var activeMessage: ChatMessage?
    private var pendingMessageID: UUID?
    private var requestGeneration = 0
    private var observationTask: Task<Void, Never>?

    public init(coordinator: AppCoordinator) {
        self.appCoordinator = coordinator
        self.player = ReadAloudPlayerService()
        self.injectedStreaming = nil
        let stream = self.player.state
        self.observationTask = Task { @MainActor [weak self] in
            for await newState in stream {
                guard let self, !Task.isCancelled else { break }
                self.apply(newState)
            }
        }
    }

    /// Protocol-based seam for deterministic tests and alternate app wiring.
    internal init(
        coordinator: AppCoordinator,
        streaming: any ChatStreamingServicing,
        player: any ReadAloudPlayingService
    ) {
        self.appCoordinator = coordinator
        self.injectedStreaming = streaming
        self.player = player
        let stream = player.state
        self.observationTask = Task { @MainActor [weak self] in
            for await newState in stream {
                guard let self, !Task.isCancelled else { break }
                self.apply(newState)
            }
        }
    }

    deinit {
        observationTask?.cancel()
    }

    /// Starts a new speech request, or resumes the paused message when the same
    /// message is tapped again. Stale requests cannot start playback after a
    /// newer request or dismissal.
    public func readAloud(message: ChatMessage) async {
        if activeMessage?.id == message.id {
            switch state {
            case .playing:
                return
            case .paused:
                await player.resume()
                return
            case .loading:
                return
            case .idle, .failed:
                break
            }
        }

        requestGeneration += 1
        let generation = requestGeneration
        pendingMessageID = message.id
        activeMessage = message
        activeMessagePreview = message.content
        state = .loading(messageID: message.id)

        // Stop the previous player before awaiting the network. The pending ID
        // makes the resulting idle notification harmless to the new request.
        await player.stop()
        guard generation == requestGeneration, !Task.isCancelled else { return }

        do {
            let text = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                throw ReadAloudCoordinatorError.emptyMessage
            }
            guard let modelID = appCoordinator.capabilitiesSnapshot.effectiveModelID(for: .speech) else {
                throw ReadAloudCoordinatorError.unavailable
            }
            let streaming = try streamingService()
            let data = try await streaming.synthesizeSpeech(
                text: message.content,
                modelID: modelID,
                voiceID: appCoordinator.preferences.modalityDefaults.speechVoiceID
            )
            guard generation == requestGeneration,
                  !Task.isCancelled,
                  pendingMessageID == message.id else { return }
            try await player.play(data: data, messageID: message.id)
            guard generation == requestGeneration else { return }
            pendingMessageID = nil
        } catch {
            guard generation == requestGeneration else { return }
            pendingMessageID = nil
            state = .failed(error.localizedDescription)
        }
    }

    public func togglePlayPause() async {
        switch state {
        case .playing:
            await player.pause()
        case .paused:
            await player.resume()
        case .failed:
            if let activeMessage {
                await readAloud(message: activeMessage)
            }
        case .idle, .loading:
            break
        }
    }

    /// Seeks to an absolute playback position in seconds, clamped to the audio.
    public func seek(to progress: Double) async {
        guard progress.isFinite, let duration = playbackDuration, duration > 0 else { return }
        let clamped = min(duration, max(0, progress))
        await player.seek(to: clamped)
    }

    public func dismiss() async {
        requestGeneration += 1
        pendingMessageID = nil
        activeMessage = nil
        activeMessagePreview = ""
        state = .idle
        await player.stop()
    }

    // MARK: - Player state observation

    private func apply(_ newState: ReadAloudState) {
        switch newState {
        case .idle:
            guard pendingMessageID == nil else { return }
            switch state {
            case .playing, .paused:
                activeMessage = nil
                activeMessagePreview = ""
                state = .idle
            default:
                break
            }
        case .loading(let id):
            guard pendingMessageID == id || activeMessage?.id == id || currentMessageID == id else {
                return
            }
            state = newState
        case .playing(let id, _, _), .paused(let id, _, _):
            guard pendingMessageID == id || activeMessage?.id == id || currentMessageID == id else {
                return
            }
            state = newState
        case .failed:
            // A failure belongs to the currently active request. Requests that
            // were superseded are filtered by their generation in readAloud.
            guard activeMessage != nil else { return }
            state = newState
        }
    }

    private var currentMessageID: UUID? {
        switch state {
        case .loading(let id), .playing(let id, _, _), .paused(let id, _, _):
            return id
        case .idle, .failed:
            return nil
        }
    }

    private var playbackDuration: Double? {
        switch state {
        case .playing(_, _, let duration), .paused(_, _, let duration):
            return duration
        case .idle, .loading, .failed:
            return nil
        }
    }

    // MARK: - Speech service

    private func streamingService() throws -> any ChatStreamingServicing {
        if let injectedStreaming { return injectedStreaming }
        guard let profile = appCoordinator.serverProfile else {
            throw ReadAloudCoordinatorError.noServer
        }
        return try makeLiveStreaming(for: profile)
    }

    /// Builds the same live speech adapter used by chat, resolving the current
    /// profile and Keychain secrets only at request time. No secret is stored in
    /// this coordinator or in its observable state.
    private func makeLiveStreaming(for profile: ServerProfile) throws -> any ChatStreamingServicing {
        guard let baseURL = URLNormalizer.normalize(profile.baseURLString) else {
            throw ReadAloudCoordinatorError.noServer
        }
        let assetStore: AssetStore
        if let existing = try? AssetStore() {
            assetStore = existing
        } else {
            let fallback = FileManager.default.temporaryDirectory
                .appendingPathComponent("LocalAIChat-ReadAloud-\(UUID().uuidString)", isDirectory: true)
            assetStore = try AssetStore(directory: fallback)
        }
        return LiveChatStreamingService(assetStore: assetStore, endpointProvider: {
            let secrets = (try? await KeychainSecretsStore().loadSecrets(for: profile.id)) ?? ServerSecrets()
            return EndpointConfiguration(
                baseURL: baseURL,
                apiKey: secrets.apiKey.flatMap { $0.isEmpty ? nil : $0 },
                customHeaders: secrets.customHeaders
            )
        })
    }
}

private enum ReadAloudCoordinatorError: LocalizedError {
    case emptyMessage
    case unavailable
    case noServer

    var errorDescription: String? {
        switch self {
        case .emptyMessage:
            return "There’s no text to read aloud"
        case .unavailable:
            return "Read aloud isn’t available"
        case .noServer:
            return "No server is configured"
        }
    }
}
