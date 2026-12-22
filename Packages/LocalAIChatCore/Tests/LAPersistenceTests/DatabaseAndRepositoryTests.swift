import Foundation
import Testing
import GRDB
import LACModels
import LAPersistence

private let testDate = Date(timeIntervalSince1970: 1_700_000_000)

private func makeConversation(
    id: UUID = UUID(),
    title: String = "New Chat",
    isPrivate: Bool = false,
    participantID: String? = "me",
    hasImages: Bool = false
) -> Conversation {
    Conversation(
        id: id,
        title: title,
        isPrivate: isPrivate,
        createdByParticipantID: participantID,
        createdByName: participantID ?? "You",
        createdByColorIndex: 2,
        defaultModelID: "model-a",
        createdAt: testDate,
        updatedAt: testDate,
        isDeleted: false,
        hasGeneratedImages: hasImages
    )
}

private func makeMessage(
    conversation: Conversation,
    id: UUID = UUID(),
    content: String = "hello",
    status: MessageStatus = .sent
) -> ChatMessage {
    ChatMessage(
        id: id,
        conversationID: conversation.id,
        role: .assistant,
        content: content,
        reasoningContent: status == .streaming ? "thinking" : nil,
        reasoningDurationSeconds: 1.5,
        modelID: "model-a",
        authorParticipantID: "me",
        authorName: "Me",
        status: status,
        failureReason: status == .failed ? "cancelled" : nil,
        createdAt: testDate
    )
}

private func makeCustomization() -> ModelCustomization {
    ModelCustomization(
        rawModelID: "org.example/model/1",
        displayName: "Example",
        icon: .photo(assetID: "model-photo"),
        color: .purple,
        capabilityOverrides: [.vision: true, .tools: false],
        hidden: false,
        updatedAt: testDate
    )
}

@Test func initialMigrationCreatesTheExpectedTables() throws {
    let manager = try DatabaseManager()
    let tables = try manager.dbWriter.read { db in
        Set(try String.fetchAll(
            db,
            sql: "SELECT name FROM sqlite_master WHERE type = 'table'"
        ))
    }
    let expected: Set<String> = [
        "server_profiles", "model_customizations", "conversations", "messages",
        "user_preferences", "sync_outbox", "sync_engine_state"
    ]
    #expect(expected.isSubset(of: tables))
}

@Test func migrationsAndDomainRoundTrips() async throws {
    let manager = try DatabaseManager()
    #expect(manager.dbWriter is DatabaseQueue)
    let repository = ChatRepository(databaseManager: manager)

    let profile = ServerProfile(
        id: UUID(uuidString: "123E4567-E89B-12D3-A456-426614174000")!,
        name: "homelab",
        baseURLString: "https://example.com/v1",
        allowPrivateChats: false,
        updatedAt: testDate
    )
    try await repository.saveServerProfile(profile)
    #expect(try await repository.loadServerProfile() == profile)

    let customization = makeCustomization()
    try await repository.saveModelCustomizations([customization])
    #expect(try await repository.loadModelCustomizations() == [customization])
    #expect(try await repository.loadModelCustomization(rawModelID: customization.rawModelID) == customization)

    let conversation = makeConversation()
    try await repository.saveConversation(conversation)
    #expect(try await repository.loadConversation(id: conversation.id) == conversation)

    let message = makeMessage(conversation: conversation)
    try await repository.saveMessages([message], isPrivateConversation: false)
    #expect(try await repository.loadMessages(conversationID: conversation.id) == [message])

    let preferences = UserPreferences(
        modalityDefaults: ModalityDefaults(chatModelID: "model-a"),
        appearance: .dark,
        autoTitleWithFoundationModels: false,
        updatedAt: testDate
    )
    try await repository.savePreferences(preferences)
    #expect(try await repository.loadPreferences() == preferences)

    // Re-running the migrator is deliberately a no-op.
    try manager.migrate()
    #expect(try await repository.loadServerProfile() == profile)
}

@Test func existingInMemoryQueueCanBeMigratedAndShared() async throws {
    let queue = try DatabaseQueue()
    let manager = try DatabaseManager(dbWriter: queue)
    #expect(manager.dbWriter === queue)
    let repository = ChatRepository(writer: queue)
    let store: any SyncOutboxStore = manager
    let conversation = makeConversation(title: "Shared queue")
    try await repository.saveConversation(conversation)
    #expect(try await repository.loadConversation(id: conversation.id) == conversation)
    let entries = try await store.pendingEntries(for: .familyLibrary, limit: 10)
    #expect(entries.count == 1)
}

