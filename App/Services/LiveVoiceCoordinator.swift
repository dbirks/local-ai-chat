import Foundation
import LACModels
import LANetworking
import LAAudio
import LAFeatureState
import LAPersistence
#if canImport(Observation)
import Observation
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if os(iOS)
import AVFoundation
#endif

/// Owns one full-duplex realtime session and its observable presentation state.
/// Network credentials are read from the existing device-local setup draft and
/// are never written to the transcript or included in error messages.
@MainActor
@Observable
public final class LiveVoiceCoordinator {
    public var phase: LiveVoicePhase = .ended
    public var orbAmplitude: Float = 0
    public var liveUserCaption: String = ""
    public var liveAssistantCaption: String = ""
    public var isMuted: Bool = false
    public var isPaused: Bool = false
    public var errorMessage: String?

    private let coordinator: AppCoordinator
    private var audio: (any RealtimeAudioTransportService)?
    private var realtimeClient: RealtimeClient?
    private var realtimeSession: URLSession?
    private var sessionTasks: [Task<Void, Never>] = []
    private var sessionID = UUID()
    private var isSessionReady = false
    private var pendingInput = Data()
    private var sessionConversationID: UUID?
    private var sessionModelID: String?

    private var turnUserText = ""
    private var turnAssistantText = ""
    private var turnFinalized = false
    private var ignoreResponseCompletion = false
    private var outputMetering = AudioMetering()
    private let turnPersistence = LiveVoiceTranscriptPersistence()

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    private var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    // MARK: - Session controls

    public func startSession() async {
        guard phase == .ended || isFailed else { return }

        if isFailed {
            await finalizeCurrentTurn()
        }
        await resetTransport()
        sessionID = UUID()
        let id = sessionID
        phase = .connecting
        orbAmplitude = 0
        liveUserCaption = ""
        liveAssistantCaption = ""
        isMuted = false
        isPaused = false
        errorMessage = nil
        turnUserText = ""
        turnAssistantText = ""
        turnFinalized = false
        ignoreResponseCompletion = false
        outputMetering.reset()
        isSessionReady = false
        pendingInput.removeAll()

        guard let configuration = voiceConfiguration() else {
            let message = "Choose a realtime model and server before starting live voice."
            phase = .failed(message)
            errorMessage = message
            return
        }

        let chat = coordinator.chatSessionStore
        if chat.activeConversation == nil {
            await chat.startNewChat(isPrivate: true)
        }
        guard let conversation = chat.activeConversation, !chat.isReadOnly else {
            let message = "Live voice needs an editable conversation."
            phase = .failed(message)
            errorMessage = message
            return
        }
        sessionConversationID = conversation.id
        sessionModelID = configuration.modelID

        guard let audio = makeAudio() else {
            let message = "Live voice isn’t available on this device."
            phase = .failed(message)
            errorMessage = message
            return
        }
        self.audio = audio

        do {
            try await audio.start()
            guard id == sessionID else {
                await audio.stop()
                return
            }
            let connection = try await openRealtime(configuration: configuration)
            guard id == sessionID else {
                await connection.client.close()
                connection.session?.finishTasksAndInvalidate()
                await audio.stop()
                return
            }
            realtimeClient = connection.client
            realtimeSession = connection.session
            startConsumers(session: id, client: connection.client, audio: audio)
        } catch {
            await audio.stop()
            await fail(connectionErrorMessage(error), session: id)
        }
    }

    public func toggleMute() async {
        guard phase != .ended, !isFailed else { return }
        let id = sessionID
        isMuted.toggle()
        if isMuted { pendingInput.removeAll() }
        await audio?.setMuted(isMuted)
        guard id == sessionID else { return }

        if isPaused || phase == .paused {
            phase = .paused
        } else if isMuted {
            if phase != .connecting { phase = .muted }
        } else if phase == .muted {
            phase = isSessionReady ? .listening : .connecting
        }
    }

