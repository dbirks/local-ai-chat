import Foundation
import LACModels

/// A platform-neutral record change crossing a CloudKit-like transport boundary.
public struct SyncRecordEnvelope: Codable, Equatable, Hashable, Sendable {
    public var zoneScope: SyncZoneScope
    public var recordKind: SyncRecordKind
    public var recordID: String
    public var operation: SyncOutboxOperation
    public var payloadJSON: Data
    public var modifiedAt: Date
    /// Optional provenance used only for deterministic conflict tie-breaking.
    public var sourceDeviceID: String?

    public init(
        zoneScope: SyncZoneScope,
        recordKind: SyncRecordKind,
        recordID: String,
        operation: SyncOutboxOperation,
        payloadJSON: Data,
        modifiedAt: Date,
        sourceDeviceID: String? = nil
    ) {
        self.zoneScope = zoneScope
        self.recordKind = recordKind
        self.recordID = recordID
        self.operation = operation
        self.payloadJSON = payloadJSON
        self.modifiedAt = modifiedAt
        self.sourceDeviceID = sourceDeviceID
    }

    public var recordType: String {
        CloudKitSchema.recordType(for: recordKind)
    }
}

public struct CloudSyncPullResult: Equatable, Sendable {
    public let envelopes: [SyncRecordEnvelope]
    /// Opaque revision token. It is persisted only after the caller applies the
    /// returned envelopes, so a failed local apply can be replayed safely.
    public let state: Data

    public init(envelopes: [SyncRecordEnvelope], state: Data) {
        self.envelopes = envelopes
        self.state = state
    }
}

public struct CloudSyncBatchResult: Equatable, Sendable {
    public let pushed: Int
    public let pulled: Int
    public let state: Data?

    public init(pushed: Int, pulled: Int, state: Data?) {
        self.pushed = pushed
        self.pulled = pulled
        self.state = state
    }
}

public enum CloudSyncDeviceRole: String, Sendable {
    case owner
    case participant
}

public enum CloudSyncMockDatabase: String, Sendable {
    case privateDB
    case sharedDB
}

public enum CloudSyncError: Error, Equatable, Sendable {
    case batchTooLarge(Int)
    case zoneMismatch
    case readOnlyParticipant
    case shareNotAccepted(String)
    case privateRecordInSharedZone
    case invalidStateToken
    case staleRecord(String)
    case missingRemoteChangeHandler
    case invalidEnvelope(String)
}

extension CloudSyncError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .batchTooLarge(let count):
            return "A CloudKit batch cannot contain more than 250 records (received \(count))"
        case .zoneMismatch:
            return "Every envelope in a push must belong to the requested zone"
        case .readOnlyParticipant:
            return "A read-only participant cannot write to FamilyLibraryZone"
        case .shareNotAccepted(let deviceID):
            return "Device \(deviceID) has not accepted the family share"
        case .privateRecordInSharedZone:
            return "Private chat data cannot be written to the family zone"
        case .invalidStateToken:
            return "The sync engine state token is not valid"
        case .staleRecord(let recordID):
            return "A newer version of \(recordID) already exists"
        case .missingRemoteChangeHandler:
            return "Fetched changes require a remote-change handler before the state token can advance"
        case .invalidEnvelope(let reason):
            return "Invalid sync envelope: \(reason)"
        }
    }
}

/// Zone-scoped transport contract used by both production adapters and tests.
public protocol CloudSyncTransport: Sendable {
    func push(_ envelopes: [SyncRecordEnvelope], zoneScope: SyncZoneScope) async throws
    func pull(zoneScope: SyncZoneScope, state: Data?) async throws -> CloudSyncPullResult
}

public extension CloudSyncTransport {
    /// Convenience pull for callers that do not need to persist a state token.
    func pull(zoneScope: SyncZoneScope) async throws -> [SyncRecordEnvelope] {
        try await pull(zoneScope: zoneScope, state: nil).envelopes
    }

    func push(_ envelopes: [SyncRecordEnvelope], to zoneScope: SyncZoneScope) async throws {
        try await push(envelopes, zoneScope: zoneScope)
    }
}

