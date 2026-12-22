import Foundation
import GRDB
import LACModels

public enum SidebarFilter: String, CaseIterable, Equatable, Hashable, Sendable {
    case everyone
    case mine
    case images
}

public typealias ConversationFilter = SidebarFilter


/// Actor-isolated domain API over the shared GRDB writer.
public actor ChatRepository {
    private let dbWriter: any DatabaseWriter

    public init(databaseManager: DatabaseManager) {
        dbWriter = databaseManager.dbWriter
    }

    public init(_ databaseManager: DatabaseManager) {
        dbWriter = databaseManager.dbWriter
    }

    public init(writer: any DatabaseWriter) {
        dbWriter = writer
    }

    public init(dbWriter: any DatabaseWriter) {
        self.dbWriter = dbWriter
    }

    // MARK: - Server profile

    public func loadServerProfile() async throws -> ServerProfile? {
        try await dbWriter.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT * FROM server_profiles WHERE singleton = 1"
            ) else {
                return nil
            }
            return try serverProfile(from: row)
        }
    }

    public func saveServerProfile(_ profile: ServerProfile) async throws {
        try await dbWriter.write { db in
            try writeServerProfile(db, profile, enqueue: true)
        }
    }

    public func applyRemoteServerProfile(_ profile: ServerProfile) async throws {
        try await dbWriter.write { db in
            try writeServerProfile(db, profile, enqueue: false)
        }
    }

    public func deleteServerProfile() async throws {
        try await dbWriter.write { db in
            try db.execute(sql: "DELETE FROM server_profiles WHERE singleton = 1")
            try enqueueOutbox(
                db,
                scope: .familyLibrary,
                kind: .serverProfile,
                recordID: syncRecordID(for: .serverProfile, id: "server-profile"),
                operation: .delete,
                payload: Data("{}".utf8),
                createdAt: Date()
            )
        }
    }

    public func applyRemoteServerProfileDeletion() async throws {
        try await dbWriter.write { db in
            try db.execute(sql: "DELETE FROM server_profiles WHERE singleton = 1")
        }
    }

    // MARK: - Model customizations

    public func loadModelCustomizations() async throws -> [ModelCustomization] {
        try await dbWriter.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM model_customizations ORDER BY updated_at DESC, raw_model_id ASC"
            )
            return try rows.map { try modelCustomization(from: $0) }
        }
    }

    public func loadModelCustomization(rawModelID: String) async throws -> ModelCustomization? {
        try await dbWriter.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT * FROM model_customizations WHERE raw_model_id = :rawModelID",
                arguments: persistenceArguments(["rawModelID": rawModelID])
            ) else {
                return nil
            }
            return try modelCustomization(from: row)
        }
    }

    public func saveModelCustomization(_ customization: ModelCustomization) async throws {
        try await dbWriter.write { db in
            try writeModelCustomization(db, customization, enqueue: true)
        }
    }

    public func saveModelCustomizations(_ customizations: [ModelCustomization]) async throws {
        try await dbWriter.write { db in
            for customization in customizations {
                try writeModelCustomization(db, customization, enqueue: true)
            }
        }
    }

    public func applyRemoteModelCustomization(_ customization: ModelCustomization) async throws {
        try await dbWriter.write { db in
            try writeModelCustomization(db, customization, enqueue: false)
        }
    }

    public func deleteModelCustomization(rawModelID: String) async throws {
        try await dbWriter.write { db in
            try db.execute(
                sql: "DELETE FROM model_customizations WHERE raw_model_id = :rawModelID",
                arguments: persistenceArguments(["rawModelID": rawModelID])
            )
            try enqueueOutbox(
                db,
                scope: .familyLibrary,
                kind: .modelCustomization,
                recordID: syncRecordID(for: .modelCustomization, id: rawModelID),
                operation: .delete,
                payload: Data("{}".utf8),
                createdAt: Date()
            )
        }
    }

    public func applyRemoteModelCustomizationDeletion(rawModelID: String) async throws {
        try await dbWriter.write { db in
            try db.execute(
                sql: "DELETE FROM model_customizations WHERE raw_model_id = :rawModelID",
                arguments: persistenceArguments(["rawModelID": rawModelID])
            )
        }
    }

    // MARK: - Preferences

    /// Preferences are private-zone data. A missing singleton is represented by
    /// the domain default so a fresh install needs no special-case UI state.
    public func loadPreferences() async throws -> UserPreferences {
        (try await loadUserPreferences()) ?? UserPreferences()
    }

    public func loadUserPreferences() async throws -> UserPreferences? {
        try await dbWriter.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT payload_json FROM user_preferences WHERE id = 1"
            ) else {
                return nil
            }
            let json = try row.decode(String.self, forColumn: "payload_json")
            return try JSONDecoder().decode(UserPreferences.self, from: Data(json.utf8))
        }
    }

    public func savePreferences(_ preferences: UserPreferences) async throws {
        try await dbWriter.write { db in
            try writeUserPreferences(db, preferences, enqueue: true)
        }
    }

    public func saveUserPreferences(_ preferences: UserPreferences) async throws {
        try await savePreferences(preferences)
    }

    public func applyRemoteUserPreferences(_ preferences: UserPreferences) async throws {
        try await dbWriter.write { db in
            try writeUserPreferences(db, preferences, enqueue: false)
        }
    }

    public func applyRemotePreferences(_ preferences: UserPreferences) async throws {
        try await applyRemoteUserPreferences(preferences)
    }

    public func deletePreferences() async throws {
        try await dbWriter.write { db in
            try db.execute(sql: "DELETE FROM user_preferences WHERE id = 1")
            try enqueueOutbox(
                db,
                scope: .privateChats,
                kind: .userPreferences,
                recordID: syncRecordID(for: .userPreferences, id: "preferences"),
                operation: .delete,
                payload: Data("{}".utf8),
                createdAt: Date()
            )
        }
    }

    public func applyRemoteUserPreferencesDeletion() async throws {
        try await dbWriter.write { db in
            try db.execute(sql: "DELETE FROM user_preferences WHERE id = 1")
        }
    }

    // MARK: - Conversations

    public func loadConversations() async throws -> [Conversation] {
        try await loadConversations(includingDeleted: false)
    }

    public func loadConversations(includingDeleted: Bool) async throws -> [Conversation] {
        try await dbWriter.read { db in
            let sql = includingDeleted
                ? "SELECT * FROM conversations ORDER BY updated_at DESC, id ASC"
                : "SELECT * FROM conversations WHERE is_deleted = 0 ORDER BY updated_at DESC, id ASC"
            let rows = try Row.fetchAll(db, sql: sql)
            return try rows.map { try conversation(from: $0) }
        }
    }

    public func loadConversation(id: UUID) async throws -> Conversation? {
        try await loadConversation(id: id, includingDeleted: false)
    }

    public func loadConversation(
        id: UUID,
        includingDeleted: Bool
    ) async throws -> Conversation? {
        try await dbWriter.read { db in
            let sql = includingDeleted
                ? "SELECT * FROM conversations WHERE id = :id"
                : "SELECT * FROM conversations WHERE id = :id AND is_deleted = 0"
            guard let row = try Row.fetchOne(
                db,
                sql: sql,
                arguments: persistenceArguments(["id": id.uuidString])
            ) else {
                return nil
            }
            return try conversation(from: row)
        }
    }

    public func saveConversation(_ conversation: Conversation) async throws {
        try await dbWriter.write { db in
            try writeConversation(db, conversation, enqueue: true)
        }
    }

    /// Soft deletion retains an offline tombstone while removing the row from
    /// normal sidebar queries. The delete operation is queued once.
    public func deleteConversation(id: UUID) async throws {
        try await dbWriter.write { db in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT is_private FROM conversations WHERE id = :id",
                arguments: persistenceArguments(["id": id.uuidString])
            ) else {
                throw PersistenceError.missingConversation(id)
            }
            let isPrivate: Bool = try row.decode(forColumn: "is_private")
            let now = Date().timeIntervalSinceReferenceDate
            try db.execute(
                sql: """
                UPDATE conversations
                SET is_deleted = 1, updated_at = :updatedAt
                WHERE id = :id
                """,
                arguments: persistenceArguments([
                    "id": id.uuidString,
                    "updatedAt": now
                ])
            )
            try enqueueOutbox(
                db,
                scope: syncZoneScope(isPrivate: isPrivate),
                kind: .conversation,
                recordID: id.uuidString,
                operation: .delete,
                payload: Data("{}".utf8),
                createdAt: Date()
            )
        }
    }

    public func applyRemoteConversation(_ conversation: Conversation) async throws {
        try await dbWriter.write { db in
            try writeConversation(db, conversation, enqueue: false)
        }
    }

    public func applyRemoteConversationDeletion(id: UUID) async throws {
        try await dbWriter.write { db in
            try db.execute(
                sql: """
                UPDATE conversations
                SET is_deleted = 1, updated_at = :updatedAt
                WHERE id = :id
                """,
                arguments: persistenceArguments([
                    "id": id.uuidString,
                    "updatedAt": Date().timeIntervalSinceReferenceDate
                ])
            )
        }
    }

    // MARK: - Messages and streaming recovery

    public func loadMessages(conversationID: UUID) async throws -> [ChatMessage] {
        try await dbWriter.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                SELECT * FROM messages
                WHERE conversation_id = :conversationID
                ORDER BY created_at ASC, id ASC
                """,
                arguments: persistenceArguments(["conversationID": conversationID.uuidString])
            )
            return try rows.map { try chatMessage(from: $0) }
        }
    }

    public func loadMessage(id: UUID) async throws -> ChatMessage? {
        try await dbWriter.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT * FROM messages WHERE id = :id",
                arguments: persistenceArguments(["id": id.uuidString])
            ) else {
                return nil
            }
            return try chatMessage(from: row)
        }
    }

    /// Saves a local message. Streaming rows are local checkpoints only; all
    /// terminal states produce one coalesced outbox write.
    public func saveMessage(_ message: ChatMessage) async throws {
        try await saveMessage(message, isPrivateConversation: nil)
    }

    public func saveMessage(
        _ message: ChatMessage,
        isPrivateConversation: Bool?
    ) async throws {
        try await dbWriter.write { db in
            let scope = try requiredMessageScope(
                db,
                conversationID: message.conversationID,
                override: isPrivateConversation
            )
            try writeMessage(
                db,
                message,
                scope: scope,
                enqueue: message.status != .streaming
            )
        }
    }

    public func saveMessages(_ messages: [ChatMessage]) async throws {
        try await saveMessages(messages, isPrivateConversation: nil)
    }

    public func saveMessages(
        _ messages: [ChatMessage],
        isPrivateConversation: Bool?
    ) async throws {
        try await dbWriter.write { db in
            for message in messages {
                let scope = try requiredMessageScope(
                    db,
                    conversationID: message.conversationID,
                    override: isPrivateConversation
                )
                try writeMessage(
                    db,
                    message,
                    scope: scope,
                    enqueue: message.status != .streaming
                )
            }
        }
    }

    /// The message row and its outbox row commit in this one GRDB transaction.
    /// In particular, a streaming checkpoint never creates an outbox row.
    public func saveTerminalMessage(
        _ message: ChatMessage,
        isPrivateConversation: Bool
    ) async throws {
        try await dbWriter.write { db in
            try writeMessage(
                db,
                message,
                scope: syncZoneScope(isPrivate: isPrivateConversation),
                enqueue: message.status != .streaming
            )
        }
    }

    /// Convenience matching the feature-state persistence protocol. The scope
    /// is read from the conversation inside the same write transaction.
    public func saveTerminalMessage(_ message: ChatMessage) async throws {
        try await saveMessage(message)
    }

    /// Converts interrupted local checkpoints to terminal failures and queues
    /// their final payloads. A second launch is a no-op because no streaming
    /// rows remain.
    @discardableResult
    public func finalizeInterruptedStreamingMessages() async throws -> Int {
        try await dbWriter.write { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                SELECT messages.*, conversations.is_private AS conversation_is_private
                FROM messages
                LEFT JOIN conversations ON conversations.id = messages.conversation_id
                WHERE messages.status = 'streaming'
                ORDER BY messages.created_at ASC, messages.id ASC
                """
            )
            var finalized = 0
            for row in rows {
                var message = try chatMessage(from: row)
                message.status = .failed
                message.failureReason = "Interrupted"
                let isPrivate: Bool? = try row.decode(forColumn: "conversation_is_private")
                // Unknown ownership is kept in the private zone rather than
                // accidentally publishing a partial message to the family.
                let scope = syncZoneScope(isPrivate: isPrivate ?? true)
                try writeMessage(db, message, scope: scope, enqueue: true)
                finalized += 1
            }
            return finalized
        }
    }

    public func deleteMessage(id: UUID) async throws {
        try await dbWriter.write { db in
            guard let row = try Row.fetchOne(
                db,
                sql: """
                SELECT messages.status, conversations.is_private AS conversation_is_private
                FROM messages
                LEFT JOIN conversations ON conversations.id = messages.conversation_id
                WHERE messages.id = :id
                """,
                arguments: persistenceArguments(["id": id.uuidString])
            ) else {
                return
            }
            let statusValue = try row.decode(String.self, forColumn: "status")
            guard let status = MessageStatus(rawValue: statusValue) else {
                throw PersistenceError.invalidStoredValue("status=\(statusValue)")
            }
            let isPrivate: Bool? = try row.decode(forColumn: "conversation_is_private")
            try db.execute(
                sql: "DELETE FROM messages WHERE id = :id",
                arguments: persistenceArguments(["id": id.uuidString])
            )
            // Deleting an unsent streaming placeholder must not create a
            // CloudKit delete for a record that was never uploaded.
            if status != .streaming {
                try enqueueOutbox(
                    db,
                    scope: syncZoneScope(isPrivate: isPrivate ?? true),
                    kind: .message,
                    recordID: id.uuidString,
                    operation: .delete,
                    payload: Data("{}".utf8),
                    createdAt: Date()
                )
            }
        }
    }

    /// Remote application deliberately bypasses the outbox. An active local
    /// stream wins until its terminal write, and remote streaming checkpoints
    /// are never persisted as though they were cloud records.
    public func applyRemoteMessage(_ message: ChatMessage) async throws {
        guard message.status != .streaming else { return }
        try await dbWriter.write { db in
            if let row = try Row.fetchOne(
                db,
                sql: "SELECT status FROM messages WHERE id = :id",
                arguments: persistenceArguments(["id": message.id.uuidString])
            ) {
                let statusValue = try row.decode(String.self, forColumn: "status")
                guard let status = MessageStatus(rawValue: statusValue) else {
                    throw PersistenceError.invalidStoredValue("status=\(statusValue)")
                }
                if status == .streaming { return }
            }
            try writeMessage(
                db,
                message,
                scope: .familyLibrary,
                enqueue: false
            )
        }
    }

    public func applyRemoteMessageDeletion(id: UUID) async throws {
        try await dbWriter.write { db in
            if let row = try Row.fetchOne(
                db,
                sql: "SELECT status FROM messages WHERE id = :id",
                arguments: persistenceArguments(["id": id.uuidString])
            ) {
                let statusValue = try row.decode(String.self, forColumn: "status")
                guard let status = MessageStatus(rawValue: statusValue) else {
                    throw PersistenceError.invalidStoredValue("status=\(statusValue)")
                }
                if status == .streaming { return }
            }
            try db.execute(
                sql: "DELETE FROM messages WHERE id = :id",
                arguments: persistenceArguments(["id": id.uuidString])
            )
        }
    }

    // MARK: - Sidebar search and filters

    public func sidebarConversations(
        filter: SidebarFilter = .everyone,
        query: String = "",
        participantID: String? = nil
    ) async throws -> [Conversation] {
        try await dbWriter.read { db in
            try LAPersistence.sidebarConversations(
                db,
                filter: filter,
                query: query,
                participantID: participantID
            )
        }
    }

    public func sidebarConversations(
        filter: SidebarFilter = .everyone,
        query: String = "",
        currentParticipantID: String?
    ) async throws -> [Conversation] {
        try await sidebarConversations(
            filter: filter,
            query: query,
            participantID: currentParticipantID
        )
    }

    public func searchConversations(
        query: String,
        filter: SidebarFilter = .everyone,
        participantID: String? = nil
    ) async throws -> [Conversation] {
        try await sidebarConversations(
            filter: filter,
            query: query,
            participantID: participantID
        )
    }

    public func searchConversations(
        filter: SidebarFilter,
        query: String = "",
        participantID: String? = nil
    ) async throws -> [Conversation] {
        try await sidebarConversations(
            filter: filter,
            query: query,
            participantID: participantID
        )
    }

    public func loadSidebarConversations(
        filter: SidebarFilter = .everyone,
        query: String = "",
        participantID: String? = nil
    ) async throws -> [Conversation] {
        try await sidebarConversations(
            filter: filter,
            query: query,
            participantID: participantID
        )
    }
}

