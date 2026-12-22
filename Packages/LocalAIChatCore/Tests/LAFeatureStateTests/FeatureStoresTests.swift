import Foundation
import Testing
import LACModels
import LAFeatureState

// MARK: - In-memory service doubles

private actor MockPersistence: PersistenceServicing {
    var profile: ServerProfile?
    var secrets: ServerSecrets?
    var customizations: [ModelCustomization] = []
    var conversations: [Conversation] = []
    var messageStore: [UUID: [ChatMessage]] = [:]
    var preferences: UserPreferences = UserPreferences()
    var terminalWrites: [ChatMessage] = []
    var savedMessageBatches: [[ChatMessage]] = []

    func loadServerProfile() async throws -> ServerProfile? { profile }
    func saveServerProfile(_ profile: ServerProfile) async throws { self.profile = profile }
    func loadServerSecrets() async throws -> ServerSecrets? { secrets }
    func saveServerSecrets(_ secrets: ServerSecrets) async throws { self.secrets = secrets }
    func loadModelCustomizations() async throws -> [ModelCustomization] { customizations }
    func saveModelCustomizations(_ customizations: [ModelCustomization]) async throws {
        self.customizations = customizations
    }
    func loadConversations() async throws -> [Conversation] { conversations }
    func saveConversation(_ conversation: Conversation) async throws {
        if let index = conversations.firstIndex(where: { $0.id == conversation.id }) {
            conversations[index] = conversation
        } else {
            conversations.append(conversation)
        }
    }
    func deleteConversation(id: UUID) async throws {
        conversations.removeAll { $0.id == id }
        messageStore.removeValue(forKey: id)
    }
    func loadMessages(conversationID: UUID) async throws -> [ChatMessage] {
        messageStore[conversationID] ?? []
    }
    func saveMessages(_ messages: [ChatMessage]) async throws {
        savedMessageBatches.append(messages)
        for message in messages {
            var list = messageStore[message.conversationID] ?? []
            if let index = list.firstIndex(where: { $0.id == message.id }) {
                list[index] = message
            } else {
                list.append(message)
            }
            messageStore[message.conversationID] = list
        }
    }
    func saveTerminalMessage(_ message: ChatMessage) async throws {
        terminalWrites.append(message)
        var list = messageStore[message.conversationID] ?? []
        if let index = list.firstIndex(where: { $0.id == message.id }) {
            list[index] = message
        } else {
            list.append(message)
        }
        messageStore[message.conversationID] = list
    }
    func deleteMessage(id: UUID) async throws {
        for conversationID in Array(messageStore.keys) {
            messageStore[conversationID]?.removeAll { $0.id == id }
        }
    }
    func loadPreferences() async throws -> UserPreferences { preferences }
    func savePreferences(_ preferences: UserPreferences) async throws {
        self.preferences = preferences
    }
}

private actor MockDiscovery: DiscoveryServicing {
    var summary: DiscoverySummary
    var nextError: Error?
    var calls: [(baseURL: String, trustPin: Bool)] = []

    init(summary: DiscoverySummary = DiscoverySummary(
        baseURLString: "https://homelab.test",
        latencyMs: 12,
        models: []
    )) {
        self.summary = summary
    }

    func failNext(_ error: Error) {
        nextError = error
    }

    func testConnection(
        baseURL: String,
        apiKey: String?,
        headers: [HTTPHeaderPair],
        trustPin: Bool
    ) async throws -> DiscoverySummary {
        calls.append((baseURL: baseURL, trustPin: trustPin))
        if let nextError {
            let error = nextError
            self.nextError = nil
            throw error
        }
        var result = summary
        result.baseURLString = baseURL
        return result
    }
}

private struct MockStreamError: Error, Sendable {
    let message: String
}

private struct MockStreaming: ChatStreamingServicing {
    let chunks: [ChatStreamChunk]
    var failure: MockStreamError? = nil

    func streamReply(
        conversationID: UUID,
        messages: [ChatMessage],
        modelID: String
    ) -> AsyncThrowingStream<ChatStreamChunk, Error> {
        AsyncThrowingStream { continuation in
            for chunk in chunks { continuation.yield(chunk) }
            if let failure {
                continuation.finish(throwing: failure)
            } else {
                continuation.finish()
            }
        }
    }