    public func togglePause() async {
        guard phase != .ended, !isFailed else { return }
        let id = sessionID
        isPaused.toggle()

        if isPaused {
            phase = .paused
            pendingInput.removeAll()
            audio?.flushPlayback()
            await audio?.pause()
            guard id == sessionID else { return }
            await realtimeClient?.cancelResponse()
            guard id == sessionID else { return }
            orbAmplitude = 0
        } else {
            await audio?.resume()
            guard id == sessionID else { return }
            if !isSessionReady {
                phase = .connecting
            } else {
                phase = isMuted ? .muted : .listening
            }
        }
    }

    public func endSession() async {
        guard phase != .ended else { return }
        await finalizeCurrentTurn()
        await resetTransport()
        phase = .ended
        orbAmplitude = 0
        isMuted = false
        isPaused = false
        errorMessage = nil
        sessionConversationID = nil
        sessionModelID = nil
        turnUserText = ""
        turnAssistantText = ""
        turnFinalized = false
        ignoreResponseCompletion = false
    }

    // MARK: - Realtime and audio consumers

    private func startConsumers(
        session: UUID,
        client: RealtimeClient,
        audio: any RealtimeAudioTransportService
    ) {
        let input = audio.inputAudio
        let levels = audio.amplitude

        let eventTask = Task { @MainActor [weak self] in
            let eventStream = await client.events
            for await event in eventStream {
                guard let self, self.sessionID == session else { break }
                await self.handle(event, session: session, client: client, audio: audio)
            }
        }
        let inputTask = Task { @MainActor [weak self] in
            for await data in input {
                guard let self, self.sessionID == session else { break }
                guard !self.isPaused, !self.isMuted else { continue }
                if !self.isSessionReady {
                    self.pendingInput.append(data)
                    // Bound negotiation buffering to five seconds of 24 kHz
                    // mono PCM16; older audio is less useful than live audio.
                    if self.pendingInput.count > 240_000 {
                        self.pendingInput.removeFirst(self.pendingInput.count - 240_000)
                    }
                    continue
                }
                do {
                    try await self.flushPendingInput(client: client)
                    try await client.appendAudio(pcm16Data: data)
                } catch RealtimeClientError.sessionNotReady {
                    // The microphone can produce a few chunks before the
                    // server finishes its session negotiation.
                    continue
                } catch {
                    await self.fail("Live voice audio couldn’t be sent.", session: session)
                    break
                }
            }
        }
        let amplitudeTask = Task { @MainActor [weak self] in
            for await value in levels {
                guard let self, self.sessionID == session else { break }
                guard self.phase != .speaking, self.phase != .paused, self.phase != .muted else {
                    continue
                }
                self.orbAmplitude = min(1, max(0, value))
            }
        }
        sessionTasks = [eventTask, inputTask, amplitudeTask]
    }

