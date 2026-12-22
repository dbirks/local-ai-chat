import Foundation
import LACModels
import LANetworking
import LAPersistence
import LAFeatureState
#if canImport(CloudKit)
import CloudKit
#endif

// MARK: - Live discovery

/// Bridges `LAFeatureState.DiscoveryServicing` to the real `DiscoveryClient`,
/// adding app-level ATS enforcement and explicit TOFU self-signed-certificate
/// handling. Untrusted certificates surface as a
/// `SelfSignedCertificateChallenge` the setup screen can review and approve;
/// approved pins are offered back through `pinSaver` for Keychain storage.
public struct LiveDiscoveryService: DiscoveryServicing, Sendable {
    /// Supplies the device-local TLS pins for the origin being probed.
    public typealias PinLoader = @Sendable () async -> [String: TLSPinRecord]
    /// Persists a newly or explicitly re-trusted certificate pin.
    public typealias PinSaver = @Sendable (TLSPinRecord) async -> Void

    private let pinLoader: PinLoader?
    private let pinSaver: PinSaver?

    public init(
        pinLoader: PinLoader? = nil,
        pinSaver: PinSaver? = nil
    ) {
        self.pinLoader = pinLoader
        self.pinSaver = pinSaver
    }

    public func testConnection(
        baseURL: String,
        apiKey: String?,
        headers: [HTTPHeaderPair],
        trustPin: Bool
    ) async throws -> DiscoverySummary {
        guard let url = URLNormalizer.normalize(baseURL) else {
            throw NetworkError.invalidURL(baseURL)
        }
        // App-level runtime guard: plain HTTP is only allowed for private,
        // loopback, link-local, or .local hosts. The app ships
        // NSAllowsArbitraryLoads because Tailscale CGNAT space sits outside
        // NSAllowsLocalNetworking, so this guard is the real policy.
        try ATSGuard.validateTransportSecurity(for: url)

        let config = EndpointConfiguration(baseURL: url, apiKey: apiKey, customHeaders: headers)
        guard let scheme = url.scheme?.lowercased(), scheme == "https", let host = url.host
        else {
            // Plain HTTP never presents a TLS challenge.
            let result = try await DiscoveryClient().discover(config: config)
            return Self.summary(from: result, normalizedURL: url)
        }

        let port = url.port ?? 443
        let capture = ChallengeCapture()
        let pins = await pinLoader?() ?? [:]
        let pinStore = TLSPinStore(pins: pins)
        let decisionHandler: ServerTrustDelegate.PinDecisionHandler = { evaluation in
            capture.record(evaluation)
            guard trustPin else { return false }
            // The setup screen only passes trustPin after the user has
            // explicitly reviewed and approved this exact fingerprint.
            guard let pinSaver else { return true }
            switch evaluation {
            case .unpinned(let challengeHost, let challengePort, let fingerprint, let subject):
                await pinSaver(Self.pinRecord(
                    host: challengeHost,
                    port: challengePort,
                    fingerprint: fingerprint,
                    subject: subject
                ))
            case .mismatch(let challengeHost, let challengePort, _, let actual):
                await pinSaver(Self.pinRecord(
                    host: challengeHost,
                    port: challengePort,
                    fingerprint: actual,
                    subject: nil
                ))
            case .matched:
                break
            }
            return true
        }
        let delegate = ServerTrustDelegate(
            host: host,
            port: port,
            pinStore: pinStore,
            decisionHandler: decisionHandler
        )
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        do {
            let transport = URLSessionHTTPTransport(session: session)
            let result = try await DiscoveryClient(transport: transport).discover(config: config)
            return Self.summary(from: result, normalizedURL: url)
        } catch {
            if let evaluation = capture.take() {
                switch evaluation {
                case .unpinned(let challengeHost, let challengePort, let fingerprint, let subject):
                    throw SelfSignedCertificateChallenge(
                        host: challengeHost,
                        port: challengePort,
                        fingerprintSHA256: fingerprint,
                        subjectSummary: subject
                    )
                case .mismatch(let challengeHost, let challengePort, let expected, let actual):
                    throw SelfSignedCertificateChallenge(
                        host: challengeHost,
                        port: challengePort,
                        fingerprintSHA256: actual,
                        subjectSummary: "The certificate changed (previously pinned: \(expected))"
                    )
                case .matched:
                    break
                }
            }
            throw error
        }
    }

    // MARK: - Helpers