/// The minimal outbox contract shared by the planner and the Apple coordinator.
/// `SyncOutboxStore` adopts this protocol in its owning worker's file.
public protocol SyncOutboxStoring: Sendable {
    func pendingEntries(for zoneScope: SyncZoneScope, limit: Int) async throws -> [SyncOutboxEntry]
    func markDispatched(entryIDs: [Int64]) async throws
    func loadEngineState(for scope: String) async throws -> Data?
    func saveEngineState(_ data: Data, for scope: String) async throws
}

/// A device identity in the deterministic multi-device mock.
public struct CloudSyncDevice: Equatable, Sendable {
    public let id: String
    public let accountID: String
    public let role: CloudSyncDeviceRole
    public var permission: FamilyPermission
    public var isFamilyShareAccepted: Bool

    public init(
        id: String,
        accountID: String,
        role: CloudSyncDeviceRole,
        permission: FamilyPermission = .chat,
        isFamilyShareAccepted: Bool = false
    ) {
        self.id = id
        self.accountID = accountID
        self.role = role
        self.permission = permission
        self.isFamilyShareAccepted = isFamilyShareAccepted
    }
}

private struct CloudSyncStoredRecord {
    let envelope: SyncRecordEnvelope
    let revision: UInt64
}

private struct CloudSyncRecordKey: Hashable {
    let kind: SyncRecordKind
    let id: String
}

private enum CloudSyncDatabaseKey: Hashable {
    case privateDB
    case sharedDB
}

