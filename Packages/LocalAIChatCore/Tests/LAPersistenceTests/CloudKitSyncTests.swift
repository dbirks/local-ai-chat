import Foundation
import Testing
import LACModels
import LAPersistence

private actor TestOutbox: SyncOutboxStoring {
    private var entries: [SyncZoneScope: [SyncOutboxEntry]] = [:]
    private var states: [String: Data] = [:]
    private var dispatched: [Int64] = []

    func seed(_ newEntries: [SyncOutboxEntry]) {
        for entry in newEntries {
            entries[entry.zoneScope, default: []].append(entry)
        }
    }

    func pendingEntries(for zoneScope: SyncZoneScope, limit: Int) async -> [SyncOutboxEntry] {
        Array((entries[zoneScope] ?? []).prefix(limit))
    }

    func markDispatched(entryIDs: [Int64]) async {
        dispatched.append(contentsOf: entryIDs)
        for scope in SyncZoneScope.allCases {
            entries[scope]?.removeAll { entryIDs.contains($0.id) }
        }
    }

    func loadEngineState(for scope: String) async -> Data? {
        states[scope]
    }

    func saveEngineState(_ data: Data, for scope: String) async {
        states[scope] = data
    }

    func pendingCount(for scope: SyncZoneScope) -> Int {
        entries[scope]?.count ?? 0
    }

    func dispatchedIDs() -> [Int64] {
        dispatched
    }

    func state(for scope: String) -> Data? {
        states[scope]
    }
}

private actor RemoteCollector {
    private var batches: [[SyncRecordEnvelope]] = []

    func append(_ batch: [SyncRecordEnvelope]) {
        batches.append(batch)
    }

    func flattened() -> [SyncRecordEnvelope] {
        batches.flatMap { $0 }
    }

    func batchSizes() -> [Int] {
        batches.map(\.count)
    }
}

private func makeEnvelope(
    _ id: String,
    kind: SyncRecordKind = .conversation,
    scope: SyncZoneScope = .familyLibrary,
    operation: SyncOutboxOperation = .upsert,
    modifiedAt: Date = Date(timeIntervalSince1970: 1_700_000_000),
    payload: String = "{}"
) -> SyncRecordEnvelope {
    SyncRecordEnvelope(
        zoneScope: scope,
        recordKind: kind,
        recordID: id,
        operation: operation,
        payloadJSON: Data(payload.utf8),
        modifiedAt: modifiedAt
    )
}

private func makePair(
    permission: FamilyPermission = .chat
) async -> (
    store: CloudSyncMockStore,
    owner: InMemoryCloudSyncTransport,
    participant: InMemoryCloudSyncTransport
) {
    let store = CloudSyncMockStore()
    let owner = InMemoryCloudSyncTransport(store: store)
    let participant = InMemoryCloudSyncTransport(
        deviceID: "participant",
        role: .participant,
        store: store
    )
    await store.inviteParticipant("participant", permission: permission)
    await store.acceptParticipant("participant")
    return (store, owner, participant)
}

private func expectSchemaError(
    _ expected: CloudKitSchemaError,
    _ body: () throws -> Void,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    do {
        try body()
        Issue.record("Expected \(expected)", sourceLocation: sourceLocation)
    } catch {
        #expect(error as? CloudKitSchemaError == expected, sourceLocation: sourceLocation)
    }
}

private func expectSyncError(
    _ expected: CloudSyncError,
    _ body: () async throws -> Void,
    sourceLocation: SourceLocation = #_sourceLocation
) async {
    do {
        try await body()
        Issue.record("Expected \(expected)", sourceLocation: sourceLocation)
    } catch {
        #expect(error as? CloudSyncError == expected, sourceLocation: sourceLocation)
    }
}

@Test func schemaUsesDeterministicRecordNamesAndSHA256() {
    let model = ModelCustomization(
        rawModelID: "org.example/model/1",
        displayName: "Example",
        updatedAt: Date(timeIntervalSince1970: 1)
    )
    let firstName = CloudKitSchema.recordName(for: model)
    let secondName = CloudKitSchema.modelRecordName(for: model.rawModelID)
    #expect(firstName == secondName)
    #expect(firstName.hasPrefix("model-"))
    #expect(firstName.count == 22) // "model-" + 16 hexadecimal characters
    #expect(CloudKitSchema.sha256Hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")

    let id = UUID(uuidString: "123E4567-E89B-12D3-A456-426614174000")!
    #expect(CloudKitSchema.recordName(for: .conversation, recordID: id.uuidString) == id.uuidString)
    #expect(CloudKitSchema.recordName(for: .message, recordID: id.uuidString) == id.uuidString)
    #expect(CloudKitSchema.memberRecordName(for: "participant-1") == "member-participant-1")
    #expect(CloudKitSchema.statusRecordName(for: "participant-1") == "member-participant-1")
    #expect(CloudKitSchema.maxRecordsPerBatch == 250)
}

