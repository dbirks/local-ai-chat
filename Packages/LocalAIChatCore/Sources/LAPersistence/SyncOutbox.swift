import Foundation
import GRDB
import LACModels

public struct SyncOutboxEntry: Codable, Equatable, Sendable, Identifiable {
    public let id: Int64
    public let zoneScope: SyncZoneScope
    public let recordKind: SyncRecordKind
    public let recordID: String
    public let operation: SyncOutboxOperation
    public let payloadJSON: Data
    public let createdAt: Date

    public init(
        id: Int64,
        zoneScope: SyncZoneScope,
        recordKind: SyncRecordKind,
        recordID: String,
        operation: SyncOutboxOperation,
        payloadJSON: Data,
        createdAt: Date
    ) {
        self.id = id
        self.zoneScope = zoneScope
        self.recordKind = recordKind
        self.recordID = recordID
        self.operation = operation
        self.payloadJSON = payloadJSON
        self.createdAt = createdAt
    }
}

/// The persistence contract consumed by both sync engines and the mock planner.
public protocol SyncOutboxStore: SyncOutboxStoring {}

internal func persistenceJSON<T: Encodable>(_ value: T) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(value)
}

internal func persistenceJSONString<T: Encodable>(_ value: T) throws -> String {
    String(decoding: try persistenceJSON(value), as: UTF8.self)
}

internal func syncZoneScope(isPrivate: Bool) -> SyncZoneScope {
    isPrivate ? .privateChats : .familyLibrary
}

/// A small dependency-free SHA-256 implementation keeps model record IDs
/// stable on every platform without making this layer depend on a sync adapter.
private enum SyncRecordIDHash {
    static func prefix(_ value: String, length: Int = 16) -> String {
        let hex = sha256Hex(value)
        return String(hex.prefix(max(0, min(length, hex.count))))
    }

    private static func sha256Hex(_ value: String) -> String {
        var message = Array(value.utf8)
        let bitLength = UInt64(message.count) &* 8
        message.append(0x80)
        while message.count % 64 != 56 { message.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) {
            message.append(UInt8((bitLength >> UInt64(shift)) & 0xff))
        }

        var hash: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
            0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
        ]
        let constants: [UInt32] = [
            0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
            0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
            0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
            0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
            0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
            0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
            0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
            0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
        ]

        for chunkStart in stride(from: 0, to: message.count, by: 64) {
            var words = [UInt32](repeating: 0, count: 64)
            for index in 0..<16 {
                let offset = chunkStart + index * 4
                words[index] = UInt32(message[offset]) << 24
                    | UInt32(message[offset + 1]) << 16
                    | UInt32(message[offset + 2]) << 8
                    | UInt32(message[offset + 3])
            }
            for index in 16..<64 {
                let s0 = rotateRight(words[index - 15], 7) ^ rotateRight(words[index - 15], 18) ^ (words[index - 15] >> 3)
                let s1 = rotateRight(words[index - 2], 17) ^ rotateRight(words[index - 2], 19) ^ (words[index - 2] >> 10)
                words[index] = words[index - 16] &+ s0 &+ words[index - 7] &+ s1
            }

            var a = hash[0], b = hash[1], c = hash[2], d = hash[3]
            var e = hash[4], f = hash[5], g = hash[6], h = hash[7]
            for index in 0..<64 {
                let sum1 = rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25)
                let choose = (e & f) ^ (~e & g)
                let temporary1 = h &+ sum1 &+ choose &+ constants[index] &+ words[index]
                let sum0 = rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22)
                let majority = (a & b) ^ (a & c) ^ (b & c)
                let temporary2 = sum0 &+ majority
                h = g; g = f; f = e; e = d &+ temporary1
                d = c; c = b; b = a; a = temporary1 &+ temporary2
            }
            hash[0] &+= a; hash[1] &+= b; hash[2] &+= c; hash[3] &+= d
            hash[4] &+= e; hash[5] &+= f; hash[6] &+= g; hash[7] &+= h
        }
        return hash.map { String(format: "%08x", $0) }.joined()
    }

    private static func rotateRight(_ value: UInt32, _ amount: Int) -> UInt32 {
        (value >> amount) | (value << (32 - amount))
    }
}