@Test func fileBackedManagerUsesAPoolAndPersistsAcrossMigrationPasses() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("LAPersistenceTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let manager = try DatabaseManager(
        databasePath: directory.appendingPathComponent("chat.sqlite").path
    )
    #expect(manager.dbWriter is DatabasePool)
    let repository = ChatRepository(databaseManager: manager)
    let conversation = makeConversation(title: "On disk")
    try await repository.saveConversation(conversation)
    try manager.migrate()
    #expect(try await repository.loadConversation(id: conversation.id) == conversation)
}

@Test func terminalMessageAndOutboxCommitTogetherAndStreamingDoesNotEnqueue() async throws {
    let manager = try DatabaseManager()
    let repository = ChatRepository(databaseManager: manager)
    let conversation = makeConversation()
    try await repository.applyRemoteConversation(conversation)

    let streaming = makeMessage(conversation: conversation, status: .streaming)
    try await repository.saveTerminalMessage(streaming, isPrivateConversation: false)
    #expect(try await manager.pendingEntryCount(for: .familyLibrary) == 0)
    #expect(try await repository.loadMessage(id: streaming.id)?.status == .streaming)

    var terminal = streaming
    terminal.content = "final answer"
    terminal.reasoningContent = nil
    terminal.status = .sent
    try await repository.saveTerminalMessage(terminal, isPrivateConversation: false)

    let entries = try await manager.pendingEntries(for: .familyLibrary, limit: 10)
    #expect(entries.count == 1)
    #expect(entries[0].recordKind == .message)
    #expect(entries[0].recordID == terminal.id.uuidString)
    #expect(try JSONDecoder().decode(ChatMessage.self, from: entries[0].payloadJSON) == terminal)

    // A repeated terminal save coalesces rather than duplicating the pending
    // operation, while retaining the final payload.
    try await repository.saveTerminalMessage(terminal, isPrivateConversation: false)
    #expect(try await manager.pendingEntryCount(for: .familyLibrary) == 1)

    try await manager.markDispatched(entryIDs: entries.map(\.id))
    #expect(try await manager.pendingEntryCount(for: .familyLibrary) == 0)
}

@Test func outboxRollbackRemovesMessageWhenOutboxInsertFails() async throws {
    let manager = try DatabaseManager()
    let repository = ChatRepository(databaseManager: manager)
    let conversation = makeConversation()
    try await repository.applyRemoteConversation(conversation)
    let message = makeMessage(conversation: conversation)

    try await manager.dbWriter.write { db in
        try db.execute(sql: """
        CREATE TRIGGER reject_outbox_insert
        BEFORE INSERT ON sync_outbox
        BEGIN
            SELECT RAISE(ABORT, 'outbox rejected');
        END;
        """)
    }

    var didThrow = false
    do {
        try await repository.saveTerminalMessage(message, isPrivateConversation: false)
    } catch {
        didThrow = true
    }
    #expect(didThrow)
    #expect(try await repository.loadMessage(id: message.id) == nil)
    #expect(try await manager.pendingEntryCount(for: .familyLibrary) == 0)
}

@Test func interruptedStreamingRowsBecomeFailedExactlyOnce() async throws {
    let manager = try DatabaseManager()
    let repository = ChatRepository(databaseManager: manager)
    let conversation = makeConversation(isPrivate: true, participantID: nil)
    try await repository.applyRemoteConversation(conversation)
    let streaming = makeMessage(conversation: conversation, status: .streaming)
    try await repository.saveTerminalMessage(streaming, isPrivateConversation: true)

    #expect(try await repository.finalizeInterruptedStreamingMessages() == 1)
    let recovered = try await repository.loadMessage(id: streaming.id)
    #expect(recovered?.status == .failed)
    #expect(recovered?.failureReason == "Interrupted")
    let entries = try await manager.pendingEntries(for: .privateChats, limit: 10)
    #expect(entries.count == 1)
    #expect(try JSONDecoder().decode(ChatMessage.self, from: entries[0].payloadJSON).status == .failed)

    #expect(try await repository.finalizeInterruptedStreamingMessages() == 0)
    #expect(try await manager.pendingEntryCount(for: .privateChats) == 1)
}