@Test func serverProfilePayloadRoundTripsWithoutSecrets() throws {
    let profile = ServerProfile(
        id: UUID(uuidString: "123E4567-E89B-12D3-A456-426614174000")!,
        name: "homelab",
        baseURLString: "https://example.com/v1",
        allowPrivateChats: false,
        updatedAt: Date(timeIntervalSince1970: 1)
    )
    let data = try CloudKitSchema.serverProfilePayload(for: profile)
    #expect(try CloudKitSchema.decodeServerProfilePayload(data) == profile)
    #expect(CloudKitSchema.isServerProfilePayloadSafe(data))
    #expect(!String(data: data, encoding: .utf8)!.contains("apiKey"))
}

@Test func serverProfileRejectsEverySecretFieldAndUnsafeURL() throws {
    let base: [String: Any] = [
        "id": "123E4567-E89B-12D3-A456-426614174000",
        "name": "homelab",
        "baseURLString": "https://example.com/v1",
        "allowPrivateChats": true,
        "updatedAt": 1
    ]
    for key in ["apiKey", "customHeaders", "tlsPins", "api_key", "custom-headers"] {
        var object = base
        object[key] = "must-not-sync"
        let data = try JSONSerialization.data(withJSONObject: object)
        expectSchemaError(.forbiddenSecretKey(key)) {
            try CloudKitSchema.validateServerProfilePayload(data)
        }
    }

    var nested = base
    nested["metadata"] = ["tlsPins": ["pin": "secret"]]
    let nestedData = try JSONSerialization.data(withJSONObject: nested)
    expectSchemaError(.forbiddenSecretKey("tlsPins")) {
        try CloudKitSchema.assertNoSecretFields(in: nestedData)
    }

    var unknown = base
    unknown["apiKey"] = nil
    unknown["unexpected"] = true
    let unknownData = try JSONSerialization.data(withJSONObject: unknown)
    expectSchemaError(.invalidServerProfile("unexpected field unexpected")) {
        try CloudKitSchema.validateServerProfilePayload(unknownData)
    }

    var unsafeURL = base
    unsafeURL["baseURLString"] = "https://user:password@example.com/v1?apiKey=secret"
    let unsafeData = try JSONSerialization.data(withJSONObject: unsafeURL)
    expectSchemaError(.invalidServerProfile("baseURLString must be an HTTP(S) URL without userinfo, query, or fragment")) {
        try CloudKitSchema.validateServerProfilePayload(unsafeData)
    }
}

@Test func ownerAndParticipantSynchronizeFamilyRecords() async throws {
    let (store, owner, participant) = await makePair()
    let conversation = makeEnvelope(
        "shared-conversation",
        payload: "{\"id\":\"shared-conversation\",\"isPrivate\":false}"
    )
    try await owner.push([conversation], zoneScope: .familyLibrary)

    let received = try await participant.pull(zoneScope: .familyLibrary)
    #expect(received.map(\.recordID) == ["shared-conversation"])

    let message = makeEnvelope(
        "shared-message",
        kind: .message,
        modifiedAt: Date(timeIntervalSince1970: 1_700_000_001),
        payload: "{\"conversationID\":\"shared-conversation\"}"
    )
    try await participant.push([message], zoneScope: .familyLibrary)
    let ownerReceived = try await owner.pull(zoneScope: .familyLibrary)
    #expect(ownerReceived.map(\.recordID).contains("shared-message"))
    #expect(await store.recordCount(deviceID: "participant", zoneScope: .familyLibrary) == 2)
}

