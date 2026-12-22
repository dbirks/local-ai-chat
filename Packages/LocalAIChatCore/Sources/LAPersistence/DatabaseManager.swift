import Foundation
import GRDB

/// Errors produced while reading or writing the local persistence layer.
public enum PersistenceError: Error, Equatable, Sendable {
    case invalidStoredValue(String)
    case missingConversation(UUID)
    case invalidPayload(String)
}

extension PersistenceError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidStoredValue(let value):
            return "Invalid stored persistence value: \(value)"
        case .missingConversation(let id):
            return "Conversation \(id.uuidString) does not exist"
        case .invalidPayload(let reason):
            return "Invalid persistence payload: \(reason)"
        }
    }
}

/// Owns the GRDB writer/pool for the application's local database.
///
/// The writer is immutable and GRDB serializes all access to it. The class is
/// therefore safe to share between actors; repository APIs provide actor
/// isolation at the domain level.
public final class DatabaseManager: @unchecked Sendable {
    public let dbWriter: any DatabaseWriter

    /// Opens an in-memory database when `databasePath` is nil, or a WAL-backed
    /// `DatabasePool` when a path is supplied. Migrations run exactly once per
    /// database version and are idempotent.
    public init(databasePath: String? = nil) throws {
        if let databasePath, databasePath != ":memory:" {
            let databaseURL = URL(fileURLWithPath: databasePath)
            try FileManager.default.createDirectory(
                at: databaseURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            var configuration = Configuration()
            configuration.journalMode = .wal
            configuration.foreignKeysEnabled = true
            dbWriter = try DatabasePool(path: databasePath, configuration: configuration)
        } else {
            dbWriter = try DatabaseQueue()
        }
        try Self.makeMigrator().migrate(dbWriter)
    }

    /// Uses an existing GRDB writer, which is useful for tests and previews.
    public init(writer: any DatabaseWriter) throws {
        dbWriter = writer
        try Self.makeMigrator().migrate(writer)
    }

    public convenience init(dbWriter: any DatabaseWriter) throws {
        try self.init(writer: dbWriter)
    }

    public convenience init(path: String) throws {
        try self.init(databasePath: path)
    }

    public convenience init(databaseURL: URL) throws {
        try self.init(databasePath: databaseURL.path)
    }

    public static func inMemory() throws -> DatabaseManager {
        try DatabaseManager()
    }

    /// Reapplying the migrator is safe and is useful during application launch.
    public func migrate() throws {
        try Self.makeMigrator().migrate(dbWriter)
    }

    public static func makeMigrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1_initial") { db in
            try db.execute(sql: PersistenceSchema.v1Initial)
        }
        return migrator
    }
}

/// SQL is kept in one migration so a fresh install and an upgraded database
/// follow precisely the same schema path. REAL date columns use
/// `Date.timeIntervalSinceReferenceDate` for lossless Date round-trips.
internal enum PersistenceSchema: Sendable {
    static let v1Initial = """
    CREATE TABLE IF NOT EXISTS server_profiles (
        id TEXT PRIMARY KEY,
        singleton INTEGER NOT NULL DEFAULT 1 UNIQUE CHECK (singleton = 1),
        name TEXT NOT NULL,
        base_url TEXT NOT NULL,
        allow_private_chats INTEGER NOT NULL,
        updated_at REAL NOT NULL
    );

    CREATE TABLE IF NOT EXISTS model_customizations (
        raw_model_id TEXT PRIMARY KEY,
        display_name TEXT NOT NULL,
        icon_json TEXT NOT NULL,
        color TEXT NOT NULL,
        capability_overrides_json TEXT NOT NULL,
        hidden INTEGER NOT NULL,
        updated_at REAL NOT NULL
    );

    CREATE TABLE IF NOT EXISTS conversations (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        is_private INTEGER NOT NULL,
        created_by_participant_id TEXT,
        created_by_name TEXT NOT NULL,
        created_by_color_index INTEGER NOT NULL,
        default_model_id TEXT,
        has_generated_images INTEGER NOT NULL,
        is_deleted INTEGER NOT NULL,
        created_at REAL NOT NULL,
        updated_at REAL NOT NULL
    );

    CREATE TABLE IF NOT EXISTS messages (
        id TEXT PRIMARY KEY,
        conversation_id TEXT NOT NULL,
        role TEXT NOT NULL,
        content TEXT NOT NULL,
        reasoning_content TEXT,
        reasoning_duration_seconds REAL,
        model_id TEXT,
        author_participant_id TEXT,
        author_name TEXT,
        status TEXT NOT NULL,
        failure_reason TEXT,
        attachments_json TEXT NOT NULL DEFAULT '[]',
        generated_image_asset_id TEXT,
        revised_image_prompt TEXT,
        created_at REAL NOT NULL
    );

    CREATE TABLE IF NOT EXISTS user_preferences (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        payload_json TEXT NOT NULL,
        updated_at REAL NOT NULL
    );

    CREATE TABLE IF NOT EXISTS sync_outbox (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        zone_scope TEXT NOT NULL,
        record_kind TEXT NOT NULL,
        record_id TEXT NOT NULL,
        operation TEXT NOT NULL,
        payload_json BLOB NOT NULL,
        created_at REAL NOT NULL
    );

    CREATE TABLE IF NOT EXISTS sync_engine_state (
        scope_key TEXT PRIMARY KEY,
        state_data BLOB,
        updated_at REAL NOT NULL
    );

    CREATE INDEX IF NOT EXISTS conversations_sidebar_idx
        ON conversations (is_deleted, updated_at);
    CREATE INDEX IF NOT EXISTS messages_conversation_idx
        ON messages (conversation_id, created_at);
    CREATE INDEX IF NOT EXISTS messages_status_idx
        ON messages (status);
    CREATE INDEX IF NOT EXISTS sync_outbox_scope_idx
        ON sync_outbox (zone_scope, id);
    """
}

/// Named arguments make the SQL calls below readable and keep optional SQLite
/// values explicit. GRDB's existential optional form supports NULL as well as
/// every scalar type used by the schema.
internal func persistenceArguments(
    _ values: [String: (any DatabaseValueConvertible)?]
) -> StatementArguments {
    StatementArguments(values)
}
