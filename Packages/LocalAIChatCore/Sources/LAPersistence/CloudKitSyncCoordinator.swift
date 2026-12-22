#if canImport(CloudKit)
import CloudKit
import Foundation
import LACModels

public enum CloudKitDatabaseScope: String, Sendable {
    case privateDB = "private"
    case sharedDB = "shared"
}

public enum CloudKitConflictPolicy: String, Sendable {
    case serverWins
    case lastWriterWins
}

public typealias CloudKitRecordProvider = @Sendable (CKRecord.ID) async -> CKRecord?
public typealias CloudKitFetchedChangesHandler = @Sendable (
    CloudKitDatabaseScope,
    [CKRecord],
    [CKRecord.ID]
) async throws -> Void
public typealias CloudKitSentChangesHandler = @Sendable (
    CloudKitDatabaseScope,
    [CKRecord]
) async -> Void

/// Coordinates the owner's private database and a participant's shared database.
/// Local record materialization and fetched-change persistence are supplied by
/// the persistence layer so this adapter remains independent of GRDB details.
public actor CloudKitSyncCoordinator: CKSyncEngineDelegate {
    public let container: CKContainer
    public var conflictPolicy: CloudKitConflictPolicy = .lastWriterWins

    private let stateStore: any SyncOutboxStoring
    private let recordProvider: CloudKitRecordProvider
    private let fetchedChangesHandler: CloudKitFetchedChangesHandler
    private let sentChangesHandler: CloudKitSentChangesHandler?
    private let automaticallySync: Bool
    private let isParticipant: Bool

    private var privateEngine: CKSyncEngine?
    private var sharedEngine: CKSyncEngine?
    private var configured = false
    private var sharedZoneIDs: Set<CKRecordZone.ID> = []
    private var currentStatus: SyncStatus = .idle
    private var pendingState: [CloudKitDatabaseScope: CKSyncEngine.State.Serialization] = [:]
    private var fetchInProgress: Set<CloudKitDatabaseScope> = []
    private var outboxEntries: [CloudKitDatabaseScope: [Int64: SyncOutboxEntry]] = [:]

    public init(
        container: CKContainer = CKContainer(identifier: CloudKitSchema.containerID),
        stateStore: any SyncOutboxStoring,
        recordProvider: @escaping CloudKitRecordProvider,
        fetchedChangesHandler: @escaping CloudKitFetchedChangesHandler,
        sentChangesHandler: CloudKitSentChangesHandler? = nil,
        automaticallySync: Bool = false,
        isParticipant: Bool = false
    ) {
        self.container = container
        self.stateStore = stateStore
        self.recordProvider = recordProvider
        self.fetchedChangesHandler = fetchedChangesHandler
        self.sentChangesHandler = sentChangesHandler
        self.automaticallySync = automaticallySync
        self.isParticipant = isParticipant
    }

    public var status: SyncStatus {
        currentStatus
    }

    /// Binds a zone discovered after share acceptance. The participant engine
    /// never recreates or fetches an unbound shared zone.
    public func bindSharedZone(_ zoneID: CKRecordZone.ID) {
        sharedZoneIDs.insert(zoneID)
    }

    public func unbindSharedZone(_ zoneID: CKRecordZone.ID) {
        sharedZoneIDs.remove(zoneID)
    }

    public func syncNow() async throws {
        do {
            currentStatus = .syncing
            try await configureEngines()
            guard let privateEngine, let sharedEngine else { return }
            try await privateEngine.fetchChanges()
            try await privateEngine.sendChanges()
            if !sharedZoneIDs.isEmpty {
                try await sharedEngine.fetchChanges()
                try await sharedEngine.sendChanges()
            }
            currentStatus = .synced(Date())
        } catch {
            currentStatus = .error(String(describing: error))
            throw error
        }
    }

    /// Converts pending outbox rows into CKSyncEngine pending changes. Rows are
    /// acknowledged only by the corresponding sent-record event, never merely
    /// because they were added to an engine.
    public func enqueuePendingChanges() async throws {
        try await configureEngines()
        for zoneScope in SyncZoneScope.allCases {
            let entries = try await stateStore.pendingEntries(
                for: zoneScope,
                limit: CloudKitSchema.maxRecordsPerBatch
            )
            let databaseScope: CloudKitDatabaseScope = isParticipant && zoneScope == .familyLibrary
                ? .sharedDB
                : .privateDB
            guard let engine = engine(for: databaseScope) else { continue }
            let zoneID = zoneID(for: zoneScope, databaseScope: databaseScope)
            for entry in entries {
                let recordID = CKRecord.ID(
                    recordName: entry.recordID,
                    zoneID: zoneID
                )
                let change: CKSyncEngine.PendingRecordZoneChange = entry.operation == .upsert
                    ? .saveRecord(recordID)
                    : .deleteRecord(recordID)
                engine.state.add(pendingRecordZoneChanges: [change])
                outboxEntries[databaseScope, default: [:]][entry.id] = entry
            }
        }
        try await syncNow()
    }

    // MARK: - Engine configuration

    private func configureEngines() async throws {
        guard !configured else { return }
        let privateData = try await stateStore.loadEngineState(for: CloudKitDatabaseScope.privateDB.rawValue)
        let sharedData = try await stateStore.loadEngineState(for: CloudKitDatabaseScope.sharedDB.rawValue)
        let privateState = try Self.decodeState(privateData)
        let sharedState = try Self.decodeState(sharedData)

        var privateConfiguration = CKSyncEngine.Configuration(
            database: container.privateCloudDatabase,
            stateSerialization: privateState,
            delegate: self
        )
        privateConfiguration.automaticallySync = automaticallySync
        let privateEngine = CKSyncEngine(privateConfiguration)

        var sharedConfiguration = CKSyncEngine.Configuration(
            database: container.sharedCloudDatabase,
            stateSerialization: sharedState,
            delegate: self
        )
        sharedConfiguration.automaticallySync = automaticallySync
        let sharedEngine = CKSyncEngine(sharedConfiguration)

        self.privateEngine = privateEngine
        self.sharedEngine = sharedEngine
        configured = true
    }

    private static func decodeState(_ data: Data?) throws -> CKSyncEngine.State.Serialization? {
        guard let data else { return nil }
        return try JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
    }

    private func engine(for scope: CloudKitDatabaseScope) -> CKSyncEngine? {
        scope == .privateDB ? privateEngine : sharedEngine
    }

    private func scope(for engine: CKSyncEngine) -> CloudKitDatabaseScope {
        engine === sharedEngine ? .sharedDB : .privateDB
    }

    private func zoneID(for scope: SyncZoneScope, databaseScope: CloudKitDatabaseScope) -> CKRecordZone.ID {
        if databaseScope == .sharedDB, let sharedZoneID = sharedZoneIDs.first {
            return sharedZoneID
        }
        return CKRecordZone.ID(zoneName: CloudKitSchema.zoneName(for: scope))
    }

    // MARK: - CKSyncEngineDelegate

    public func nextFetchChangesOptions(
        _ context: CKSyncEngine.FetchChangesContext,
        syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.FetchChangesOptions {
        var options = context.options
        if syncEngine === sharedEngine {
            options.scope = .zoneIDs(Array(sharedZoneIDs))
        } else {
            options.scope = .zoneIDs([
                CKRecordZone.ID(zoneName: CloudKitSchema.familyLibraryZoneName),
                CKRecordZone.ID(zoneName: CloudKitSchema.privateChatsZoneName)
            ])
        }
        return options
    }

    public func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext,
        syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let allowedZoneIDs = syncEngine === sharedEngine
            ? sharedZoneIDs
            : [
                CKRecordZone.ID(zoneName: CloudKitSchema.familyLibraryZoneName),
                CKRecordZone.ID(zoneName: CloudKitSchema.privateChatsZoneName)
            ]
        let changes = syncEngine.state.pendingRecordZoneChanges.filter { change in
            guard context.options.scope.contains(change), let zoneID = recordZoneID(for: change) else {
                return false
            }
            return allowedZoneIDs.contains(zoneID)
        }
        guard !changes.isEmpty else { return nil }
        let batch = Array(changes.prefix(CloudKitSchema.maxRecordsPerBatch))
        let provider = recordProvider
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: batch) { recordID in
            await provider(recordID)
        }
    }

    public func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        let scope = scope(for: syncEngine)
        switch event {
        case .stateUpdate(let event):
            pendingState[scope] = event.stateSerialization
            if !fetchInProgress.contains(scope) {
                await persistState(scope)
            }
        case .willFetchChanges, .willFetchRecordZoneChanges:
            fetchInProgress.insert(scope)
        case .didFetchChanges, .didFetchRecordZoneChanges:
            fetchInProgress.remove(scope)
            await persistState(scope)
        case .fetchedRecordZoneChanges(let event):
            do {
                let records = event.modifications.map(\.record)
                let deletions = event.deletions.map(\.recordID)
                try await fetchedChangesHandler(scope, records, deletions)
            } catch {
                currentStatus = .error(String(describing: error))
            }
        case .sentRecordZoneChanges(let event):
            await handleSentChanges(event, scope: scope, syncEngine: syncEngine)
        case .accountChange:
            sharedZoneIDs.removeAll()
            privateEngine = nil
            sharedEngine = nil
            configured = false
            pendingState.removeAll()
            fetchInProgress.removeAll()
            currentStatus = .offline
        case .fetchedDatabaseChanges(let event):
            for deletion in event.deletions where scope == .sharedDB {
                sharedZoneIDs.remove(deletion.zoneID)
            }
        default:
            break
        }
    }

    // MARK: - Event handling

    private func handleSentChanges(
        _ event: CKSyncEngine.Event.SentRecordZoneChanges,
        scope: CloudKitDatabaseScope,
        syncEngine: CKSyncEngine
    ) async {
        if let sentChangesHandler, !event.savedRecords.isEmpty {
            await sentChangesHandler(scope, event.savedRecords)
        }
        let savedNames = Set(event.savedRecords.map { $0.recordID.recordName })
        await acknowledgeOutbox(recordNames: savedNames, scope: scope)

        for failure in event.failedRecordSaves {
            let record = failure.record
            let error = failure.error
            switch error.code {
            case .serverRecordChanged:
                guard let serverRecord = error.serverRecord else { continue }
                await resolveConflict(
                    localRecord: record,
                    serverRecord: serverRecord,
                    scope: scope,
                    syncEngine: syncEngine
                )
            case .zoneNotFound:
                // Only the owner's private zones are ours to recreate. A
                // participant's shared zone must be rebound after acceptance.
                if scope == .privateDB {
                    let zone = CKRecordZone(zoneID: record.recordID.zoneID)
                    syncEngine.state.add(pendingDatabaseChanges: [.saveZone(zone)])
                    syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(record.recordID)])
                }
            case .unknownItem:
                syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(record.recordID)])
            case .requestRateLimited, .networkFailure, .networkUnavailable, .zoneBusy,
                 .serviceUnavailable, .notAuthenticated, .operationCancelled:
                // CKSyncEngine owns transient retry throttling. Leaving the
                // pending change in place preserves the local outbox row.
                break
            case .permissionFailure, .participantMayNeedVerification:
                currentStatus = .error("Family share permission needs attention")
            default:
                break
            }
        }
    }

    private func resolveConflict(
        localRecord: CKRecord,
        serverRecord: CKRecord,
        scope: CloudKitDatabaseScope,
        syncEngine: CKSyncEngine
    ) async {
        let useServer: Bool
        switch conflictPolicy {
        case .serverWins:
            useServer = true
        case .lastWriterWins:
            useServer = modificationDate(of: serverRecord) >= modificationDate(of: localRecord)
        }
        if useServer {
            do {
                try await fetchedChangesHandler(scope, [serverRecord], [])
                syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(localRecord.recordID)])
                await acknowledgeOutbox(recordNames: [localRecord.recordID.recordName], scope: scope)
            } catch {
                // Keep the pending local change if the server merge could not
                // be committed; a later fetch can retry the merge safely.
                currentStatus = .error(String(describing: error))
                syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(localRecord.recordID)])
            }
        } else {
            syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(localRecord.recordID)])
        }
    }

    private func modificationDate(of record: CKRecord) -> Date {
        record["updatedAt"] as? Date ?? record.modificationDate ?? .distantPast
    }

    private func recordZoneID(for change: CKSyncEngine.PendingRecordZoneChange) -> CKRecordZone.ID? {
        switch change {
        case .saveRecord(let recordID), .deleteRecord(let recordID):
            return recordID.zoneID
        default:
            return nil
        }
    }

    private func acknowledgeOutbox(recordNames: Set<String>, scope: CloudKitDatabaseScope) async {
        guard !recordNames.isEmpty, let entries = outboxEntries[scope] else { return }
        let ids = entries.compactMap { id, entry in
            recordNames.contains(entry.recordID) ? id : nil
        }
        guard !ids.isEmpty else { return }
        do {
            try await stateStore.markDispatched(entryIDs: ids)
            for id in ids { outboxEntries[scope]?[id] = nil }
        } catch {
            currentStatus = .error(String(describing: error))
        }
    }

    private func persistState(_ scope: CloudKitDatabaseScope) async {
        guard let serialization = pendingState[scope] else { return }
        do {
            let data = try JSONEncoder().encode(serialization)
            try await stateStore.saveEngineState(data, for: scope.rawValue)
            pendingState.removeValue(forKey: scope)
        } catch {
            currentStatus = .error(String(describing: error))
        }
    }
}
#endif