/// Shared state for the in-memory transport. Each `InMemoryCloudSyncTransport`
/// is one device endpoint; devices sharing this store can synchronize with one
/// another while retaining separate private databases.
public actor CloudSyncMockStore {
    public static let ownerAccountID = "owner-account"
    public static let participantAccountID = "participant-account"

    private var devices: [String: CloudSyncDevice] = [:]
    private var databases: [String: [CloudSyncDatabaseKey: [SyncZoneScope: [CloudSyncRecordKey: CloudSyncStoredRecord]]]] = [:]
    private var revision: UInt64 = 0
    private var sharingEnabled = true
    private var pushBatchSizes: [SyncZoneScope: [Int]] = [:]

    public init() {}

    public func ensureDevice(
        id: String,
        accountID: String,
        role: CloudSyncDeviceRole
    ) -> CloudSyncDevice {
        if let existing = devices[id] {
            return existing
        }
        let device = CloudSyncDevice(
            id: id,
            accountID: accountID,
            role: role,
            isFamilyShareAccepted: role == .owner
        )
        devices[id] = device
        return device
    }

    public func inviteParticipant(
        _ deviceID: String,
        accountID: String = InMemoryCloudSyncTransport.participantAccountID,
        permission: FamilyPermission = .chat
    ) {
        var device = ensureDevice(id: deviceID, accountID: accountID, role: .participant)
        device.permission = permission
        device.isFamilyShareAccepted = false
        devices[deviceID] = device
    }

    public func acceptParticipant(_ deviceID: String) {
        guard var device = devices[deviceID] else { return }
        device.isFamilyShareAccepted = true
        devices[deviceID] = device
    }

    public func setParticipantPermission(_ deviceID: String, _ permission: FamilyPermission) {
        guard var device = devices[deviceID] else { return }
        device.permission = permission
        devices[deviceID] = device
    }

    public func removeParticipant(_ deviceID: String) {
        guard var device = devices[deviceID] else { return }
        device.isFamilyShareAccepted = false
        devices[deviceID] = device
        clearSharedFamilyRecords(for: deviceID)
    }

    /// Revokes family access without touching any device's private database.
    public func stopSharing() {
        sharingEnabled = false
        let participantIDs = devices.values.filter { $0.role == .participant }.map(\.id)
        for id in participantIDs {
            guard var device = devices[id] else { continue }
            device.isFamilyShareAccepted = false
            devices[id] = device
            clearSharedFamilyRecords(for: id)
        }
    }

    public func restartSharing() {
        sharingEnabled = true
    }

    public func push(
        device: CloudSyncDevice,
        envelopes: [SyncRecordEnvelope],
        zoneScope: SyncZoneScope
    ) async throws {
        guard !envelopes.isEmpty else { return }
        guard envelopes.count <= CloudKitSchema.maxRecordsPerBatch else {
            throw CloudSyncError.batchTooLarge(envelopes.count)
        }
        guard envelopes.allSatisfy({ $0.zoneScope == zoneScope }) else {
            throw CloudSyncError.zoneMismatch
        }

        let currentDevice = ensureDevice(
            id: device.id,
            accountID: device.accountID,
            role: device.role
        )
        try validateWritePolicy(currentDevice, zoneScope: zoneScope)
        for envelope in envelopes {
            try validatePrivacy(envelope, zoneScope: zoneScope)
        }

        let targets = try targetDevices(for: currentDevice, zoneScope: zoneScope)
        pushBatchSizes[zoneScope, default: []].append(envelopes.count)
        // Validate the complete batch before changing any database. A stale
        // record therefore cannot result in a partially applied batch.
        for (target, database) in targets {
            for envelope in envelopes {
                let key = CloudSyncRecordKey(kind: envelope.recordKind, id: envelope.recordID)
                if let existing = record(at: target.id, database: database, zoneScope: zoneScope, key: key),
                   !shouldReplace(existing.envelope, with: envelope) {
                    throw CloudSyncError.staleRecord(envelope.recordID)
                }
            }
        }

        for (target, database) in targets {
            for envelope in envelopes {
                revision &+= 1
                let key = CloudSyncRecordKey(kind: envelope.recordKind, id: envelope.recordID)
                let stored = CloudSyncStoredRecord(envelope: envelope, revision: revision)
                var zones = databases[target.id, default: [:]][database, default: [:]]
                var zoneRecords = zones[zoneScope, default: [:]]
                zoneRecords[key] = stored
                zones[zoneScope] = zoneRecords
                var deviceDatabases = databases[target.id, default: [:]]
                deviceDatabases[database] = zones
                databases[target.id] = deviceDatabases
            }
        }
    }

    public func pull(
        device: CloudSyncDevice,
        zoneScope: SyncZoneScope,
        state: Data?
    ) async throws -> CloudSyncPullResult {
        let currentDevice = ensureDevice(
            id: device.id,
            accountID: device.accountID,
            role: device.role
        )
        try validateReadPolicy(currentDevice, zoneScope: zoneScope)
        let database: CloudSyncDatabaseKey = currentDevice.role == .participant && zoneScope == .familyLibrary
            ? .sharedDB
            : .privateDB
        let afterRevision = try decodeRevision(state)
        let records = databases[currentDevice.id, default: [:]][database, default: [:]][zoneScope, default: [:]]
        let visible = records.values.filter { $0.revision > afterRevision }
            .sorted { lhs, rhs in
                if lhs.revision != rhs.revision { return lhs.revision < rhs.revision }
                if lhs.envelope.recordID != rhs.envelope.recordID {
                    return lhs.envelope.recordID < rhs.envelope.recordID
                }
                return lhs.envelope.recordKind.rawValue < rhs.envelope.recordKind.rawValue
            }
        return CloudSyncPullResult(
            envelopes: visible.map(\.envelope),
            state: encodeRevision(revision)
        )
    }

    public func snapshot(
        deviceID: String,
        zoneScope: SyncZoneScope,
        database: CloudSyncMockDatabase? = nil
    ) -> [SyncRecordEnvelope] {
        guard let device = devices[deviceID] else { return [] }
        let keys: [CloudSyncDatabaseKey]
        if let database {
            keys = [database == .privateDB ? .privateDB : .sharedDB]
        } else if device.role == .participant && zoneScope == .familyLibrary {
            keys = [.sharedDB]
        } else {
            keys = [.privateDB]
        }
        var result: [SyncRecordEnvelope] = []
        for key in keys {
            let records = databases[deviceID, default: [:]][key, default: [:]][zoneScope, default: [:]]
            result.append(contentsOf: records.values.map(\.envelope))
        }
        return result.sorted { lhs, rhs in
            if lhs.recordID != rhs.recordID { return lhs.recordID < rhs.recordID }
            return lhs.recordKind.rawValue < rhs.recordKind.rawValue
        }
    }

    public func recordCount(deviceID: String, zoneScope: SyncZoneScope) -> Int {
        snapshot(deviceID: deviceID, zoneScope: zoneScope).count
    }

    public func pushBatchSizes(zoneScope: SyncZoneScope) -> [Int] {
        pushBatchSizes[zoneScope] ?? []
    }

    private func validateWritePolicy(_ device: CloudSyncDevice, zoneScope: SyncZoneScope) throws {
        if zoneScope == .familyLibrary {
            guard sharingEnabled else { throw CloudSyncError.shareNotAccepted(device.id) }
            if device.role == .participant {
                guard device.isFamilyShareAccepted else {
                    throw CloudSyncError.shareNotAccepted(device.id)
                }
                guard device.permission == .chat else { throw CloudSyncError.readOnlyParticipant }
            }
        }
    }

    private func validateReadPolicy(_ device: CloudSyncDevice, zoneScope: SyncZoneScope) throws {
        if zoneScope == .familyLibrary && device.role == .participant {
            guard sharingEnabled, device.isFamilyShareAccepted else {
                throw CloudSyncError.shareNotAccepted(device.id)
            }
        }
    }

    private func targetDevices(
        for device: CloudSyncDevice,
        zoneScope: SyncZoneScope
    ) throws -> [(CloudSyncDevice, CloudSyncDatabaseKey)] {
        var result: [(CloudSyncDevice, CloudSyncDatabaseKey)] = []
        if zoneScope == .privateChats {
            for candidate in devices.values where candidate.accountID == device.accountID {
                result.append((candidate, .privateDB))
            }
            return result
        }

        if device.role == .owner {
            for candidate in devices.values where candidate.role == .owner && candidate.accountID == device.accountID {
                result.append((candidate, .privateDB))
            }
        } else {
            for candidate in devices.values where candidate.role == .owner && candidate.accountID == Self.ownerAccountID {
                result.append((candidate, .privateDB))
            }
        }
        for candidate in devices.values where candidate.role == .participant && candidate.isFamilyShareAccepted {
            result.append((candidate, .sharedDB))
        }
        return result
    }

    private func validatePrivacy(_ envelope: SyncRecordEnvelope, zoneScope: SyncZoneScope) throws {
        let dictionary: [String: Any]
        if let json = try? JSONSerialization.jsonObject(with: envelope.payloadJSON),
           let object = json as? [String: Any] {
            dictionary = object
        } else {
            dictionary = [:]
        }
        if zoneScope == .familyLibrary {
            if dictionary["isPrivate"] as? Bool == true || dictionary["private"] as? Bool == true {
                throw CloudSyncError.privateRecordInSharedZone
            }
            if envelope.recordKind == .userPreferences {
                throw CloudSyncError.privateRecordInSharedZone
            }
        } else {
            let privateKinds: Set<SyncRecordKind> = [.conversation, .message, .userPreferences]
            guard privateKinds.contains(envelope.recordKind) else {
                throw CloudSyncError.invalidEnvelope("shared record kind in PrivateChatsZone")
            }
            if envelope.recordKind == .conversation, dictionary["isPrivate"] as? Bool == false {
                throw CloudSyncError.invalidEnvelope("shared conversation in PrivateChatsZone")
            }
        }
    }

    private func shouldReplace(_ existing: SyncRecordEnvelope, with incoming: SyncRecordEnvelope) -> Bool {
        if existing.modifiedAt != incoming.modifiedAt {
            return incoming.modifiedAt > existing.modifiedAt
        }
        let incomingTie = "\(incoming.sourceDeviceID ?? ""):\(payloadSortKey(incoming.payloadJSON))"
        let existingTie = "\(existing.sourceDeviceID ?? ""):\(payloadSortKey(existing.payloadJSON))"
        return incomingTie >= existingTie
    }

    private func payloadSortKey(_ data: Data) -> String {
        String(data: data, encoding: .utf8) ?? data.base64EncodedString()
    }

    private func record(
        at deviceID: String,
        database: CloudSyncDatabaseKey,
        zoneScope: SyncZoneScope,
        key: CloudSyncRecordKey
    ) -> CloudSyncStoredRecord? {
        databases[deviceID, default: [:]][database, default: [:]][zoneScope, default: [:]][key]
    }

    private func clearSharedFamilyRecords(for deviceID: String) {
        var deviceDatabases = databases[deviceID, default: [:]]
        var sharedZones = deviceDatabases[.sharedDB, default: [:]]
        sharedZones.removeValue(forKey: .familyLibrary)
        deviceDatabases[.sharedDB] = sharedZones
        databases[deviceID] = deviceDatabases
    }

    private func encodeRevision(_ value: UInt64) -> Data {
        var bytes = [UInt8](repeating: 0, count: 8)
        for index in 0..<8 {
            bytes[7 - index] = UInt8((value >> UInt64(index * 8)) & 0xff)
        }
        return Data(bytes)
    }

    private func decodeRevision(_ data: Data?) throws -> UInt64 {
        guard let data else { return 0 }
        guard data.count == 8 else { throw CloudSyncError.invalidStateToken }
        var value: UInt64 = 0
        for byte in data {
            value = (value << 8) | UInt64(byte)
        }
        return value
    }
}