@Test func remoteApplyNeverEchoesIntoOutbox() async throws {
    let manager = try DatabaseManager()
    let repository = ChatRepository(databaseManager: manager)
    let conversation = makeConversation()
    let message = makeMessage(conversation: conversation)
    let customization = makeCustomization()
    let profile = ServerProfile(baseURLString: "https://example.com", updatedAt: testDate)

    try await repository.applyRemoteConversation(conversation)
    try await repository.applyRemoteMessage(message)
    try await repository.applyRemoteModelCustomization(customization)
    try await repository.applyRemoteServerProfile(profile)

    #expect(try await repository.loadConversation(id: conversation.id) == conversation)
    #expect(try await repository.loadMessage(id: message.id) == message)
    #expect(try await repository.loadModelCustomizations() == [customization])
    #expect(try await repository.loadServerProfile() == profile)
    #expect(try await manager.pendingEntryCount(for: .familyLibrary) == 0)
    #expect(try await manager.pendingEntryCount(for: .privateChats) == 0)
}

@Test func remoteMessageDoesNotOverwriteAnActiveLocalStream() async throws {
    let manager = try DatabaseManager()
    let repository = ChatRepository(databaseManager: manager)
    let conversation = makeConversation()
    try await repository.applyRemoteConversation(conversation)
    let local = makeMessage(conversation: conversation, content: "partial", status: .streaming)
    try await repository.saveTerminalMessage(local, isPrivateConversation: false)

    var remote = local
    remote.content = "remote complete"
    remote.status = .sent
    try await repository.applyRemoteMessage(remote)
    #expect(try await repository.loadMessage(id: local.id)?.content == "partial")
    #expect(try await repository.loadMessage(id: local.id)?.status == .streaming)
    #expect(try await manager.pendingEntryCount(for: .familyLibrary) == 0)
}

@Test func sidebarFiltersAndSearchCoverTitlesAndMessageBodies() async throws {
    let manager = try DatabaseManager()
    let repository = ChatRepository(databaseManager: manager)
    let mine = makeConversation(title: "Trip plans", participantID: "me")
    let other = makeConversation(title: "Other", participantID: "them", hasImages: true)
    let personal = makeConversation(title: "Personal", isPrivate: true, participantID: nil)
    let bodyMatch = makeConversation(title: "General", participantID: "me")
    for conversation in [mine, other, personal, bodyMatch] {
        try await repository.applyRemoteConversation(conversation)
    }
    let bodyMessage = makeMessage(conversation: bodyMatch, content: "Needle in a message")
    try await repository.applyRemoteMessage(bodyMessage)
    var imageMessage = makeMessage(conversation: mine, content: "picture")
    imageMessage.generatedImageAssetID = "generated-image"
    try await repository.applyRemoteMessage(imageMessage)

    let titleSearch = try await repository.searchConversations(query: "trip")
    #expect(titleSearch.map(\.id) == [mine.id])
    let bodySearch = try await repository.searchConversations(query: "needle")
    #expect(bodySearch.map(\.id) == [bodyMatch.id])

    let mineConversations = try await repository.sidebarConversations(
        filter: .mine,
        participantID: "me"
    )
    let mineIDs = Set(mineConversations.map(\.id))
    #expect(mineIDs == Set([mine.id, bodyMatch.id, personal.id]))

    let imageConversations = try await repository.sidebarConversations(filter: .images)
    let imageIDs = Set(imageConversations.map(\.id))
    #expect(imageIDs == Set([other.id, mine.id]))
}

@Test func modelOutboxUsesStableHashedRecordID() async throws {
    let manager = try DatabaseManager()
    let repository = ChatRepository(databaseManager: manager)
    let customization = ModelCustomization(
        rawModelID: "abc",
        displayName: "Hash test",
        updatedAt: testDate
    )
    try await repository.saveModelCustomization(customization)
    let entries = try await manager.pendingEntries(for: .familyLibrary, limit: 10)
    #expect(entries.count == 1)
    #expect(entries[0].recordID == "model-ba7816bf8f01cfea")
}

@Test func engineStateIsStoredByScope() async throws {
    let manager = try DatabaseManager()
    #expect(try await manager.loadEngineState(for: "private") == nil)
    let data = Data([0, 1, 2, 255])
    try await manager.saveEngineState(data, for: "private")
    #expect(try await manager.loadEngineState(for: "private") == data)
    try await manager.saveEngineState(Data([9]), for: "private")
    #expect(try await manager.loadEngineState(for: "private") == Data([9]))
}