    private static func summary(from result: DiscoveryResult, normalizedURL: URL) -> DiscoverySummary {
        DiscoverySummary(
            baseURLString: normalizedURL.absoluteString,
            latencyMs: result.latencyMs,
            models: result.models,
            suggestedDisplayNames: result.suggestedDisplayNames
        )
    }

    private static func pinRecord(
        host: String,
        port: Int,
        fingerprint: String,
        subject: String?
    ) -> TLSPinRecord {
        TLSPinRecord(
            host: host,
            port: port,
            fingerprintSHA256: fingerprint,
            target: .leafDER,
            subjectSummary: subject
        )
    }
}

/// Records the TLS evaluation that caused a challenge cancellation so the
/// failure can be surfaced as an explicit `SelfSignedCertificateChallenge`
/// with its fingerprint and subject for user review.
private final class ChallengeCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var evaluation: TLSPinEvaluation?

    func record(_ evaluation: TLSPinEvaluation) {
        lock.lock()
        self.evaluation = evaluation
        lock.unlock()
    }

    func take() -> TLSPinEvaluation? {
        lock.lock()
        defer { lock.unlock() }
        let current = evaluation
        evaluation = nil
        return current
    }
}

// MARK: - Live chat streaming

/// Bridges `LAFeatureState.ChatStreamingServicing` to `OpenAIClient` and
/// caches generated images through `AssetStore`. Endpoint configuration is
/// resolved per request from the persisted profile and device-local secrets,
/// so no credential is ever stored inside this service.
public struct LiveChatStreamingService: ChatStreamingServicing, Sendable {
    /// Supplies fresh, non-secret endpoint configuration (base URL, API key,
    /// custom headers) for one request.
    public typealias EndpointProvider = @Sendable () async throws -> EndpointConfiguration

    private let client: OpenAIClient
    private let assetStore: AssetStore
    private let endpointProvider: EndpointProvider

    public init(
        client: OpenAIClient = OpenAIClient(),
        assetStore: AssetStore,
        endpointProvider: @escaping EndpointProvider
    ) {
        self.client = client
        self.assetStore = assetStore
        self.endpointProvider = endpointProvider
    }

