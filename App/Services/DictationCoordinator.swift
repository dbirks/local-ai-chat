import Foundation
import Observation
import LACModels
import LAAudio
import LAFeatureState
import LANetworking
import LAPersistence

/// Coordinates one dictation session without putting audio or credentials in
/// observable view state. All mutable session state is MainActor-confined.
@MainActor
@Observable
public final class DictationCoordinator {
    public var phase: DictationPhase = .idle
    public var modelDisplayName: String = ""

    private let coordinator: AppCoordinator
    private let recorder: any DictationRecordingService
    private let injectedStreaming: (any ChatStreamingServicing)?

    private var stateMachine = DictationStateMachine()
    private var operationID = UUID()
    private var isStarting = false
    private var activeModelID = ""
    private var startedAt = Date()
    private var lastElapsed: TimeInterval = 0
    private var lastLevels: [Float] = Array(repeating: 0, count: 28)
    private var timerTask: Task<Void, Never>?
    private var levelsTask: Task<Void, Never>?
    private var transcriptionTask: Task<String?, Never>?

    /// The app shell currently projects partial failures through modality
    /// health. Keep a ConnectionStateMachine as the incident tracker too, so
    /// repeated failures do not create repeated notices.
    private var partialFailureState = ConnectionStateMachine()

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        self.recorder = DictationRecorderService()
        self.injectedStreaming = nil
    }

    /// Internal injection seam for unit tests and preview hosts.
    init(
        coordinator: AppCoordinator,
        recorder: any DictationRecordingService,
        streaming: any ChatStreamingServicing
    ) {
        self.coordinator = coordinator
        self.recorder = recorder
        self.injectedStreaming = streaming
    }

    public var isPresented: Bool { phase != .idle }

    private var isFailedPhase: Bool {
        if case .failed = phase { return true }
        return false
    }

    /// The timer and waveform remain visible during the transcription upload.
    var elapsed: TimeInterval {
        if case let .recording(value, _) = phase { return value }
        return lastElapsed
    }

    var waveformLevels: [Float] {
        if case let .recording(_, levels) = phase { return levels }
        return lastLevels
    }

    public func start() async {
        guard !isStarting, phase == .idle || isFailedPhase else { return }
        isStarting = true
        defer { isStarting = false }
        let isRetry = isFailedPhase

        // A failed session may still have an upload or a temporary WAV alive.
        invalidateOperation()
        let id = UUID()
        operationID = id
        await recorder.cancel()
        guard operationID == id else {
            await recorder.cancel()
            return
        }
        if Task.isCancelled {
            await cancel()
            return
        }

        guard let model = selectedDictationModel(allowDegraded: isRetry) else {
            fail("Dictation is unavailable.", shouldReport: false)
            return
        }

        activeModelID = model.id
        modelDisplayName = model.displayName
        lastElapsed = 0
        lastLevels = Array(repeating: 0, count: 28)
        stateMachine.reset()
        _ = stateMachine.start()
        phase = stateMachine.phase

        do {
            try await recorder.startRecording()
        } catch {
            guard operationID == id else {
                await recorder.cancel()
                return
            }
            await recorder.cancel()
            if Task.isCancelled {
                await cancel()
            } else {
                fail(Self.message(for: error), shouldReport: false)
            }
            return
        }

        guard operationID == id else {
            await recorder.cancel()
            return
        }
        if Task.isCancelled {
            await cancel()
            return
        }
        startedAt = Date()
        startObservers(for: id)
    }

    public func cancel() async {
        invalidateOperation()
        await recorder.cancel()
        stateMachine.reset()
        phase = .idle
        activeModelID = ""
        modelDisplayName = ""
        lastElapsed = 0
        lastLevels = Array(repeating: 0, count: 28)
    }

    public func confirmInsert() async -> String? {
        await finish()
    }

    public func confirmSendNow() async -> String? {
        await finish()
    }

    // MARK: - Recording observers

    private func startObservers(for id: UUID) {
        let levelStream = recorder.levels

        timerTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                guard self.operationID == id else { break }
                guard case .recording = self.phase else { break }
                self.updateElapsed(Date().timeIntervalSince(self.startedAt))
                do {
                    try await Task.sleep(nanoseconds: 100_000_000)
                } catch {
                    break
                }
            }
        }

        levelsTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for await levels in levelStream {
                guard !Task.isCancelled, self.operationID == id else { break }
                guard case .recording = self.phase else { break }
                self.updateLevels(levels)
            }
        }
    }

    private func updateElapsed(_ elapsed: TimeInterval) {
        guard elapsed.isFinite, elapsed >= 0 else { return }
        guard case let .recording(_, levels) = phase else { return }
        lastElapsed = elapsed
        _ = stateMachine.update(elapsed: elapsed, levels: levels)
        phase = stateMachine.phase
    }

    private func updateLevels(_ levels: [Float]) {
        guard case let .recording(elapsed, _) = phase else { return }
        let normalized = Self.normalize(levels)
        lastLevels = normalized
        _ = stateMachine.update(elapsed: elapsed, levels: normalized)
        phase = stateMachine.phase
    }

    private static func normalize(_ levels: [Float]) -> [Float] {
        let count = 28
        let recent = levels.suffix(count)
        var result = Array(repeating: Float(0), count: count - recent.count)
        result.append(contentsOf: recent.map { level in
            guard level.isFinite else { return 0 }
            return min(1, max(0, level))
        })
        return result
    }

    // MARK: - Stop and transcribe

    private func finish() async -> String? {
        // A second tap while transcribing must not upload the WAV again.
        guard case .recording = phase else { return nil }

        let id = UUID()
        operationID = id
        timerTask?.cancel()
        timerTask = nil
        levelsTask?.cancel()
        levelsTask = nil
        _ = stateMachine.transcribe()
        phase = .transcribing

        let audioURL: URL
        do {
            audioURL = try await recorder.stop()
        } catch {
            guard operationID == id else {
                await recorder.cancel()
                return nil
            }
            await recorder.cancel()
            if Task.isCancelled {
                await cancel()
            } else {
                fail(Self.message(for: error), shouldReport: false)
            }
            return nil
        }

        guard operationID == id else {
            try? FileManager.default.removeItem(at: audioURL)
            await recorder.cancel()
            return nil
        }
        if Task.isCancelled {
            try? FileManager.default.removeItem(at: audioURL)
            await cancel()
            return nil
        }

        let modelID = activeModelID
        let task = Task<String?, Never> { @MainActor [weak self] in
            defer { try? FileManager.default.removeItem(at: audioURL) }
            guard let self else { return nil }
            do {
                let text = try await self.transcribe(
                    audioFileURL: audioURL,
                    modelID: modelID
                )
                let transcript = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard self.operationID == id else { return nil }
                guard !transcript.isEmpty else {
                    self.fail("No speech was detected.", shouldReport: false)
                    return nil
                }
                return transcript
            } catch is CancellationError {
                return nil
            } catch {
                guard self.operationID == id else { return nil }
                self.fail(Self.message(for: error), shouldReport: true)
                return nil
            }
        }
        transcriptionTask = task

        let result = await task.value
        guard operationID == id else { return nil }
        if Task.isCancelled {
            await cancel()
            return nil
        }
        transcriptionTask = nil

        guard let result else {
            // Cancellation of the upload itself is not a server failure.
            if phase == .transcribing {
                stateMachine.reset()
                phase = .idle
            }
            return nil
        }
        guard phase == .transcribing else { return nil }

        _ = stateMachine.finish()
        phase = .idle
        activeModelID = ""
        markRecovered()
        return result
    }

    private func transcribe(audioFileURL: URL, modelID: String) async throws -> String {
        let streaming = try streamingService()
        return try await streaming.transcribe(
            audioFileURL: audioFileURL,
            modelID: modelID
        )
    }

    private func streamingService() throws -> any ChatStreamingServicing {
        if let injectedStreaming { return injectedStreaming }
        guard let profile = coordinator.serverProfile else {
            throw NetworkError.invalidURL("No server is configured")
        }
        return try makeLiveStreaming(for: profile)
    }

    /// Resolve the current profile and device-local Keychain secrets only when
    /// the upload is made. No credential is stored in observable state.
    private func makeLiveStreaming(for profile: ServerProfile) throws -> any ChatStreamingServicing {
        guard let baseURL = URLNormalizer.normalize(profile.baseURLString) else {
            throw NetworkError.invalidURL("No server is configured")
        }
        let assets: AssetStore
        if let existing = try? AssetStore() {
            assets = existing
        } else {
            let fallback = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "LocalAIChat-Dictation-\(UUID().uuidString)",
                    isDirectory: true
                )
            assets = try AssetStore(directory: fallback)
        }
        return LiveChatStreamingService(assetStore: assets, endpointProvider: {
            let secrets = (try? await KeychainSecretsStore().loadSecrets(for: profile.id))
                ?? ServerSecrets()
            return EndpointConfiguration(
                baseURL: baseURL,
                apiKey: secrets.apiKey.flatMap { $0.isEmpty ? nil : $0 },
                customHeaders: secrets.customHeaders
            )
        })
    }

    // MARK: - Errors and partial-feature health

    private func selectedDictationModel(allowDegraded: Bool = false) -> ResolvedModel? {
        let snapshot = coordinator.capabilitiesSnapshot
        let candidates = snapshot.models.filter { model in
            !model.isHidden && model.effectiveCapabilities.contains(.dictation)
        }
        if allowDegraded {
            if let preferredID = snapshot.modalityDefaults.dictationModelID,
               let preferred = candidates.first(where: { $0.id == preferredID }) {
                return preferred
            }
            return candidates.first
        }
        guard let modelID = snapshot.effectiveModelID(for: .dictation) else {
            return nil
        }
        return candidates.first { $0.id == modelID }
    }

    private func fail(_ message: String, shouldReport: Bool) {
        let cleaned = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedMessage = cleaned.isEmpty ? "Dictation could not be completed." : cleaned
        _ = stateMachine.fail(cleanedMessage)
        phase = stateMachine.phase
        if shouldReport { markPartialFailure(cleanedMessage) }
    }

    private static func message(for error: Error) -> String {
        let message = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return message.isEmpty ? "Dictation could not be completed." : message
    }

    private func markPartialFailure(_ message: String) {
        partialFailureState.markFeatureFailed(.dictation)
        if let health = coordinator.modelsSettingsStore.health[.dictation],
           case .degraded(_, _) = health {
            return
        }
        coordinator.modelsSettingsStore.health[.dictation] = .degraded(
            message: message,
            since: Date()
        )
        coordinator.refreshCapabilities()
    }

    private func markRecovered() {
        partialFailureState.markFeatureRecovered(.dictation)
        guard let health = coordinator.modelsSettingsStore.health[.dictation],
              case .degraded(_, _) = health else { return }
        coordinator.modelsSettingsStore.health[.dictation] = .available
        coordinator.refreshCapabilities()
    }

    private func invalidateOperation() {
        operationID = UUID()
        timerTask?.cancel()
        timerTask = nil
        levelsTask?.cancel()
        levelsTask = nil
        transcriptionTask?.cancel()
        transcriptionTask = nil
    }
}