    private func handle(
        _ event: RealtimeEvent,
        session: UUID,
        client: RealtimeClient,
        audio: any RealtimeAudioTransportService
    ) async {
        guard session == sessionID else { return }

        switch event {
        case .connected:
            // Audio remains gated until session.updated, not this socket event.
            break
        case .sessionReady:
            isSessionReady = true
            if phase == .connecting {
                phase = isPaused ? .paused : (isMuted ? .muted : .listening)
            }
            if !isPaused, !isMuted {
                do {
                    try await flushPendingInput(client: client)
                } catch {
                    await fail("Live voice audio couldn’t be sent.", session: session)
                    return
                }
                guard session == sessionID else { return }
            }
        case .userSpeechStarted:
            guard !isPaused, !isMuted, phase != .paused, phase != .muted else { return }
            // This is deliberately synchronous: scheduled playback must stop
            // before cancellation or transcript work gets a chance to await.
            audio.flushPlayback()
            orbAmplitude = 0
            outputMetering.reset()
            let interrupted = phase == .speaking || phase == .thinking
            if interrupted {
                phase = .listening
                ignoreResponseCompletion = true
                await client.cancelResponse()
                guard session == sessionID else { return }
                if !turnFinalized {
                    await finalizeTurn(includeAssistant: false)
                    guard session == sessionID else { return }
                }
                beginNewTurn()
            } else if turnFinalized {
                beginNewTurn()
            }
        case .userTranscriptDelta(let delta):
            guard !delta.isEmpty else { return }
            if turnFinalized { beginNewTurn() }
            turnUserText += delta
            liveUserCaption += delta
            if !isPaused, !isMuted, phase != .paused, phase != .muted {
                phase = .thinking
            }
        case .assistantTranscriptDelta(let delta):
            guard !delta.isEmpty else { return }
            if turnFinalized { beginNewTurn() }
            turnAssistantText += delta
            liveAssistantCaption += delta
            if !isPaused, !isMuted, phase != .paused, phase != .muted {
                phase = .speaking
            }
        case .assistantAudioDelta(let data):
            guard !data.isEmpty, !isPaused else { return }
            if turnFinalized { beginNewTurn() }
            await audio.enqueuePlayback(data)
            guard session == sessionID else { return }
            orbAmplitude = outputMetering.append(pcm16Data: data)
            if !isMuted, phase != .paused, phase != .muted {
                phase = .speaking
            }
        case .responseCompleted:
            if ignoreResponseCompletion {
                ignoreResponseCompletion = false
                return
            }
            await finalizeTurn(includeAssistant: true)
            guard session == sessionID else { return }
            outputMetering.reset()
            orbAmplitude = 0
            if !isPaused, !isMuted, phase != .paused, phase != .muted {
                phase = .listening
            }
        case .error:
            await fail("Live voice isn’t responding. Try again.", session: session)
        case .disconnected:
            if phase != .ended {
                await fail("Live voice disconnected. Try again.", session: session)
            }
        }
    }

    // MARK: - Transcript turns

    private func finalizeCurrentTurn() async {
        if !turnFinalized {
            if turnUserText.isEmpty { turnUserText = liveUserCaption }
            if turnAssistantText.isEmpty { turnAssistantText = liveAssistantCaption }
        }
        await finalizeTurn(includeAssistant: true)
    }

    private func finalizeTurn(includeAssistant: Bool) async {
        guard !turnFinalized else { return }
        let id = sessionID
        turnFinalized = true

        let userText = Self.trimmed(turnUserText)
        let assistantText = includeAssistant ? Self.trimmed(turnAssistantText) : ""
        guard let conversationID = sessionConversationID else { return }
        let chat = coordinator.chatSessionStore
        var conversation: Conversation
        if let stored = chat.conversations.first(where: { $0.id == conversationID }) {
            conversation = stored
        } else if let active = chat.activeConversation, active.id == conversationID {
            conversation = active
        } else {
            return
        }

        var messages: [ChatMessage] = []
        if !userText.isEmpty {
            messages.append(ChatMessage(
                conversationID: conversationID,
                role: .user,
                content: userText,
                status: .sent
            ))
        }
        if !assistantText.isEmpty {
            messages.append(ChatMessage(
                conversationID: conversationID,
                role: .assistant,
                content: assistantText,
                modelID: sessionModelID,
                status: .sent
            ))
        }
        guard !messages.isEmpty else { return }

        conversation.updatedAt = Date()
        appendMessages(messages, to: conversation)
        let saved = await turnPersistence.saveTurn(messages: messages, conversation: conversation)
        guard id == sessionID else { return }
        if !saved {
            errorMessage = "Live voice transcript couldn’t be saved."
            chat.errorMessage = errorMessage
        }
    }