// MARK: - Row mapping

private func optionalString(from row: Row, column: String) throws -> String? {
    let value: String? = try row.decode(forColumn: column)
    return value
}

private func uuid(from value: String, column: String) throws -> UUID {
    guard let id = UUID(uuidString: value) else {
        throw PersistenceError.invalidStoredValue("\(column)=\(value)")
    }
    return id
}

private func serverProfile(from row: Row) throws -> ServerProfile {
    ServerProfile(
        id: try uuid(from: row.decode(String.self, forColumn: "id"), column: "id"),
        name: try row.decode(String.self, forColumn: "name"),
        baseURLString: try row.decode(String.self, forColumn: "base_url"),
        allowPrivateChats: try row.decode(Bool.self, forColumn: "allow_private_chats"),
        updatedAt: Date(
            timeIntervalSinceReferenceDate: try row.decode(Double.self, forColumn: "updated_at")
        )
    )
}

private func modelCustomization(from row: Row) throws -> ModelCustomization {
    let colorValue = try row.decode(String.self, forColumn: "color")
    guard let color = ModelTileColor(rawValue: colorValue) else {
        throw PersistenceError.invalidStoredValue("color=\(colorValue)")
    }
    let iconJSON = try row.decode(String.self, forColumn: "icon_json")
    let icon = try JSONDecoder().decode(ModelIcon.self, from: Data(iconJSON.utf8))
    let overridesJSON = try row.decode(String.self, forColumn: "capability_overrides_json")
    let encodedOverrides = try JSONDecoder().decode(
        [String: Bool].self,
        from: Data(overridesJSON.utf8)
    )
    var overrides: [ModelCapability: Bool] = [:]
    for (key, enabled) in encodedOverrides {
        guard let capability = ModelCapability(rawValue: key) else { continue }
        overrides[capability] = enabled
    }
    return ModelCustomization(
        rawModelID: try row.decode(String.self, forColumn: "raw_model_id"),
        displayName: try row.decode(String.self, forColumn: "display_name"),
        icon: icon,
        color: color,
        capabilityOverrides: overrides,
        hidden: try row.decode(Bool.self, forColumn: "hidden"),
        updatedAt: Date(
            timeIntervalSinceReferenceDate: try row.decode(Double.self, forColumn: "updated_at")
        )
    )
}