    func generateImage(prompt: String, modelID: String) async throws -> GeneratedImagePayload {
        GeneratedImagePayload(localAssetID: "generated-image")
    }
    func transcribe(audioFileURL: URL, modelID: String) async throws -> String { "" }
    func synthesizeSpeech(text: String, modelID: String, voiceID: String) async throws -> Data {
        Data()
    }
}

private actor MockFamily: FamilySyncServicing {
    var state: FamilyLibraryState
    var reachability: MemberReachability = .notReported

    init(state: FamilyLibraryState) {
        self.state = state
    }

    func currentLibraryState() async -> FamilyLibraryState { state }
    func setReachability(_ result: MemberReachability) {
        reachability = result
    }
    func syncNow() async throws {}
    func updatePermission(_ permission: FamilyPermission, memberID: String) async throws {}
    func setAllowPrivateChats(_ allow: Bool) async throws {}
    func stopSharing() async throws { state = .notShared }
    func leaveShare() async throws { state = .notShared }
    func testInviteeReachability() async -> MemberReachability { reachability }
}

private struct MockTitleGenerator: TitleGenerating {
    func generateTitle(firstPrompt: String, firstReply: String) async -> String {
        "First exchange"
    }
}

// MARK: - Store tests

@MainActor
@Test func setupFlowPersistsProfileAndDeviceLocalSecretsSeparately() async {
    let persistence = MockPersistence()
    let discovery = MockDiscovery()
    let store = SetupStore(discovery: discovery, persistence: persistence)
    store.serverName = "  homelab  "
    store.addressInput = "homelab.test:4000/v1/"
    store.apiKey = "device-only-key"

    await store.connect()
    #expect(store.step == .found)
    #expect(store.discoverySummary?.latencyMs == 12)
    await store.completeSetup()

    #expect(store.step == .complete)
    let profile = await persistence.profile
    let savedSecrets = await persistence.secrets
    #expect(profile?.name == "homelab")
    #expect(profile?.baseURLString == "https://homelab.test:4000")
    #expect(savedSecrets?.apiKey == "device-only-key")
}

@MainActor
@Test func selfSignedCertificateRequiresAcceptanceBeforePinning() async {
    let persistence = MockPersistence()
    let discovery = MockDiscovery()
    let challenge = SelfSignedCertificateChallenge(
        host: "homelab.test",
        port: 4000,
        fingerprintSHA256: "AA:BB"
    )
    await discovery.failNext(challenge)
    let store = SetupStore(discovery: discovery, persistence: persistence)
    store.addressInput = "https://homelab.test:4000"

    await store.connect()
    #expect(store.pendingCertChallenge == challenge)
    #expect(store.step == .connect)
    await store.acceptSelfSignedAndRetry()
    #expect(store.step == .found)
    #expect(store.pendingCertChallenge == nil)
    await store.completeSetup()
    let savedSecrets = await persistence.secrets
    #expect(savedSecrets?.tlsPins["homelab.test:4000"]?.fingerprintSHA256 == "AA:BB")
}

@MainActor
@Test func streamingPersistsOnlyOneTerminalAssistantMessage() async {
    let persistence = MockPersistence()
    let streaming = MockStreaming(chunks: [
        .reasoningDelta("thinking"),
        .contentDelta("Hello"),
        .contentDelta(" world")
    ])
    let store = ChatSessionStore(
        persistence: persistence,
        streaming: streaming,
        titleGenerator: MockTitleGenerator()
    )
    let conversation = Conversation(defaultModelID: "qwen")
    store.activeConversation = conversation
    store.conversations = [conversation]
    store.composerText = "Hi"
    store.selectedModelID = "qwen"

    await store.sendMessage()
    await store.waitForStreaming()

    #expect(store.activeConversation?.title == "First exchange")
    let writes = await persistence.terminalWrites
    #expect(writes.count == 1)
    #expect(writes.first?.status == .sent)
    #expect(writes.first?.content == "Hello world")
    #expect(writes.first?.reasoningContent == "thinking")
    let batches = await persistence.savedMessageBatches
    #expect(batches.flatMap { $0 }.allSatisfy { $0.status != .streaming })
    #expect(store.streamingMessageID == nil)
}

@MainActor
@Test func streamFailureWritesOneFailedTerminalMessage() async {
    let persistence = MockPersistence()
    let streaming = MockStreaming(chunks: [], failure: MockStreamError(message: "boom"))
    let store = ChatSessionStore(persistence: persistence, streaming: streaming)
    let conversation = Conversation(defaultModelID: "qwen")
    store.activeConversation = conversation
    store.conversations = [conversation]
    store.composerText = "Hi"

    await store.sendMessage()
    await store.waitForStreaming()

    let writes = await persistence.terminalWrites
    #expect(writes.count == 1)
    #expect(writes.first?.status == .failed)
    #expect(store.streamingMessageID == nil)
}