@Test func privateChatsAndPreferencesNeverReachParticipantFamilyZone() async throws {
    let (_, owner, participant) = await makePair()
    let privateConversation = makeEnvelope(
        "private-conversation",
        scope: .privateChats,
        payload: "{\"id\":\"private-conversation\",\"isPrivate\":true}"
    )
    try await owner.push([privateConversation], zoneScope: .privateChats)
    let preferences = makeEnvelope(
        "preferences",
        kind: .userPreferences,
        scope: .privateChats
    )
    try await owner.push([preferences], zoneScope: .privateChats)

    let participantPrivate = try await participant.pull(zoneScope: .privateChats)
    #expect(participantPrivate.isEmpty)
    let participantFamily = try await participant.pull(zoneScope: .familyLibrary)
    #expect(participantFamily.isEmpty)
    #expect(await participant.snapshot(zoneScope: .privateChats).isEmpty)

    await expectSyncError(.privateRecordInSharedZone) {
        try await owner.push([preferences.withZone(.familyLibrary)], zoneScope: .familyLibrary)
    }
}

@Test func readOnlyParticipantCanReadButCannotWriteFamilyZone() async throws {
    let (_, owner, participant) = await makePair(permission: .readOnly)
    let shared = makeEnvelope("shared", payload: "{\"isPrivate\":false}")
    try await owner.push([shared], zoneScope: .familyLibrary)
    let received = try await participant.pull(zoneScope: .familyLibrary)
    #expect(received.count == 1)

    await expectSyncError(.readOnlyParticipant) {
        try await participant.push([makeEnvelope("blocked")], zoneScope: .familyLibrary)
    }
    #expect(await participant.snapshot(zoneScope: .familyLibrary).count == 1)
}

@Test func plannerSplitsOutboxInto250RecordBatches() async throws {
    let store = CloudSyncMockStore()
    let owner = InMemoryCloudSyncTransport(store: store)
    let outbox = TestOutbox()
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    let entries = (0..<501).map { index in
        SyncOutboxEntry(
            id: Int64(index + 1),
            zoneScope: .familyLibrary,
            recordKind: .conversation,
            recordID: "conversation-\(index)",
            operation: .upsert,
            payloadJSON: Data("{}".utf8),
            createdAt: date
        )
    }
    await outbox.seed(entries)
    let planner = SyncBatchPlanner(outbox: outbox, transport: owner)

    let pushed = try await planner.drainOutbox(zoneScope: .familyLibrary)
    #expect(pushed == 501)
    #expect(await store.pushBatchSizes(zoneScope: .familyLibrary) == [250, 250, 1])
    #expect(await outbox.pendingCount(for: .familyLibrary) == 0)
    #expect(await outbox.dispatchedIDs().count == 501)
}

@Test func plannerCommitsStateOnlyAfterRemoteChangesAreApplied() async throws {
    let (_, owner, participant) = await makePair()
    let outbox = TestOutbox()
    let collector = RemoteCollector()
    let planner = SyncBatchPlanner(
        outbox: outbox,
        transport: participant,
        role: .participant,
        onRemoteChanges: { _, batch in await collector.append(batch) }
    )
    try await owner.push([makeEnvelope("remote-1")], zoneScope: .familyLibrary)

    let pulled = try await planner.fetchRemote(zoneScope: .familyLibrary)
    #expect(pulled == 1)
    #expect(await collector.flattened().map(\.recordID) == ["remote-1"])
    #expect(await outbox.state(for: "familyLibrary") != nil)

    try await owner.push([
        makeEnvelope("remote-2", modifiedAt: Date(timeIntervalSince1970: 1_700_000_002))
    ], zoneScope: .familyLibrary)
    _ = try await planner.fetchRemote(zoneScope: .familyLibrary)
    #expect(await collector.flattened().map(\.recordID) == ["remote-1", "remote-2"])
}

@Test func plannerDoesNotAdvanceStateWhenRemoteApplyFails() async throws {
    let (_, owner, participant) = await makePair()
    let outbox = TestOutbox()
    let planner = SyncBatchPlanner(
        outbox: outbox,
        transport: participant,
        role: .participant,
        onRemoteChanges: { _, _ in throw CloudSyncError.invalidEnvelope("apply failed") }
    )
    try await owner.push([makeEnvelope("remote")], zoneScope: .familyLibrary)

    await expectSyncError(.invalidEnvelope("apply failed")) {
        _ = try await planner.fetchRemote(zoneScope: .familyLibrary)
    }
    #expect(await outbox.state(for: "familyLibrary") == nil)
}

private extension SyncRecordEnvelope {
    func withZone(_ scope: SyncZoneScope) -> SyncRecordEnvelope {
        var copy = self
        copy.zoneScope = scope
        return copy
    }
}