private func conversation(from row: Row) throws -> Conversation {
    Conversation(
        id: try uuid(from: row.decode(String.self, forColumn: "id"), column: "id"),
        title: try row.decode(String.self, forColumn: "title"),
        isPrivate: try row.decode(Bool.self, forColumn: "is_private"),
        createdByParticipantID: try optionalString(from: row, column: "created_by_participant_id"),
        createdByName: try row.decode(String.self, forColumn: "created_by_name"),
        createdByColorIndex: try row.decode(Int.self, forColumn: "created_by_color_index"),
        defaultModelID: try optionalString(from: row, column: "default_model_id"),
        createdAt: Date(
            timeIntervalSinceReferenceDate: try row.decode(Double.self, forColumn: "created_at")
        ),
        updatedAt: Date(
            timeIntervalSinceReferenceDate: try row.decode(Double.self, forColumn: "updated_at")
        ),
        isDeleted: try row.decode(Bool.self, forColumn: "is_deleted"),
        hasGeneratedImages: try row.decode(Bool.self, forColumn: "has_generated_images")
    )
}

private func chatMessage(from row: Row) throws -> ChatMessage {
    let roleValue = try row.decode(String.self, forColumn: "role")
    guard let role = MessageRole(rawValue: roleValue) else {
        throw PersistenceError.invalidStoredValue("role=\(roleValue)")
    }
    let statusValue = try row.decode(String.self, forColumn: "status")
    guard let status = MessageStatus(rawValue: statusValue) else {
        throw PersistenceError.invalidStoredValue("status=\(statusValue)")
    }
    let attachmentsJSON = try row.decode(String.self, forColumn: "attachments_json")
    let attachments = try JSONDecoder().decode(
        [MessageAttachment].self,
        from: Data(attachmentsJSON.utf8)
    )
    let reasoningDuration: Double? = try row.decode(
        forColumn: "reasoning_duration_seconds"
    )
    return ChatMessage(
        id: try uuid(from: row.decode(String.self, forColumn: "id"), column: "id"),
        conversationID: try uuid(
            from: row.decode(String.self, forColumn: "conversation_id"),
            column: "conversation_id"
        ),
        role: role,
        content: try row.decode(String.self, forColumn: "content"),
        reasoningContent: try optionalString(from: row, column: "reasoning_content"),
        reasoningDurationSeconds: reasoningDuration,
        modelID: try optionalString(from: row, column: "model_id"),
        authorParticipantID: try optionalString(from: row, column: "author_participant_id"),
        authorName: try optionalString(from: row, column: "author_name"),
        status: status,
        failureReason: try optionalString(from: row, column: "failure_reason"),
        attachments: attachments,
        generatedImageAssetID: try optionalString(from: row, column: "generated_image_asset_id"),
        revisedImagePrompt: try optionalString(from: row, column: "revised_image_prompt"),
        createdAt: Date(
            timeIntervalSinceReferenceDate: try row.decode(Double.self, forColumn: "created_at")
        )
    )
}