    private func appendMessages(_ messages: [ChatMessage], to conversation: Conversation) {
        let chat = coordinator.chatSessionStore
        let sidebar = coordinator.sidebarStore
        let updated = conversation

        if let index = chat.conversations.firstIndex(where: { $0.id == conversation.id }) {
            chat.conversations[index] = updated
        } else {
            chat.conversations.append(updated)
        }
        if chat.activeConversation?.id == conversation.id {
            chat.activeConversation = updated
            let ids = Set(chat.messages.map(\.id))
            chat.messages.append(contentsOf: messages.filter { !ids.contains($0.id) })
            sidebar.messagesByConversation[conversation.id] = chat.messages
        } else {
            var stored = sidebar.messagesByConversation[conversation.id] ?? []
            let ids = Set(stored.map(\.id))
            stored.append(contentsOf: messages.filter { !ids.contains($0.id) })
            sidebar.messagesByConversation[conversation.id] = stored
        }
        sidebar.upsertConversation(updated)
    }

    private func beginNewTurn() {
        turnUserText = ""
        turnAssistantText = ""
        liveUserCaption = ""
        liveAssistantCaption = ""
        turnFinalized = false
        orbAmplitude = 0
    }

    // MARK: - Configuration and teardown

    private struct VoiceConfiguration {
        let host: String
        let modelID: String
        let voiceID: String
        let profile: ServerProfile?
    }

    private func voiceConfiguration() -> VoiceConfiguration? {
        let profile = coordinator.serverProfile
            ?? coordinator.setupStore.serverProfile
            ?? coordinator.modelsSettingsStore.serverProfile
        let defaults = coordinator.modelsSettingsStore.modalityDefaults
        let modelID = Self.nonempty(defaults.realtimeModelID)
            ?? coordinator.capabilitiesSnapshot.effectiveModelID(for: .realtime)
            ?? coordinator.modelsSettingsStore.resolvedModels.first {
                !$0.isHidden && $0.effectiveCapabilities.contains(.realtime)
            }?.id
        let host = Self.nonempty(profile?.baseURLString)
            ?? Self.nonempty(coordinator.modelsSettingsStore.baseURLString)
            ?? Self.nonempty(coordinator.setupStore.addressInput)
        guard let host, let modelID else { return nil }
        return VoiceConfiguration(
            host: host,
            modelID: modelID,
            voiceID: Self.nonempty(defaults.realtimeVoiceID) ?? "alloy",
            profile: profile
        )
    }

    private func openRealtime(configuration: VoiceConfiguration) async throws -> (
        client: RealtimeClient,
        session: URLSession?
    ) {
        guard let baseURL = URLNormalizer.normalize(configuration.host),
              let endpoint = RealtimeClient.realtimeURL(
                host: baseURL.absoluteString,
                modelID: configuration.modelID
              ) else {
            throw RealtimeClientError.invalidURL
        }
        try ATSGuard.validateTransportSecurity(for: endpoint)
        let secrets = await connectionSecrets(profile: configuration.profile)
        let apiKey = secrets.apiKey.flatMap { $0.isEmpty ? nil : $0 }

        #if canImport(Darwin) && canImport(Security)
        if let host = endpoint.host {
            let port = endpoint.port ?? (endpoint.scheme?.lowercased() == "ws" ? 80 : 443)
            let pinStore = TLSPinStore(pins: secrets.tlsPins)
            // Live voice never silently accepts a new or changed pin. A
            // self-signed certificate therefore needs the explicit setup flow.
            let delegate = ServerTrustDelegate(host: host, port: port, pinStore: pinStore)
            let session = URLSession(
                configuration: .ephemeral,
                delegate: delegate,
                delegateQueue: nil
            )
            do {
                let client = try await RealtimeClient.connect(
                    host: endpoint.absoluteString,
                    modelID: configuration.modelID,
                    voice: configuration.voiceID,
                    apiKey: apiKey,
                    customHeaders: secrets.customHeaders,
                    session: session
                )
                return (client, session)
            } catch {
                session.finishTasksAndInvalidate()
                throw error
            }
        }
        #endif

        let client = try await RealtimeClient.connect(
            host: endpoint.absoluteString,
            modelID: configuration.modelID,
            voice: configuration.voiceID,
            apiKey: apiKey,
            customHeaders: secrets.customHeaders
        )
        return (client, nil)
    }