@MainActor
@Test func sidebarFiltersAndGroupsByActivityDate() async {
    let calendar = Calendar(identifier: .gregorian)
    var calendarWithZone = calendar
    calendarWithZone.timeZone = TimeZone(secondsFromGMT: 0)!
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func conversation(title: String, daysAgo: Int, participant: String?, images: Bool = false) -> Conversation {
        Conversation(
            title: title,
            createdByParticipantID: participant,
            createdAt: calendarWithZone.date(byAdding: .day, value: -daysAgo, to: now) ?? now,
            updatedAt: calendarWithZone.date(byAdding: .day, value: -daysAgo, to: now) ?? now,
            hasGeneratedImages: images
        )
    }
    let store = SidebarStore()
    store.calendar = calendarWithZone
    store.referenceDate = now
    store.currentParticipantID = "me"
    store.conversations = [
        conversation(title: "Today mine", daysAgo: 0, participant: "me"),
        conversation(title: "Yesterday mine", daysAgo: 1, participant: "me"),
        conversation(title: "Previous mine", daysAgo: 3, participant: "me"),
        conversation(title: "Older image", daysAgo: 20, participant: "me", images: true),
        conversation(title: "Someone else", daysAgo: 0, participant: "other")
    ]

    store.filter = .mine
    #expect(store.groupedConversations.titles == ["Today", "Yesterday", "Previous 7 Days", "Older"])
    #expect(store.groupedConversations["Today"]?.count == 1)
    store.filter = .images
    #expect(store.groupedConversations["Older"]?.first?.title == "Older image")
    store.filter = .everyone
    store.searchQuery = "someone"
    #expect(store.groupedConversations["Today"]?.first?.title == "Someone else")
}

@MainActor
@Test func modelOverridesAndModalityDefaultsAreEditable() async {
    let persistence = MockPersistence()
    let discovery = MockDiscovery()
    let descriptor = ModelDescriptor(id: "qwen", detectedCapabilities: [.chat, .vision])
    let store = ModelsSettingsStore(
        persistence: persistence,
        discovery: discovery,
        resolvedModels: [ResolvedModel(descriptor: descriptor)]
    )
    var customization = ModelCustomization(rawModelID: "qwen", displayName: "Qwen")
    customization.capabilityOverrides[.vision] = false
    await store.saveCustomization(customization)
    #expect(store.resolvedModels.first?.effectiveCapabilities.contains(.vision) == false)
    #expect(store.resolvedModels.first?.provenance(for: .vision) == .manual)

    await store.resetCapabilityOverride(modelID: "qwen", capability: .vision)
    #expect(store.resolvedModels.first?.effectiveCapabilities.contains(.vision) == true)
    await store.setModalityDefault(modality: .chat, modelID: "qwen")
    #expect(store.preferences.modalityDefaults.chatModelID == "qwen")
    let savedPreferences = await persistence.preferences
    #expect(savedPreferences.modalityDefaults.chatModelID == "qwen")
}

@MainActor
@Test func inviteeMustReachAndConnectBeforeBecomingReady() async {
    let profile = ServerProfile(baseURLString: "https://homelab.test")
    let initialState = FamilyLibraryState.participant(
        ownerName: "David",
        permission: .chat,
        joinStep: .joinedICloud,
        serverProfile: profile
    )
    let family = MockFamily(state: initialState)
    await family.setReachability(.reachable(latencyMs: 20, checkedAt: Date()))
    let persistence = MockPersistence()
    let discovery = MockDiscovery()
    let store = FamilyStore(family: family, discovery: discovery, persistence: persistence)
    await store.refreshState()

    store.acceptInvite()
    #expect(store.state.joinStep == .reachServer)
    await store.testInviteeReachability()
    #expect(store.state.joinStep == .connect)
    await store.connectInvitee(apiKey: "local-key")
    #expect(store.state.joinStep == .ready)
    let savedSecrets = await persistence.secrets
    #expect(savedSecrets?.apiKey == "local-key")
}

private extension FamilyLibraryState {
    var joinStep: InviteeJoinStep? {
        if case let .participant(_, _, step, _) = self { return step }
        return nil
    }
}