// MARK: - Transactional writes

private func writeServerProfile(
    _ db: Database,
    _ profile: ServerProfile,
    enqueue: Bool
) throws {
    try db.execute(
        sql: """
        INSERT INTO server_profiles
            (id, singleton, name, base_url, allow_private_chats, updated_at)
        VALUES
            (:id, 1, :name, :baseURL, :allowPrivate, :updatedAt)
        ON CONFLICT(singleton) DO UPDATE SET
            id = excluded.id,
            name = excluded.name,
            base_url = excluded.base_url,
            allow_private_chats = excluded.allow_private_chats,
            updated_at = excluded.updated_at
        """,
        arguments: persistenceArguments([
            "id": profile.id.uuidString,
            "name": profile.name,
            "baseURL": profile.baseURLString,
            "allowPrivate": profile.allowPrivateChats,
            "updatedAt": profile.updatedAt.timeIntervalSinceReferenceDate
        ])
    )
    if enqueue {
        try enqueueOutbox(
            db,
            scope: .familyLibrary,
            kind: .serverProfile,
            recordID: syncRecordID(for: .serverProfile, id: profile.id.uuidString),
            operation: .upsert,
            payload: persistenceJSON(profile),
            createdAt: profile.updatedAt
        )
    }
}

private func writeModelCustomization(
    _ db: Database,
    _ customization: ModelCustomization,
    enqueue: Bool
) throws {
    var encodedOverrides: [String: Bool] = [:]
    for (capability, enabled) in customization.capabilityOverrides {
        encodedOverrides[capability.rawValue] = enabled
    }
    try db.execute(
        sql: """
        INSERT INTO model_customizations
            (raw_model_id, display_name, icon_json, color,
             capability_overrides_json, hidden, updated_at)
        VALUES
            (:rawModelID, :displayName, :iconJSON, :color,
             :overridesJSON, :hidden, :updatedAt)
        ON CONFLICT(raw_model_id) DO UPDATE SET
            display_name = excluded.display_name,
            icon_json = excluded.icon_json,
            color = excluded.color,
            capability_overrides_json = excluded.capability_overrides_json,
            hidden = excluded.hidden,
            updated_at = excluded.updated_at
        """,
        arguments: persistenceArguments([
            "rawModelID": customization.rawModelID,
            "displayName": customization.displayName,
            "iconJSON": try persistenceJSONString(customization.icon),
            "color": customization.color.rawValue,
            "overridesJSON": try persistenceJSONString(encodedOverrides),
            "hidden": customization.hidden,
            "updatedAt": customization.updatedAt.timeIntervalSinceReferenceDate
        ])
    )
    if enqueue {
        try enqueueOutbox(
            db,
            scope: .familyLibrary,
            kind: .modelCustomization,
            recordID: syncRecordID(for: .modelCustomization, id: customization.rawModelID),
            operation: .upsert,
            payload: persistenceJSON(customization),
            createdAt: customization.updatedAt
        )
    }
}