    private func connectionSecrets(profile: ServerProfile?) async -> ServerSecrets {
        var result = ServerSecrets(
            apiKey: coordinator.setupStore.apiKey,
            customHeaders: coordinator.setupStore.customHeaders
        )
        #if canImport(Security)
        if let profile {
            if let stored = try? await KeychainSecretsStore().loadSecrets(for: profile.id) {
                var merged = stored
                if merged.apiKey == nil || merged.apiKey?.isEmpty == true {
                    merged.apiKey = result.apiKey
                }
                if merged.customHeaders.isEmpty {
                    merged.customHeaders = result.customHeaders
                }
                result = merged
            }
        }
        #endif
        return result
    }

    private func resetTransport() async {
        sessionID = UUID()
        isSessionReady = false
        pendingInput.removeAll()
        for task in sessionTasks { task.cancel() }
        sessionTasks.removeAll()

        let oldClient = realtimeClient
        let oldAudio = audio
        let oldSession = realtimeSession
        realtimeClient = nil
        audio = nil
        realtimeSession = nil

        if let oldClient { await oldClient.close() }
        oldSession?.finishTasksAndInvalidate()
        oldAudio?.flushPlayback()
        if let oldAudio { await oldAudio.stop() }
        orbAmplitude = 0
    }

    private func fail(_ message: String, session: UUID) async {
        guard session == sessionID else { return }
        errorMessage = message
        phase = .failed(message)
        isMuted = false
        isPaused = false
        await resetTransport()
    }

    private func flushPendingInput(client: RealtimeClient) async throws {
        guard !pendingInput.isEmpty else { return }
        let data = pendingInput
        pendingInput.removeAll()
        try await client.appendAudio(pcm16Data: data)
    }

    private func makeAudio() -> (any RealtimeAudioTransportService)? {
        #if os(iOS)
        return RealtimeAudioEngineService()
        #else
        return nil
        #endif
    }

    private func connectionErrorMessage(_ error: Error) -> String {
        if let audioError = error as? AudioServiceError {
            switch audioError {
            case .microphonePermissionDenied:
                return "Microphone access is needed for live voice."
            default:
                return "Couldn’t start the live voice microphone."
            }
        }
        if let realtimeError = error as? RealtimeClientError {
            switch realtimeError {
            case .invalidURL:
                return "The server address isn’t valid."
            case .unsupportedPlatform:
                return "Live voice isn’t available on this device."
            default:
                return "Couldn’t connect to live voice."
            }
        }
        // URLSession and server errors can contain request metadata. Keep the
        // presentation generic rather than risking credential disclosure.
        return "Couldn’t connect to live voice."
    }

    private static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func nonempty(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }
}

/// Writes only finalized transcript messages. The app factory keeps its own
/// persistence adapter private; this small repository uses the same on-disk
/// database path, while UI-test launchers retain their in-memory transcript.
private actor LiveVoiceTranscriptPersistence {
    private var repository: ChatRepository?
    private var databaseManager: DatabaseManager?
    private var didAttemptPreparation = false

    func saveTurn(messages: [ChatMessage], conversation: Conversation) async -> Bool {
        guard !messages.isEmpty else { return true }
        if ProcessInfo.processInfo.arguments.contains("-UITestMockURL") { return true }

        if !didAttemptPreparation {
            didAttemptPreparation = true
            let support = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? FileManager.default.temporaryDirectory
            let url = support
                .appendingPathComponent("LocalAIChat", isDirectory: true)
                .appendingPathComponent("localaichat.sqlite")
            do {
                let manager = try DatabaseManager(databaseURL: url)
                databaseManager = manager
                repository = ChatRepository(databaseManager: manager)
            } catch {
                repository = nil
            }
        }

        guard let repository else { return false }
        do {
            try await repository.saveConversation(conversation)
            try await repository.saveMessages(messages)
            return true
        } catch {
            return false
        }
    }
}