/// One device endpoint backed by a shared `CloudSyncMockStore`.
public actor InMemoryCloudSyncTransport: CloudSyncTransport {
    public let deviceID: String
    public let accountID: String
    public let role: CloudSyncDeviceRole
    private let store: CloudSyncMockStore

    public init(
        deviceID: String = "owner",
        accountID: String? = nil,
        role: CloudSyncDeviceRole = .owner,
        store: CloudSyncMockStore? = nil
    ) {
        self.deviceID = deviceID
        self.role = role
        self.accountID = accountID ?? (role == .owner ? CloudSyncMockStore.ownerAccountID : CloudSyncMockStore.participantAccountID)
        self.store = store ?? CloudSyncMockStore()
    }

    /// Creates an owner and an already-accepted chat participant sharing one store.
    public static func makeOwnerParticipantPair(
        store: CloudSyncMockStore? = nil,
        permission: FamilyPermission = .chat
    ) async -> (owner: InMemoryCloudSyncTransport, participant: InMemoryCloudSyncTransport) {
        let resolvedStore = store ?? CloudSyncMockStore()
        let owner = InMemoryCloudSyncTransport(store: resolvedStore)
        let participant = InMemoryCloudSyncTransport(
            deviceID: "participant",
            role: .participant,
            store: resolvedStore
        )
        await resolvedStore.inviteParticipant("participant", permission: permission)
        await resolvedStore.acceptParticipant("participant")
        return (owner, participant)
    }

    public func push(_ envelopes: [SyncRecordEnvelope], zoneScope: SyncZoneScope) async throws {
        let device = await store.ensureDevice(id: deviceID, accountID: accountID, role: role)
        try await store.push(device: device, envelopes: envelopes, zoneScope: zoneScope)
    }

    public func pull(zoneScope: SyncZoneScope, state: Data?) async throws -> CloudSyncPullResult {
        let device = await store.ensureDevice(id: deviceID, accountID: accountID, role: role)
        return try await store.pull(device: device, zoneScope: zoneScope, state: state)
    }

    public func setParticipantPermission(_ permission: FamilyPermission) async {
        await store.setParticipantPermission(deviceID, permission)
    }

    public func snapshot(zoneScope: SyncZoneScope, database: CloudSyncMockDatabase? = nil) async -> [SyncRecordEnvelope] {
        await store.snapshot(deviceID: deviceID, zoneScope: zoneScope, database: database)
    }
}