private func writeConversation(
    _ db: Database,
    _ conversation: Conversation,
    enqueue: Bool
) throws {
    try db.execute(
        sql: """
        INSERT INTO conversations
            (id, title, is_private, created_by_participant_id, created_by_name,
             created_by_color_index, default_model_id, has_generated_images,
             is_deleted, created_at, updated_at)
        VALUES
            (:id, :title, :isPrivate, :participantID, :creatorName,
             :colorIndex, :defaultModelID, :hasImages, :isDeleted,
             :createdAt, :updatedAt)
        ON CONFLICT(id) DO UPDATE SET
            title = excluded.title,
            is_private = excluded.is_private,
            created_by_participant_id = excluded.created_by_participant_id,
            created_by_name = excluded.created_by_name,
            created_by_color_index = excluded.created_by_color_index,
            default_model_id = excluded.default_model_id,
            has_generated_images = excluded.has_generated_images,
            is_deleted = excluded.is_deleted,
            created_at = excluded.created_at,
            updated_at = excluded.updated_at
        """,
        arguments: persistenceArguments([
            "id": conversation.id.uuidString,
            "title": conversation.title,
            "isPrivate": conversation.isPrivate,
            "participantID": conversation.createdByParticipantID,
            "creatorName": conversation.createdByName,
            "colorIndex": conversation.createdByColorIndex,
            "defaultModelID": conversation.defaultModelID,
            "hasImages": conversation.hasGeneratedImages,
            "isDeleted": conversation.isDeleted,
            "createdAt": conversation.createdAt.timeIntervalSinceReferenceDate,
            "updatedAt": conversation.updatedAt.timeIntervalSinceReferenceDate
        ])
    )
    if enqueue {
        try enqueueOutbox(
            db,
            scope: syncZoneScope(isPrivate: conversation.isPrivate),
            kind: .conversation,
            recordID: conversation.id.uuidString,
            operation: .upsert,
            payload: persistenceJSON(conversation),
            createdAt: conversation.updatedAt
        )
    }
}