internal func syncRecordID(for kind: SyncRecordKind, id: String) -> String {
    switch kind {
    case .serverProfile:
        return "server-profile"
    case .modelCustomization:
        return "model-\(SyncRecordIDHash.prefix(id))"
    case .userPreferences:
        return "preferences"
    case .conversation, .message, .member, .memberStatus:
        return id
    }
}

internal func outboxEntry(from row: Row) throws -> SyncOutboxEntry {
    let scopeValue = try row.decode(String.self, forColumn: "zone_scope")
    guard let scope = SyncZoneScope(rawValue: scopeValue) else {
        throw PersistenceError.invalidStoredValue("zone_scope=\(scopeValue)")
    }
    let kindValue = try row.decode(String.self, forColumn: "record_kind")
    guard let kind = SyncRecordKind(rawValue: kindValue) else {
        throw PersistenceError.invalidStoredValue("record_kind=\(kindValue)")
    }
    let operationValue = try row.decode(String.self, forColumn: "operation")
    guard let operation = SyncOutboxOperation(rawValue: operationValue) else {
        throw PersistenceError.invalidStoredValue("operation=\(operationValue)")
    }
    return SyncOutboxEntry(
        id: try row.decode(Int64.self, forColumn: "id"),
        zoneScope: scope,
        recordKind: kind,
        recordID: try row.decode(String.self, forColumn: "record_id"),
        operation: operation,
        payloadJSON: try row.decode(Data.self, forColumn: "payload_json"),
        createdAt: Date(
            timeIntervalSinceReferenceDate: try row.decode(Double.self, forColumn: "created_at")
        )
    )
}

extension DatabaseManager: SyncOutboxStore {
    public func pendingEntries(
        for scope: SyncZoneScope,
        limit: Int
    ) async throws -> [SyncOutboxEntry] {
        guard limit > 0 else { return [] }
        return try await dbWriter.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                SELECT id, zone_scope, record_kind, record_id, operation,
                       payload_json, created_at
                FROM sync_outbox
                WHERE zone_scope = :scope
                ORDER BY id ASC
                LIMIT :limit
                """,
                arguments: persistenceArguments(["scope": scope.rawValue, "limit": limit])
            )
            return try rows.map { try outboxEntry(from: $0) }
        }
    }

    public func markDispatched(entryIDs: [Int64]) async throws {
        guard !entryIDs.isEmpty else { return }
        try await dbWriter.write { db in
            for id in entryIDs {
                try db.execute(
                    sql: "DELETE FROM sync_outbox WHERE id = :id",
                    arguments: persistenceArguments(["id": id])
                )
            }
        }
    }

    public func loadEngineState(for scopeKey: String) async throws -> Data? {
        try await dbWriter.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT state_data FROM sync_engine_state WHERE scope_key = :scopeKey",
                arguments: persistenceArguments(["scopeKey": scopeKey])
            ) else {
                return nil
            }
            let data: Data? = try row.decode(forColumn: "state_data")
            return data
        }
    }

    public func saveEngineState(_ data: Data, for scopeKey: String) async throws {
        try await dbWriter.write { db in
            try db.execute(
                sql: """
                INSERT INTO sync_engine_state (scope_key, state_data, updated_at)
                VALUES (:scopeKey, :stateData, :updatedAt)
                ON CONFLICT(scope_key) DO UPDATE SET
                    state_data = excluded.state_data,
                    updated_at = excluded.updated_at
                """,
                arguments: persistenceArguments([
                    "scopeKey": scopeKey,
                    "stateData": data,
                    "updatedAt": Date().timeIntervalSinceReferenceDate
                ])
            )
        }
    }

    /// A small convenience for UI badges and tests; the sync protocol itself
    /// remains bounded to the four operations above.
    public func pendingEntryCount(for scope: SyncZoneScope) async throws -> Int {
        try await dbWriter.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT COUNT(*) AS count FROM sync_outbox WHERE zone_scope = :scope",
                arguments: persistenceArguments(["scope": scope.rawValue])
            ) else {
                return 0
            }
            return try row.decode(Int.self, forColumn: "count")
        }
    }
}