    public func streamReply(
        conversationID: UUID,
        messages: [ChatMessage],
        modelID: String
    ) -> AsyncThrowingStream<ChatStreamChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let config = try await endpointProvider()
                    let imageData = await resolvedImageData(for: messages)
                    let requestMessages = MessageContentBuilder.build(
                        messages: messages,
                        imageData: imageData
                    )
                    let stream = await client.streamChat(
                        config: config,
                        modelID: modelID,
                        messages: requestMessages
                    )
                    for try await event in stream {
                        switch event {
                        case .reasoningDelta(let text):
                            continuation.yield(.reasoningDelta(text))
                        case .contentDelta(let text):
                            continuation.yield(.contentDelta(text))
                        case .usage, .finished:
                            // Usage accounting and the terminal event belong
                            // to the store; the token stream ends naturally.
                            break
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func generateImage(prompt: String, modelID: String) async throws -> GeneratedImagePayload {
        let config = try await endpointProvider()
        let result = try await client.generateImage(config: config, modelID: modelID, prompt: prompt)
        let assetID = UUID().uuidString.lowercased()
        try await assetStore.saveAsset(result.imageData, assetID: assetID)
        return GeneratedImagePayload(localAssetID: assetID, revisedPrompt: result.revisedPrompt)
    }

    public func transcribe(audioFileURL: URL, modelID: String) async throws -> String {
        let config = try await endpointProvider()
        return try await client.transcribe(
            config: config,
            modelID: modelID,
            audioFileURL: audioFileURL
        )
    }

    public func synthesizeSpeech(text: String, modelID: String, voiceID: String) async throws -> Data {
        let config = try await endpointProvider()
        let voice = voiceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "alloy"
            : voiceID
        // MediaClient sanitizes Markdown, code, and thinking blocks before
        // the speech request and falls back from mp3 to wav automatically.
        return try await client.synthesizeSpeech(
            config: config,
            modelID: modelID,
            input: text,
            voice: voice
        )
    }

    /// Resolves image attachment bytes from the asset store so vision
    /// attachments ride along as data URLs. Missing bytes are skipped.
    private func resolvedImageData(for messages: [ChatMessage]) async -> [String: Data] {
        var resolved: [String: Data] = [:]
        for message in messages {
            for attachment in message.attachments where attachment.kind == .image {
                let key = attachment.localAssetID
                guard !key.isEmpty, resolved[key] == nil else { continue }
                if let data = try? await assetStore.load(assetID: key), !data.isEmpty {
                    resolved[key] = data
                }
            }
        }
        return resolved
    }
}

// MARK: - Live persistence

/// Bridges `LAFeatureState.PersistenceServicing` to `ChatRepository` (GRDB)
/// and the device-local `SecretsStore`. Secrets are keyed by the server
/// profile UUID and never enter SQLite, CloudKit, or logs.
public actor LivePersistenceService: PersistenceServicing {
    private let repository: ChatRepository
    private let secrets: any SecretsStore

    public init(repository: ChatRepository, secrets: any SecretsStore) {
        self.repository = repository
        self.secrets = secrets
    }

    public func loadServerProfile() async throws -> ServerProfile? {
        try await repository.loadServerProfile()
    }

    public func saveServerProfile(_ profile: ServerProfile) async throws {
        try await repository.saveServerProfile(profile)
    }

    public func loadServerSecrets() async throws -> ServerSecrets? {
        guard let profile = try await repository.loadServerProfile() else { return nil }
        return try await secrets.loadSecrets(for: profile.id)
    }

    public func saveServerSecrets(_ newSecrets: ServerSecrets) async throws {
        guard let profile = try await repository.loadServerProfile() else {
            throw PersistenceError.invalidStoredValue(
                "A server profile must exist before its device-local secrets can be saved"
            )
        }
        try await secrets.saveSecrets(newSecrets, for: profile.id)
    }

    public func loadModelCustomizations() async throws -> [ModelCustomization] {
        try await repository.loadModelCustomizations()
    }

    public func saveModelCustomizations(_ customizations: [ModelCustomization]) async throws {
        try await repository.saveModelCustomizations(customizations)
    }

    public func loadConversations() async throws -> [Conversation] {
        try await repository.loadConversations()
    }

    public func saveConversation(_ conversation: Conversation) async throws {
        try await repository.saveConversation(conversation)
    }

    public func deleteConversation(id: UUID) async throws {
        try await repository.deleteConversation(id: id)
    }

    public func loadMessages(conversationID: UUID) async throws -> [ChatMessage] {
        try await repository.loadMessages(conversationID: conversationID)
    }

    public func saveMessages(_ messages: [ChatMessage]) async throws {
        try await repository.saveMessages(messages)
    }

    /// The single terminal write performed when a streamed reply completes,
    /// stops, or fails. Token deltas are never persisted.
    public func saveTerminalMessage(_ message: ChatMessage) async throws {
        try await repository.saveTerminalMessage(message)
    }

    public func deleteMessage(id: UUID) async throws {
        try await repository.deleteMessage(id: id)
    }

    public func loadPreferences() async throws -> UserPreferences {
        try await repository.loadPreferences()
    }

    public func savePreferences(_ preferences: UserPreferences) async throws {
        try await repository.savePreferences(preferences)
    }
}

// MARK: - Live family sync

#if canImport(CloudKit)
/// Bridges `LAFeatureState.FamilySyncServicing` to `ShareManager` and, once
/// the full `CKSyncEngine` record mapping lands with the family UI, an
/// optional `CloudKitSyncCoordinator`. Share lifecycle and member state are
/// live now; deep record sync is delegated to the coordinator when present.
public actor LiveFamilySyncService: FamilySyncServicing {
    private let shareManager: ShareManager
    private let syncCoordinator: CloudKitSyncCoordinator?
    private let persistence: (any PersistenceServicing)?
    private let discovery: (any DiscoveryServicing)?

    public init(
        shareManager: ShareManager,
        syncCoordinator: CloudKitSyncCoordinator? = nil,
        persistence: (any PersistenceServicing)? = nil,
        discovery: (any DiscoveryServicing)? = nil
    ) {
        self.shareManager = shareManager
        self.syncCoordinator = syncCoordinator
        self.persistence = persistence
        self.discovery = discovery
    }

    public func currentLibraryState() async -> FamilyLibraryState {
        guard let share = try? await shareManager.fetchFamilyShare(),
              let currentUser = share.currentUserParticipant else {
            return .notShared
        }
        let members = await shareManager.members(from: share)
        if currentUser.role == .owner {
            let permission = await shareManager.defaultPermission
            let allowPrivateChats = await currentProfile()?.allowPrivateChats ?? true
            return .owner(
                shareURL: share.url,
                members: members,
                defaultPermission: permission,
                allowPrivateChats: allowPrivateChats
            )
        }
        let me = await shareManager.familyMember(from: currentUser)
        let ownerName = members.first(where: { $0.isOwner })?.displayName ?? "Family member"
        return .participant(
            ownerName: ownerName,
            permission: me.permission,
            // The share is already accepted; the UI advances the step as the
            // invitee tests reachability and connects to the shared server.
            joinStep: .joinedICloud,
            serverProfile: await currentProfile()
        )
    }

    public func syncNow() async throws {
        if let syncCoordinator {
            try await syncCoordinator.syncNow()
            return
        }
        // Without a wired CKSyncEngine (record mapping lands with the family
        // UI), refreshing the share keeps the state snapshot current.
        _ = try? await shareManager.fetchFamilyShare()
    }

    public func updatePermission(_ permission: FamilyPermission, memberID: String) async throws {
        guard let share = try await shareManager.fetchFamilyShare() else {
            throw ShareManagerError.invalidShare
        }
        guard share.currentUserParticipant?.role == .owner else {
            throw ShareManagerError.notShareOwner
        }
        guard let participant = share.participants.first(
            where: { $0.participantID == memberID }
        ) else {
            throw ShareManagerError.invalidShare
        }
        participant.permission = permission == .chat ? .readWrite : .readOnly
        try await saveShare(share)
    }

    public func setAllowPrivateChats(_ allow: Bool) async throws {
        guard let persistence else {
            throw PersistenceError.invalidStoredValue("No server profile is configured")
        }
        guard var profile = try await persistence.loadServerProfile() else {
            throw PersistenceError.invalidStoredValue("No server profile is configured")
        }
        profile.allowPrivateChats = allow
        profile.updatedAt = Date()
        try await persistence.saveServerProfile(profile)
    }

    public func stopSharing() async throws {
        try await shareManager.stopSharing()
    }

    public func leaveShare() async throws {
        guard let share = try await shareManager.fetchFamilyShare() else {
            throw ShareManagerError.invalidShare
        }
        try await shareManager.leaveShare(share)
    }

    public func testInviteeReachability() async -> MemberReachability {
        guard let discovery, let persistence else {
            return .unreachable(reason: "No shared server profile yet", checkedAt: Date())
        }
        guard let profile = try? await persistence.loadServerProfile() else {
            return .unreachable(reason: "No shared server profile yet", checkedAt: Date())
        }
        do {
            let summary = try await discovery.testConnection(
                baseURL: profile.baseURLString,
                apiKey: nil,
                headers: [],
                trustPin: false
            )
            return .reachable(latencyMs: summary.latencyMs, checkedAt: Date())
        } catch {
            return .unreachable(reason: error.localizedDescription, checkedAt: Date())
        }
    }

    private func currentProfile() async -> ServerProfile? {
        guard let persistence else { return nil }
        return try? await persistence.loadServerProfile()
    }

    private func saveShare(_ share: CKShare) async throws {
        let database = await shareManager.container.privateCloudDatabase
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let operation = CKModifyRecordsOperation(recordsToSave: [share])
            operation.savePolicy = .changedKeys
            operation.modifyRecordsResultBlock = { result in
                switch result {
                case .success:
                    continuation.resume()
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
            database.add(operation)
        }
    }
}
#else
/// Fallback for platforms without CloudKit. The family library stays dark
/// instead of crashing or faking shared state.
public enum FamilySyncUnavailableError: Error, Sendable {
    case cloudKitNotAvailable
}

public struct UnavailableFamilySyncService: FamilySyncServicing, Sendable {
    public init() {}

    public func currentLibraryState() async -> FamilyLibraryState { .notShared }
    public func syncNow() async throws {}
    public func updatePermission(_ permission: FamilyPermission, memberID: String) async throws {
        throw FamilySyncUnavailableError.cloudKitNotAvailable
    }
    public func setAllowPrivateChats(_ allow: Bool) async throws {
        throw FamilySyncUnavailableError.cloudKitNotAvailable
    }
    public func stopSharing() async throws {
        throw FamilySyncUnavailableError.cloudKitNotAvailable
    }
    public func leaveShare() async throws {
        throw FamilySyncUnavailableError.cloudKitNotAvailable
    }
    public func testInviteeReachability() async -> MemberReachability { .notReported }
}
#endif

// MARK: - Launch configuration

/// Deterministic launch hints for UI tests and screenshot capture.
public struct LaunchConfiguration: Sendable, Equatable {
    /// URL supplied with `-UITestMockURL <url>` (e.g. the Python mock server).
    public let mockServerURL: String?
    /// `-UITestPreconfigured`: seed a profile pointing at the mock URL so the
    /// app skips onboarding. Requires `-UITestMockURL`.
    public let isPreconfigured: Bool
    /// `-UITestOffline`: start in the offline state for screenshot tests.
    public let startOffline: Bool
    /// `-UITestScreen <name>`: optional screen jump hint.
    public let initialScreen: String?

    public init(
        mockServerURL: String? = nil,
        isPreconfigured: Bool = false,
        startOffline: Bool = false,
        initialScreen: String? = nil
    ) {
        self.mockServerURL = mockServerURL
        self.isPreconfigured = isPreconfigured
        self.startOffline = startOffline
        self.initialScreen = initialScreen
    }

    /// True when the coordinator should use in-memory GRDB and secrets.
    public var isUITest: Bool { mockServerURL != nil }

    public static func parse(
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> LaunchConfiguration {
        var mockServerURL: String?
        var isPreconfigured = false
        var startOffline = false
        var initialScreen: String?

        var index = arguments.startIndex
        while index < arguments.endIndex {
            let argument = arguments[index]
            switch argument {
            case "-UITestMockURL":
                let next = arguments.index(after: index)
                if next < arguments.endIndex {
                    mockServerURL = arguments[next]
                    index = next
                }
            case "-UITestPreconfigured":
                isPreconfigured = true
            case "-UITestOffline":
                startOffline = true
            case "-UITestScreen":
                let next = arguments.index(after: index)
                if next < arguments.endIndex {
                    initialScreen = arguments[next]
                    index = next
                }
            default:
                break
            }
            index = arguments.index(after: index)
        }

        return LaunchConfiguration(
            mockServerURL: mockServerURL,
            isPreconfigured: isPreconfigured,
            startOffline: startOffline,
            initialScreen: initialScreen
        )
    }
}

// MARK: - Live wiring factory

/// Builds the fully wired `AppCoordinator` from the real service stack:
/// `DiscoveryClient`, `OpenAIClient`, `ChatRepository`, the device-local
/// Keychain, `AssetStore`, and `ShareManager`.
@MainActor
public enum LiveAppFactory {
    /// Creates a fully wired `AppCoordinator`.
    ///
    /// Supported launch arguments:
    /// - `-UITestMockURL <url>`: uses in-memory GRDB + `InMemorySecretsStore`
    ///   against a deterministic server for CI Simulator UI testing.
    /// - `-UITestPreconfigured`: additionally seeds the server profile (and
    ///   empty secrets) so onboarding is skipped; requires `-UITestMockURL`.
    /// - `-UITestOffline`: sets the initial offline state for UI screenshot
    ///   tests.
    /// - `-UITestScreen <name>`: optional screen jump hint exposed via
    ///   `LaunchConfiguration`.
    public static func makeCoordinator(
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> AppCoordinator {
        let configuration = LaunchConfiguration.parse(arguments: arguments)

        let databaseManager = makeDatabaseManager(inMemory: configuration.isUITest)
        let repository = ChatRepository(databaseManager: databaseManager)
        let secrets: any SecretsStore = configuration.isUITest
            ? InMemorySecretsStore()
            : KeychainSecretsStore()
        let assetStore = makeAssetStore()
        let persistence = LivePersistenceService(repository: repository, secrets: secrets)

        if configuration.isUITest,
           configuration.isPreconfigured,
           let mockServerURL = configuration.mockServerURL {
            seedPreconfiguredProfile(
                repository: repository,
                secrets: secrets,
                baseURLString: mockServerURL
            )
        }

        let discovery = LiveDiscoveryService(
            pinLoader: {
                do {
                    guard let current = try await persistence.loadServerSecrets() else {
                        return [:]
                    }
                    return current.tlsPins
                } catch {
                    return [:]
                }
            },
            pinSaver: { record in
                do {
                    guard var current = try await persistence.loadServerSecrets() else { return }
                    current.tlsPins[TLSPinStore.originKey(host: record.host, port: record.port)] = record
                    try await persistence.saveServerSecrets(current)
                } catch {
                    // Best effort; the setup screen also persists reviewed
                    // pins when it saves the profile's secrets.
                }
            }
        )

        let streaming = LiveChatStreamingService(
            assetStore: assetStore,
            endpointProvider: {
                try await Self.endpointConfiguration(from: persistence)
            }
        )

        let family = makeFamilyService(persistence: persistence, discovery: discovery)

        let coordinator = AppCoordinator(
            persistence: persistence,
            discovery: discovery,
            streaming: streaming,
            family: family,
            titleGenerator: LocalTitleGenerator()
        )

        if configuration.startOffline {
            coordinator.chatSessionStore.isOffline = true
            coordinator.connectionState = .unreachable(
                retryInSeconds: 4,
                attempt: 0,
                lastError: nil
            )
        }

        // Cold relaunch: finalize any lingering local `streaming` rows exactly
        // once. Token deltas are never persisted, so nothing else can do this.
        Task {
            try? await repository.finalizeInterruptedStreamingMessages()
        }

        return coordinator
    }

    // MARK: - Service construction helpers

    private static func makeDatabaseManager(inMemory: Bool) -> DatabaseManager {
        if inMemory {
            // UI tests only: an in-memory queue is the only sensible store,
            // and a DatabaseQueue that cannot be created is unrecoverable.
            return try! DatabaseManager.inMemory()
        }
        let support = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let databaseURL = support
            .appendingPathComponent("LocalAIChat", isDirectory: true)
            .appendingPathComponent("localaichat.sqlite")
        if let manager = try? DatabaseManager(databaseURL: databaseURL) {
            return manager
        }
        // Degrade rather than crash: the app stays usable even though data
        // will not survive relaunch until storage recovers.
        return try! DatabaseManager.inMemory()
    }

    private static func makeAssetStore() -> AssetStore {
        if let store = try? AssetStore() {
            return store
        }
        // Extremely unlikely: even the default directory (Application Support
        // with a temporary fallback) is unwritable. Degrade to an isolated
        // temporary directory instead of blocking app launch.
        let fallback = FileManager.default.temporaryDirectory
            .appendingPathComponent("LocalAIChat-Assets-\(UUID().uuidString)", isDirectory: true)
        return try! AssetStore(directory: fallback)
    }

    private static func seedPreconfiguredProfile(
        repository: ChatRepository,
        secrets: any SecretsStore,
        baseURLString: String
    ) {
        let profile = ServerProfile(
            name: "homelab",
            baseURLString: baseURLString,
            allowPrivateChats: true
        )
        // The factory is synchronous; UI-test seeding bridges to the actors
        // with a one-shot semaphore. The detached task runs on the global
        // concurrent executor, so blocking the main thread cannot deadlock.
        let box = SemaphoreBox()
        Task.detached {
            defer { box.semaphore.signal() }
            try? await repository.saveServerProfile(profile)
            try? await secrets.saveSecrets(ServerSecrets(), for: profile.id)
        }
        box.semaphore.wait()
    }

    /// Explicit Sendable wrapper so the seeding task never depends on
    /// DispatchSemaphore's own conformance under strict concurrency.
    private final class SemaphoreBox: @unchecked Sendable {
        let semaphore = DispatchSemaphore(value: 0)
    }

    private static func endpointConfiguration(
        from persistence: any PersistenceServicing
    ) async throws -> EndpointConfiguration {
        guard let profile = try await persistence.loadServerProfile(),
              let url = URLNormalizer.normalize(profile.baseURLString) else {
            throw NetworkError.invalidURL("No server is configured")
        }
        var secrets = ServerSecrets()
        do {
            if let loaded = try await persistence.loadServerSecrets() {
                secrets = loaded
            }
        } catch {
            // Secrets are optional for a request; proceed without them.
        }
        let apiKey = secrets.apiKey.flatMap { $0.isEmpty ? nil : $0 }
        return EndpointConfiguration(
            baseURL: url,
            apiKey: apiKey,
            customHeaders: secrets.customHeaders
        )
    }

    private static func makeFamilyService(
        persistence: any PersistenceServicing,
        discovery: any DiscoveryServicing
    ) -> any FamilySyncServicing {
        #if canImport(CloudKit)
        return LiveFamilySyncService(
            shareManager: ShareManager(),
            // The full CKSyncEngine record mapping lands with the family UI;
            // inject a coordinator there to enable deep record sync.
            syncCoordinator: nil,
            persistence: persistence,
            discovery: discovery
        )
        #else
        return UnavailableFamilySyncService()
        #endif
    }
}