private func writeUserPreferences(
    _ db: Database,
    _ preferences: UserPreferences,
    enqueue: Bool
) throws {
    let json = try persistenceJSONString(preferences)
    try db.execute(
        sql: """
        INSERT INTO user_preferences (id, payload_json, updated_at)
        VALUES (1, :payload, :updatedAt)
        ON CONFLICT(id) DO UPDATE SET
            payload_json = excluded.payload_json,
            updated_at = excluded.updated_at
        """,
        arguments: persistenceArguments([
            "payload": json,
            "updatedAt": preferences.updatedAt.timeIntervalSinceReferenceDate
        ])
    )
    if enqueue {
        try enqueueOutbox(
            db,
            scope: .privateChats,
            kind: .userPreferences,
            recordID: syncRecordID(for: .userPreferences, id: "preferences"),
            operation: .upsert,
            payload: persistenceJSON(preferences),
            createdAt: preferences.updatedAt
        )
    }
}

private func writeMessage(
    _ db: Database,
    _ message: ChatMessage,
    scope: SyncZoneScope,
    enqueue: Bool
) throws {
    try db.execute(
        sql: """
        INSERT INTO messages
            (id, conversation_id, role, content, reasoning_content,
             reasoning_duration_seconds, model_id, author_participant_id,
             author_name, status, failure_reason, attachments_json,
             generated_image_asset_id, revised_image_prompt, created_at)
        VALUES
            (:id, :conversationID, :role, :content, :reasoningContent,
             :reasoningDuration, :modelID, :authorParticipantID, :authorName,
             :status, :failureReason, :attachmentsJSON, :imageAssetID,
             :revisedPrompt, :createdAt)
        ON CONFLICT(id) DO UPDATE SET
            conversation_id = excluded.conversation_id,
            role = excluded.role,
            content = excluded.content,
            reasoning_content = excluded.reasoning_content,
            reasoning_duration_seconds = excluded.reasoning_duration_seconds,
            model_id = excluded.model_id,
            author_participant_id = excluded.author_participant_id,
            author_name = excluded.author_name,
            status = excluded.status,
            failure_reason = excluded.failure_reason,
            attachments_json = excluded.attachments_json,
            generated_image_asset_id = excluded.generated_image_asset_id,
            revised_image_prompt = excluded.revised_image_prompt,
            created_at = excluded.created_at
        """,
        arguments: persistenceArguments([
            "id": message.id.uuidString,
            "conversationID": message.conversationID.uuidString,
            "role": message.role.rawValue,
            "content": message.content,
            "reasoningContent": message.reasoningContent,
            "reasoningDuration": message.reasoningDurationSeconds,
            "modelID": message.modelID,
            "authorParticipantID": message.authorParticipantID,
            "authorName": message.authorName,
            "status": message.status.rawValue,
            "failureReason": message.failureReason,
            "attachmentsJSON": try persistenceJSONString(message.attachments),
            "imageAssetID": message.generatedImageAssetID,
            "revisedPrompt": message.revisedImagePrompt,
            "createdAt": message.createdAt.timeIntervalSinceReferenceDate
        ])
    )
    if enqueue {
        try enqueueOutbox(
            db,
            scope: scope,
            kind: .message,
            recordID: message.id.uuidString,
            operation: .upsert,
            payload: persistenceJSON(message),
            createdAt: message.createdAt
        )
    }
}