/// Drains the local outbox and applies remote changes in bounded batches.
public actor SyncBatchPlanner {
    private let outbox: any SyncOutboxStoring
    private let transport: any CloudSyncTransport
    private let onRemoteChanges: (@Sendable (SyncZoneScope, [SyncRecordEnvelope]) async throws -> Void)?
    private let stateKeyOverride: String?
    private var role: CloudSyncDeviceRole
    private var permission: FamilyPermission

    public init<Outbox: SyncOutboxStoring>(
        outbox: Outbox,
        transport: any CloudSyncTransport,
        role: CloudSyncDeviceRole = .owner,
        permission: FamilyPermission = .chat,
        stateKey: String? = nil,
        onRemoteChanges: (@Sendable (SyncZoneScope, [SyncRecordEnvelope]) async throws -> Void)? = nil
    ) {
        self.outbox = outbox
        self.transport = transport
        self.role = role
        self.permission = permission
        self.stateKeyOverride = stateKey
        self.onRemoteChanges = onRemoteChanges
    }

    public func setRoleAndPermission(role: CloudSyncDeviceRole, permission: FamilyPermission) {
        self.role = role
        self.permission = permission
    }

    @discardableResult
    public func drainOutbox(zoneScope: SyncZoneScope) async throws -> Int {
        if role == .participant && zoneScope == .familyLibrary && permission == .readOnly {
            throw CloudSyncError.readOnlyParticipant
        }
        var total = 0
        while true {
            let entries = try await outbox.pendingEntries(
                for: zoneScope,
                limit: CloudKitSchema.maxRecordsPerBatch
            )
            guard !entries.isEmpty else { break }
            let batch = Array(entries.prefix(CloudKitSchema.maxRecordsPerBatch))
            let envelopes = batch.map { entry in
                SyncRecordEnvelope(
                    zoneScope: entry.zoneScope,
                    recordKind: entry.recordKind,
                    recordID: entry.recordID,
                    operation: entry.operation,
                    payloadJSON: entry.payloadJSON,
                    modifiedAt: entry.createdAt
                )
            }
            try await transport.push(envelopes, zoneScope: zoneScope)
            try await outbox.markDispatched(entryIDs: batch.map(\.id))
            total += batch.count
            if batch.count < CloudKitSchema.maxRecordsPerBatch { break }
        }
        return total
    }

    @discardableResult
    public func fetchRemote(zoneScope: SyncZoneScope) async throws -> Int {
        let stateKey = stateKeyOverride ?? zoneScope.rawValue
        let previousState = try await outbox.loadEngineState(for: stateKey)
        let result = try await transport.pull(zoneScope: zoneScope, state: previousState)
        if !result.envelopes.isEmpty {
            guard let onRemoteChanges else { throw CloudSyncError.missingRemoteChangeHandler }
            for batch in cloudSyncChunks(result.envelopes, maximum: CloudKitSchema.maxRecordsPerBatch) {
                try await onRemoteChanges(zoneScope, batch)
            }
        }
        // The token is advanced only after every local apply succeeds. If saving
        // the token fails, replay is safe because record application is keyed by ID.
        try await outbox.saveEngineState(result.state, for: stateKey)
        return result.envelopes.count
    }

    @discardableResult
    public func sync(zoneScope: SyncZoneScope) async throws -> CloudSyncBatchResult {
        var pushed = 0
        // Read-only participants may continue pulling, but their outbox is left
        // untouched rather than being falsely acknowledged as dispatched.
        if role != .participant || zoneScope != .familyLibrary || permission != .readOnly {
            pushed = try await drainOutbox(zoneScope: zoneScope)
        }
        let pulled = try await fetchRemote(zoneScope: zoneScope)
        let state = try await outbox.loadEngineState(for: stateKeyOverride ?? zoneScope.rawValue)
        return CloudSyncBatchResult(pushed: pushed, pulled: pulled, state: state)
    }

    @discardableResult
    public func syncNow(zoneScope: SyncZoneScope) async throws -> CloudSyncBatchResult {
        try await sync(zoneScope: zoneScope)
    }
}

private func cloudSyncChunks<T>(_ values: [T], maximum: Int) -> [[T]] {
    guard maximum > 0 else { return [] }
    var result: [[T]] = []
    var index = 0
    while index < values.count {
        let end = min(index + maximum, values.count)
        result.append(Array(values[index..<end]))
        index = end
    }
    return result
}