private func requiredMessageScope(
    _ db: Database,
    conversationID: UUID,
    override: Bool?
) throws -> SyncZoneScope {
    if let override { return syncZoneScope(isPrivate: override) }
    guard let row = try Row.fetchOne(
        db,
        sql: "SELECT is_private FROM conversations WHERE id = :id",
        arguments: persistenceArguments(["id": conversationID.uuidString])
    ) else {
        throw PersistenceError.missingConversation(conversationID)
    }
    let isPrivate: Bool = try row.decode(forColumn: "is_private")
    return syncZoneScope(isPrivate: isPrivate)
}

/// Coalesces pending writes by record identity. A later terminal version replaces
/// the pending payload instead of creating duplicate CloudKit operations.
private func enqueueOutbox(
    _ db: Database,
    scope: SyncZoneScope,
    kind: SyncRecordKind,
    recordID: String,
    operation: SyncOutboxOperation,
    payload: Data,
    createdAt: Date
) throws {
    let identity: [String: (any DatabaseValueConvertible)?] = [
        "scope": scope.rawValue,
        "kind": kind.rawValue,
        "recordID": recordID
    ]
    if let row = try Row.fetchOne(
        db,
        sql: """
        SELECT id FROM sync_outbox
        WHERE zone_scope = :scope AND record_kind = :kind AND record_id = :recordID
        ORDER BY id ASC LIMIT 1
        """,
        arguments: persistenceArguments(identity)
    ) {
        let id: Int64 = try row.decode(forColumn: "id")
        try db.execute(
            sql: """
            UPDATE sync_outbox
            SET operation = :operation, payload_json = :payload
            WHERE id = :id
            """,
            arguments: persistenceArguments([
                "id": id,
                "operation": operation.rawValue,
                "payload": payload
            ])
        )
    } else {
        try db.execute(
            sql: """
            INSERT INTO sync_outbox
                (zone_scope, record_kind, record_id, operation, payload_json, created_at)
            VALUES
                (:scope, :kind, :recordID, :operation, :payload, :createdAt)
            """,
            arguments: persistenceArguments([
                "scope": scope.rawValue,
                "kind": kind.rawValue,
                "recordID": recordID,
                "operation": operation.rawValue,
                "payload": payload,
                "createdAt": createdAt.timeIntervalSinceReferenceDate
            ])
        )
    }
}

// MARK: - Sidebar query

private func sidebarConversations(
    _ db: Database,
    filter: SidebarFilter,
    query: String,
    participantID: String?
) throws -> [Conversation] {
    let rows = try Row.fetchAll(
        db,
        sql: "SELECT * FROM conversations WHERE is_deleted = 0"
    )
    let conversations = try rows.map { try conversation(from: $0) }
    var imageConversationIDs: Set<UUID> = []
    var bodies: [UUID: [String]] = [:]
    let messageRows = try Row.fetchAll(
        db,
        sql: "SELECT conversation_id, content, generated_image_asset_id FROM messages"
    )
    for row in messageRows {
        let conversationID = try uuid(
            from: row.decode(String.self, forColumn: "conversation_id"),
            column: "conversation_id"
        )
        bodies[conversationID, default: []].append(
            try row.decode(String.self, forColumn: "content")
        )
        let assetID: String? = try row.decode(forColumn: "generated_image_asset_id")
        if assetID != nil { imageConversationIDs.insert(conversationID) }
    }

    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return conversations.filter { conversation in
        let matchesFilter: Bool
        switch filter {
        case .everyone:
            matchesFilter = true
        case .mine:
            if conversation.isPrivate { matchesFilter = true }
            else if let participantID {
                matchesFilter = conversation.createdByParticipantID == participantID
            } else {
                matchesFilter = conversation.createdByParticipantID == nil
            }
        case .images:
            matchesFilter = conversation.hasGeneratedImages
                || imageConversationIDs.contains(conversation.id)
        }
        guard matchesFilter else { return false }
        guard !needle.isEmpty else { return true }
        if conversation.title.range(of: needle, options: .caseInsensitive) != nil {
            return true
        }
        return (bodies[conversation.id] ?? []).contains { body in
            body.range(of: needle, options: .caseInsensitive) != nil
        }
    }.sorted { lhs, rhs in
        if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
