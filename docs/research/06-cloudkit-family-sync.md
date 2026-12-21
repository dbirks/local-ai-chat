# CloudKit zone-wide Family Library sync architecture

Research date: 2026-12-21. Owner: worker `research-cloudkit-family-sync`.
Inputs: `design/handoff/README.md`, especially **Family library**, **Models**, **Things to watch**, and **Open questions**; Apple CloudKit/Core Data/SwiftData documentation and WWDC25–26 material listed at the end.

## 0. Decision in one paragraph

**Use `CKSyncEngine` with an explicit local SQLite store (GRDB is a good fit), not `NSPersistentCloudKitContainer` and not SwiftData's automatic CloudKit sync.** Create one stable custom `FamilyLibraryZone` in the owner's private database and share that whole zone with `CKShare(recordZoneID:)`; create a separate, never-shared `PrivateChatsZone` in each user's private database. Use one sync engine for the private database and another for the shared database, with zone-scoped fetch/send options and a transactional local outbox. This gives us explicit control over the two zones, share lifecycle, streaming write boundaries, migrations, assets, and offline tests. It does **not** make CloudKit real-time, and it does not make zone-wide permissions field-specific.

The most important design constraints are:

1. A zone-wide `.readWrite` share lets a participant write **every record in that zone**, including `ServerProfile` and `ModelCustomization`. App-level owner-only checks are useful policy, but are not a security boundary. If those settings must be technically owner-only, split them into another zone/share before implementation.
2. A `.readOnly` participant cannot write a `MemberStatus` record into the family zone. Do not promise owner-visible reachability for read-only users without a separate status channel.
3. API keys, custom header values, certificate pins, and other connection secrets stay in each device's Keychain/local secure storage. Only the server name and normalized base URL are shared.
4. Never save an SSE token or streaming delta to CloudKit. Save the assistant message once at a terminal state (`sent`, `failed`, or cancellation mapped to a terminal failure), with a local recovery path for a killed stream.

## 1. Architecture decision

### 1.1 Comparison for this product

| Concern | `NSPersistentCloudKitContainer` | `CKSyncEngine` + SQLite/GRDB | SwiftData automatic sync |
|---|---|---|---|
| Zone-wide `CKShare` | Supported through Core Data sharing APIs, but the managed-object/share APIs are designed around moving object graphs into share zones. Apple's sample creates a zone per shared object and warns about zone limits. | Directly supports `CKShare(recordZoneID:)`; we own the stable zone and share record. | Not the chosen path. `ModelConfiguration.CloudKitDatabase` exposes automatic/private/none, not a shared-database sharing API. |
| Family + personal zones | Possible with private and shared persistent-store descriptions, but record assignment, store routing, and object-graph movement add complexity. | Natural: explicit zone IDs and database scopes in one local repository. | Automatic sync is centered on a person's own devices, not this multi-user topology. |
| Permissions and participants | Core Data exposes `canUpdateRecord`, `canDeleteRecord`, share fetch/persist/purge APIs; UI still needs substantial sharing logic. | We can inspect `CKShare.Participant.permission`, `acceptanceStatus`, `role`, and `participantID` directly and enforce a clear policy layer. | No equivalent multi-user sharing control. |
| Sync state and offline behavior | Persistent history is useful, but we must consume Core Data history/events and handle share-specific behavior ourselves. Streaming dirty tracking is easy to get wrong. | `CKSyncEngine.State.Serialization`, pending changes, fetched/sent events, and explicit outbox make the state machine visible and testable. | Automatic timing and history are less suitable for a custom terminal-only streaming protocol. |
| Swift 6 / CI | Core Data is Apple-only and its context/concurrency model adds another layer. | CloudKit adapter is isolated behind `#if canImport(CloudKit)`; pure models, repository contract, and sync state machine run in Swift 6 Linux tests; GRDB/SQLite tests run on macOS and wherever the chosen GRDB version supports Linux. | Apple-only persistence and automatic sync make Linux testing of the actual sync layer impossible. |
| Assets and schema | Core Data handles some mapping, but share movement and cross-share relationships are restricted. | `CKAsset`, `CKReference`, deterministic record IDs, and additive CloudKit schema are explicit. | SwiftData has CloudKit compatibility limitations and does not solve sharing. |
| Verdict | Viable for a simpler object-graph sharing app, but too much hidden routing/share complexity here. | **Recommended.** | Reject for this requirement. |

Apple's Core Data sharing documentation explicitly says that `NSPersistentCloudKitContainer` does not support **cross-share relationships**; sharing moves the entire object graph into the share's zone. That is a poor fit for a library containing chats, messages, assets, settings, and a separate personal zone. This is not a claim that Core Data cannot share a zone; it is a reason to avoid its object-graph/share abstraction for this design. [Core Data sharing sample](https://developer.apple.com/documentation/coredata/sharing-core-data-objects-between-icloud-users).

### 1.2 Resulting topology

```text
Owner's private CloudKit database
  FamilyLibraryZone  ---- zone-wide CKShare (private invite, per-participant permission)
  PrivateChatsZone   ---- unshared; owner's personal chats only

Participant's shared CloudKit database
  discovered family shared zone ---- read or read/write according to CKShare

Each participant's private CloudKit database
  PrivateChatsZone   ---- unshared; never included in FamilyLibraryZone

Local SQLite (per device)
  records keyed by databaseScope + zoneID + recordID
  recordMetadata (encoded CKRecord system fields), cloudDirty/outbox
  syncState per database engine, serialized CKSyncEngine state
  deviceState (active chat, drafts, streaming, local reachability)
  asset files in the app container; CKAsset references in records
```

The participant's shared-zone ID must be discovered after acceptance rather than assumed to equal the owner's private-zone ID. Keep a local `ShareBinding` containing container identifier, database scope, owner zone ID, shared zone ID, share record ID, role, and permission. The zone-wide share record can be reconstructed in the owner's private database with:

```swift
let shareID = CKRecord.ID(
    recordName: CKRecordNameZoneWideShare,
    zoneID: familyZoneID
)
let record = try await container.privateCloudDatabase.record(for: shareID)
guard let share = record as? CKShare else {
    throw CloudKitError.unexpectedRecordType // define a typed adapter error
}
```

`CKRecordNameZoneWideShare` is the required record name for a zone-wide share. After invitation acceptance, enumerate the shared database's zones/database changes and bind the zone that contains the accepted share; do not hard-code an owner `ownerName` into the participant's zone ID. [Apple: `CKRecordNameZoneWideShare`](https://developer.apple.com/documentation/cloudkit/ckrecordnamezonewideshare), [Apple: shared records](https://developer.apple.com/documentation/cloudkit/shared-records).

### 1.3 Why two engines, not one engine per zone

Current Swift `CKSyncEngine.Configuration` takes a **database**, not a `zoneID`:

```swift
let privateConfiguration = CKSyncEngine.Configuration(
    database: container.privateCloudDatabase,
    stateSerialization: privateSerializedState,
    delegate: privateDelegate
)
privateConfiguration.automaticallySync = true
let privateEngine = CKSyncEngine(privateConfiguration)

let sharedConfiguration = CKSyncEngine.Configuration(
    database: container.sharedCloudDatabase,
    stateSerialization: sharedSerializedState,
    delegate: sharedDelegate
)
sharedConfiguration.automaticallySync = true
let sharedEngine = CKSyncEngine(sharedConfiguration)
```

Apple explicitly permits multiple engines in one process, for example private and shared databases. Zone selection is done with `CKSyncEngine.FetchChangesOptions.Scope` and `CKSyncEngine.SendChangesOptions.Scope` (`.all`, `.allExcluding`, `.zoneIDs`, and for sending also `.recordIDs`). Use `.zoneIDs` in `nextFetchChangesOptions` and filter every outgoing batch with `context.options.scope.contains(_:)`. Do not use older per-zone `Setup(zoneID:)` examples as the iOS 26 architecture. [Apple: `CKSyncEngine`](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5), [configuration](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/configuration), [fetch scope](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/fetchchangesoptions/scope-swift.enum), [send scope](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/sendchangesoptions/scope-swift.enum).

### 1.4 Sync engine contract and state persistence

The private engine covers `FamilyLibraryZone` and `PrivateChatsZone`; the shared engine covers only the discovered family shared zone. A delegate implementation should follow this shape (the record provider is supplied by the local repository):

```swift
func nextFetchChangesOptions(
    _ context: CKSyncEngine.FetchChangesContext,
    syncEngine: CKSyncEngine
) async -> CKSyncEngine.FetchChangesOptions {
    var options = context.options
    options.scope = .zoneIDs(allowedZoneIDs(for: syncEngine))
    return options
}

func nextRecordZoneChangeBatch(
    _ context: CKSyncEngine.SendChangesContext,
    syncEngine: CKSyncEngine
) async -> CKSyncEngine.RecordZoneChangeBatch? {
    let pending = syncEngine.state.pendingRecordZoneChanges.filter {
        context.options.scope.contains($0)
    }
    return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { id in
        await repository.materializeRecord(id: id)
    }
}
```

Use `CKSyncEngine.RecordZoneChangeBatch(pendingChanges:recordProvider:)` so batches stay within Apple's **250 records per request** limit. Return only changes in the callback's scope or CloudKit can return `invalidArguments`. The engine automatically retries transient errors including `requestRateLimited`, `networkFailure`, `networkUnavailable`, `zoneBusy`, `serviceUnavailable`, and account-related errors, respecting its throttle. Application-specific errors such as `serverRecordChanged` still require our merge logic. [Apple: sync engine batches/errors](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5).

Persist **two** `CKSyncEngine.State.Serialization` values, keyed by database scope. On `.stateUpdate`, save `event.stateSerialization`; on the next launch pass it to `Configuration`. Apple requires this state to remain available across launches. Persist it atomically with the corresponding fetched local changes: if necessary keep a pending serialization and commit it in the same local transaction as the preceding fetched records, rather than advancing the token without its data. On `.sentRecordZoneChanges`, encode successful records' system fields with `record.encodeSystemFields(with:)` and update the local metadata; clear metadata after successful deletion. [Apple: state serialization](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/state-swift.class), [state update](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/event/stateupdate), [sent changes](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/event/sentrecordzonechanges).

Handle these cases explicitly:

- `.serverRecordChanged`: fetch/merge the server record, apply the deterministic conflict policy, and retry only when appropriate.
- `.zoneNotFound`: recreate only zones we own (the personal zone or a new owner family zone); never blindly recreate a participant's shared zone.
- `.unknownItem`: reconcile local deletion versus server deletion before re-uploading.
- `.permissionFailure` / `.participantMayNeedVerification`: stop outgoing writes, refresh share metadata, and put the UI in read-only or rejoin state.
- `.changeTokenExpired` / `.userDeletedZone`: perform a controlled full resync; never discard unsent outbox changes.
- `.requestRateLimited`: let `CKSyncEngine` honor its retry behavior; do not add a second aggressive retry loop.

Delegate events are delivered serially. Do not call `fetchChanges` or `sendChanges` from inside `handleEvent`, because that can re-enter event production; schedule the requested work after the delegate returns. Keep CloudKit objects inside the Apple adapter/actor and pass pure `Sendable` DTOs to the rest of the app. [Apple: delegate ordering](https://developer.apple.com/documentation/cloudkit/cksyncenginedelegate-1q7g8).

## 2. Permissions, privacy, and product policy

### 2.1 Permission matrix

| Principal / zone | CloudKit capability | Application policy |
|---|---|---|
| Owner, `FamilyLibraryZone` | Full private-database ownership and share management | Full library and participant management; owner-only server profile by default. |
| Participant, `.readWrite` | Read/write **all records in the shared family zone** | Chat/message/asset writes allowed. Model edits are owner-only by default, but this is only app policy unless settings are split into another zone. |
| Participant, `.readOnly` | Read all records in the shared family zone; no writes | Read library and run local Reach tests; sending/editing/status writes disabled. |
| Any user, `PrivateChatsZone` | Only that user's private database | Never include these records in the family share or expose them through family queries. |
| Participant, shared database | Only zones shared with that Apple ID | Bind only the accepted family zone; do not query or mirror unrelated shared zones. |

A zone-wide share and hierarchical shares cannot be mixed in the same zone: use either one zone-wide share or hierarchical shares. Keep any future presence/status zone separate rather than trying to add a second share to `FamilyLibraryZone`. [Apple: zone sharing tech talk](https://developer.apple.com/videos/play/tech-talks/10874).

**Recommended defaults for the handoff's open questions:**

- **Allow private chats:** the canvas shows ON, but the handoff leaves it open. Use OFF as the conservative security default until David explicitly chooses the canvas behavior. The setting is a family policy flag only; it never moves a private record into the shared zone.
- **Model names/icons:** owner-only editing is the conservative default. If non-owners must edit them, say so explicitly and accept that a read-write family share grants write access to those records too. If owner-only enforcement is a hard requirement, use a separate owner-controlled settings zone/share instead.
- **Voices:** keep STT/TTS/realtime voice IDs per person in that person's private `UserPreferences`; do not make them library-wide by default.

### 2.2 Secret and privacy boundary

The shared `ServerProfile` contains only `name`, normalized `baseURL`, `allowPrivateChats`, and `updatedAt` (plus schema metadata if needed). Reject URL userinfo, query, and fragment values; never serialize an API key, custom header value, certificate pin, or connection password into a `CKRecord`, share title, attachment metadata, log, or status record. Each participant enters their own key locally. The handoff's canvas footer saying “server settings never leave your devices” conflicts with the explicit requirement to share server address/name; follow the stricter rule that keys and header values never leave devices and reconcile that copy before release.

## 3. Complete data model and CloudKit schema

### 3.1 Identity and zone rules

Use deterministic, stable record IDs so retries do not create duplicates:

- `ServerProfile`: `server-profile` in `FamilyLibraryZone` (singleton).
- `ModelCustomization`: `model-` + SHA-256 of `rawModelID` (or another stable hash; do not put raw IDs with `/` directly in a record name).
- `Conversation` and `Message`: `conversation-<UUID>` and `message-<UUID>`; the `id` field is the same UUID string for local joins.
- `Member`: `member-` + SHA-256 of `CKShare.Participant.participantID`; store the original participant ID in a field for share reconciliation.
- `UserPreferences`: `preferences` in each user's own `PrivateChatsZone`.
- `MemberStatus`: `status-` + member hash, only where the writer has permission.

Every row also has local `databaseScope`, `zoneID`, `recordType`, `recordName`, `recordMetadata`, `cloudDirty`, `localRevision`, and `updatedAt` metadata. CloudKit system fields are not user fields; preserve them with `encodeSystemFields`/`CKRecord(coder:)` rather than treating them as schema fields.

`CKReference` can only reference a record in the **same zone of the same database**. Use it for `Message.conversationID` within one zone with `.none` (no cascade delete). Never use a `CKReference` across `FamilyLibraryZone` and `PrivateChatsZone`; use local IDs and enforce the zone boundary in the repository. When reading a participant's shared zone, construct references from the fetched record's actual `recordID`, not from an assumed owner zone ID.

### 3.2 Shared record types

Fields below are CloudKit field names and value types. Optional fields are omitted rather than stored as `NSNull`. `Int64` is used for integer fields and `Double` for durations/latency.

| Record type / zone | Fields and types | Notes |
|---|---|---|
| `ServerProfile` / family | `name: String`, `baseURL: String`, `allowPrivateChats: Bool`, `updatedAt: Date` | Singleton, owner-editable by policy. No API key, header value, userinfo, query, or fragment. |
| `ModelCustomization` / family | `rawModelID: String`, `displayName: String`, `iconKind: String`, `iconName: String?`, `iconPhotoAsset: CKAsset?`, `colorName: String`, `overrideVision: Bool?`, `overrideTools: Bool?`, `overrideReasoning: Bool?`, `overrideReason: String?`, `hidden: Bool`, `updatedAt: Date` | `nil` override means “found on homelab”; explicit true/false means “set by you.” `iconKind` is `symbol` or `photo`; `iconName` is the SF Symbol name. `overrideReason` is an optional human-readable audit/note string, separate from the reasoning-capability Boolean. If the product instead defines it as an enum, store stable raw-string cases; never change its CloudKit type after production deployment. |
| `Conversation` / family or private | `id: String`, `title: String`, `isPrivate: Bool`, `createdByParticipantID: String`, `createdByName: String`, `createdByColorIndex: Int64`, `defaultModelID: String?`, `createdAt: Date`, `updatedAt: Date`, `archived: Bool`, `deleted: Bool`, `deletedAt: Date?` | Family rows have `isPrivate=false`; personal rows have `isPrivate=true` and use a locally generated participant ID when no family membership exists. Soft deletion is a tombstone for offline/conflict handling; hard deletion is a later retention operation. |
| `Message` / family or private | `id: String`, `conversationID: CKReference`, `role: String`, `content: String`, `reasoningContent: String?`, `reasoningDurationSeconds: Double?`, `modelID: String?`, `authorParticipantID: String`, `authorName: String`, `status: String`, `imageAsset: CKAsset?`, `attachmentMetaJSON: String?`, `createdAt: Date`, `updatedAt: Date`, `failureReason: String?` | `role`: `user`, `assistant`, `system`, or `tool`. `status`: `queued`, `streaming`, `sent`, or `failed`; cancellation maps to `failed` with `failureReason=cancelled` so the public status set stays small. `attachmentMetaJSON` is validated JSON containing MIME type, byte count, dimensions, and other non-secret metadata, not a local path or header. |
| `Member` / family | `participantID: String`, `displayName: String`, `colorIndex: Int64`, `permission: String`, `acceptanceStatus: String`, `updatedAt: Date`, `deleted: Bool` | App-owned display identity. `permission` is `readOnly`/`readWrite`; acceptance is `pending`/`accepted`/`removed`/`unknown`. Do not depend on iCloud `nameComponents`. |
| `MemberStatus` / family only when writable, or a separate status zone | `participantID: String`, `memberID: String`, `state: String`, `lastSuccessAt: Date?`, `lastFailureAt: Date?`, `latencyMilliseconds: Int64?`, `updatedAt: Date` | `state`: `unknown`, `testing`, `reachable`, `unreachable`, `notReported`. `memberID` is a local stable ID, not a cross-zone reference. No server response body, headers, API key, or custom header value. |
| `UserPreferences` / private only | `activeChatModelID: String?`, `activeSTTModelID: String?`, `activeTTSModelID: String?`, `activeImageModelID: String?`, `activeRealtimeModelID: String?`, `sttVoiceID: String?`, `ttsVoiceID: String?`, `realtimeVoiceID: String?`, `appearance: String`, `updatedAt: Date` | Synced only across that user's own devices through `PrivateChatsZone`; never shared with family. |

`Member.participantID` comes from `CKShare.Participant.participantID` (a stable string within the share), not from an email address or a possibly-empty `nameComponents`. The owner creates/reconciles `Member` rows from `CKShare.participants`; a participant can edit only their own display name when their share permission allows it. Empty names fall back to “Family member” plus initials/color, never a blank avatar or owner name.

### 3.3 Local-only state and preferences

Keep these in local SQLite/device state, not in the family share:

| State | Storage and sync rule |
|---|---|
| Active conversation, composer draft, current streaming message/deltas | Device-only tables/in-memory state. Never sync a draft or an in-progress assistant message. |
| Local reachability result and last manual test time | Device-only until a permitted status report is written; read-only users keep it local. |
| API key, custom header values, certificate pin/trust decision | Keychain/local secure storage only. Header **names** may be retained locally if needed, but values never leave the device. |
| `UserPreferences` durable model/voice/appearance choices | CloudKit `UserPreferences` in `PrivateChatsZone`, synced only to that user's other devices. |
| Family model display settings | `ModelCustomization` in `FamilyLibraryZone`; these are intentionally shared. |

A local SQLite schema should have transactional tables for `records`, `outbox`, `sync_state`, `share_bindings`, `device_state`, and `asset_files`, with foreign keys and indexes on `(databaseScope, zoneID, recordType)` and outbox `(zoneID, recordID)`. Use GRDB `DatabaseMigrator` for versioned local migrations and a single write transaction for a record update plus its outbox row. Do not store the whole `CKRecord` as an opaque blob when fields need querying; store the scalar fields and encoded system metadata separately.

### 3.4 Assets, tombstones, conflicts, and migrations

- Generated images and custom model photos are `CKAsset` fields. Write a bounded JPEG/PNG file into the app container and assign `CKAsset(fileURL:)`. On download, CloudKit stages the asset in a temporary location; **move/copy it into the app container immediately**, because the staging area is periodically cleaned. Store a local cache key and metadata, not a temporary URL.
- Use `desiredKeys` to omit asset fields from list/query fetches when possible. Only upload a new/changed asset; do not recreate it on every message update. To retire an asset, set the record field to `nil` and save; CloudKit periodically removes orphaned assets rather than requiring direct deletion.
- CloudKit change tokens deliver hard deletions, but soft `deleted`/`deletedAt` tombstones make offline conflict behavior explicit. Purge tombstones only after a documented retention period and a successful full resync; never purge an outbox entry merely because a tombstone exists.
- Messages are immutable after `sent`: edits/regeneration create a new message/version. For settings and conversation metadata, use `updatedAt` plus `authorParticipantID` as a deterministic tie-breaker, and preserve a local pending edit if it is newer than the fetched server record. Do not let a remote fetch overwrite an active local stream.
- Local SQLite migrations are versioned and transactional. CloudKit production schemas are **additive only**: after deployment, add new record types/fields rather than deleting or retyping existing ones. Deploy the development schema to production in CloudKit Console before TestFlight; TestFlight uses production, not development. [Apple: schema deployment](https://developer.apple.com/documentation/cloudkit/deploying-an-icloud-container-s-schema).

## 4. Streaming and the local sync state machine

### 4.1 Write boundaries

Use separate states for **homelab delivery** and **iCloud synchronization**. A message can be queued for the homelab while iCloud sync continues normally; one does not imply the other.

1. On Send, create the user message and conversation update locally. The user message may be marked dirty once for iCloud; create the assistant placeholder with `status=streaming` and `cloudDirty=false`.
2. Append SSE content/reasoning deltas to an in-memory stream and, at a throttled local checkpoint, to the local SQLite row. Do **not** add pending CloudKit changes for these deltas. Update SwiftUI from the local store/in-memory stream, not from CloudKit notifications.
3. On normal completion, in one transaction set final `content`, `reasoningContent`, `reasoningDurationSeconds`, `status=sent`, `updatedAt`, and `cloudDirty=true`; add exactly one pending save. On error or Stop, perform the same terminal transaction with `status=failed` and an appropriate `failureReason` (including `cancelled`). Never leave a streaming row dirty.
4. On launch or recovery, find any local `streaming` rows. Mark them failed/cancelled and finalize them once, or remove an unsent placeholder according to the offline policy. Do not resume by uploading partial text as though it were complete.
5. `CKSyncEngine` sends the terminal record in batches of at most 250 records/request. A slow or failed homelab request must not cause a CloudKit retry storm; the outbox remains until the terminal state is successfully sent or deliberately discarded.

A useful local outbox state is `.pending`, `.sending`, `.sent`, or `.failed`, separate from the CloudKit `Message.status`. The outbox row and the message's terminal fields must commit together. This makes the “one terminal write per assistant message” rule testable without iCloud.

### 4.2 Conflict and recovery rules

- A fetched remote message must not overwrite a local row with `cloudDirty=true` or an active stream. Merge by record ID, local revision, `updatedAt`, and author ID; keep the local pending version for a later send.
- A remote deletion tombstone must not delete a local unsent message. Reconcile it after the outbox is resolved.
- On `.sentRecordZoneChanges`, update `recordMetadata` from each saved record and clear `cloudDirty` only for the records in that batch. Failed saves remain pending with an error class; do not acknowledge the whole operation indiscriminately.
- On account sign-out, stop both engines and remove shared-family cached data according to the privacy policy. Personal private-zone data remains only if the same iCloud account is available; never continue presenting it as safely synced after sign-out. On account change, rebuild bindings and resync rather than reusing another account's change tokens.

## 5. Creating, inviting, managing, stopping, and leaving a share

### 5.1 Create the stable zone and zone-wide share

Ensure `FamilyLibraryZone` exists in the owner's private database and save the initial `ServerProfile`/other records before creating the share, so the share has content to protect. The zone must have `CKRecordZone.Capabilities.zoneWideSharing` (custom private zones have it by default). Set a private access policy and an app-controlled title; do not make the library public by default.

```swift
let zoneID = CKRecordZone.ID(zoneName: "FamilyLibraryZone")
let zone = CKRecordZone(zoneID: zoneID)
try await container.privateCloudDatabase.save(zone) // ensure zone; treat already-existing as success

let share = CKShare(recordZoneID: zoneID)
share.publicPermission = .none // invited participants only
share[CKShare.SystemFieldKey.title] = "Family Library"
// Optional: share[CKShare.SystemFieldKey.thumbnailImageData] = smallPNGData

let operation = CKModifyRecordsOperation(
    recordsToSave: [share], recordIDsToDelete: []
)
// Add to container.privateCloudDatabase and inspect per-record/completion errors.
```

For an existing share, fetch it using the `CKRecordNameZoneWideShare` ID shown above. A zone can have one zone-wide share or hierarchical shares, not both. Keep the zone stable across share attempts; creating a new zone per cancelled invite wastes zone quota and can leave orphaned metadata.

### 5.2 Use the current iOS 26 sharing APIs

`UICloudSharingController.init(preparationHandler:)` is deprecated after iOS 17. For a new share on iOS 26, prefer a lazy system-share preparation API rather than doing network work before the sheet appears:

```swift
let options = CKAllowedSharingOptions(
    allowedParticipantPermissionOptions: [.readOnly, .readWrite],
    allowedParticipantAccessOptions: .specifiedRecipientsOnly
)
let provider = NSItemProvider()
provider.registerCKShare(
    container: container,
    allowedSharingOptions: options
) {
    // Called lazily by the system. Ensure the zone exists, then save and return
    // the zone-wide CKShare. Throw on failure; do not return an unsaved share.
    try await shareService.createOrFetchFamilyShare()
}
let activity = UIActivityViewController(activityItems: [provider], applicationActivities: nil)
// Present from the active UIKit view controller.
```

The SwiftUI transfer equivalent is `CKShareTransferRepresentation` with `.prepareShare(container:allowedSharingOptions:preparationHandler:)` or `.existing(_:container:allowedSharingOptions:)` (iOS 16+). `NSItemProvider.registerCKShare` is also iOS 16+. The lazy handler avoids the “share sheet waits 1–2 seconds” and cancelled-invite zombie-share problem reported by developers; test cancel/retry behavior and reuse the stable share rather than creating duplicates.

For managing an **existing** share, participants, permissions, stopping sharing, or leaving, use `UICloudSharingController(share:container:)`; do not use the deprecated preparation initializer. If the product insists on using that controller for initial creation, pre-save the share and then use `init(share:container:)`, showing a progress state while the network save completes.

### 5.3 SwiftUI ↔ UIKit bridge

`UICloudSharingController` is a UIKit view controller designed for modal/popover presentation. Wrap a small presenter view controller in `UIViewControllerRepresentable`; present the sharing controller from `viewDidAppear`, and set the popover source on iPad. Do not merely embed it as an arbitrary SwiftUI child view.

```swift
final class SharingPresenter: UIViewController {
    let share: CKShare
    let container: CKContainer
    let delegate: UICloudSharingControllerDelegate
    var sharing: UICloudSharingController?

    init(share: CKShare, container: CKContainer, delegate: UICloudSharingControllerDelegate) {
        self.share = share
        self.container = container
        self.delegate = delegate
        super.init(nibName: nil, bundle: nil)
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard sharing == nil else { return }
        let controller = UICloudSharingController(share: share, container: container)
        controller.delegate = delegate
        controller.availablePermissions = [.allowPrivate, .allowReadOnly, .allowReadWrite]
        if let popover = controller.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = view.bounds
        }
        sharing = controller
        present(controller, animated: true)
    }
}
```

The representable's coordinator conforms to `UICloudSharingControllerDelegate` and forwards to SwiftUI on the main actor:

- `cloudSharingControllerDidSaveShare`: re-fetch the share and update `ShareBinding`/member rows.
- `cloudSharingControllerDidStopSharing`: distinguish owner stop from participant leave using `share.currentUserParticipant?.role`; revoke local shared access and clean only shared sync state.
- `cloudSharingController(_:failedToSaveShareWithError:)`: show the error and retain a retry path.
- `itemTitle(for:)` / `itemThumbnailData(for:)`: provide “Family Library” and a small app icon; do not rely on owner identity names.

For owner stop, confirm first. **Recommended non-destructive behavior:** revoke the share through the controller and keep an owner-local/exported copy of the family library before any zone deletion; if the product instead wants a destructive reset, explicitly delete the family zone after confirmation. Verify the chosen behavior on a real device because share/zone lifecycle details must not be assumed. Private chats are always untouched. For participant leave, the controller removes the participant's access; purge the participant's shared cache and binding. Apple's sharing documentation describes deleting the share to stop sharing and deleting a participant's share record to leave.

## 6. Invitee acceptance: cold launch, warm launch, and zone binding

### 6.1 Required plist and delegate bridge

Add `CKSharingSupported` to `Info.plist` as Boolean **YES**. This tells the system to launch the app when the share URL is tapped. For a scene-based SwiftUI app, add an application delegate and a `UIWindowSceneDelegate`; configure the scene delegate class in `application(_:configurationForConnecting:options:)` and attach the application delegate with `@UIApplicationDelegateAdaptor`.

```swift
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

@main
struct LocalAIChatApp: App {
    @UIApplicationDelegateAdaptor var appDelegate: AppDelegate
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
```

Implement **both** acceptance entry points in `SceneDelegate`:

```swift
// `shareAcceptance` is an injected coordinator, not a global singleton.
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    private let shareAcceptance = ShareAcceptance() // per-scene coordinator

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        // Cold launch / new scene: metadata is here, not in windowScene(_:userDidAccept...).
        if let metadata = connectionOptions.cloudKitShareMetadata {
            Task { await shareAcceptance.accept(metadata) }
        }
    }

    func windowScene(
        _ windowScene: UIWindowScene,
        userDidAcceptCloudKitShareWith metadata: CKShare.Metadata
    ) {
        // Running or suspended app with an existing scene.
        Task { await shareAcceptance.accept(metadata) }
    }
}
```

There is no SwiftUI `scene(_:userDidAcceptCloudKitShareWith:)` method to rely on. The UIKit methods are `windowScene(_:userDidAcceptCloudKitShareWith:)` and, for cold scene creation, `scene(_:willConnectTo:options:)` with `connectionOptions.cloudKitShareMetadata`. `UIApplicationDelegate.application(_:userDidAcceptCloudKitShareWith:)` is for non-scene apps and its documented availability ends at iOS 26; do not make it the primary scene-based path. Apple's [metadata lifecycle](https://developer.apple.com/documentation/cloudkit/ckshare/metadata) and [SwiftUI acceptance guide](https://developer.apple.com/documentation/coredata/accepting-share-invitations-in-a-swiftui-app) describe this exact cold/warm distinction.

For a **non-scene legacy app only**, the corresponding application-delegate signature is:

```swift
func application(
    _ application: UIApplication,
    userDidAcceptCloudKitShareWith metadata: CKShare.Metadata
) {
    Task { await shareAcceptance.accept(metadata) }
}
```

Do not use this as a substitute for the scene-based cold/warm paths above.

### 6.2 Accept operation and post-accept discovery

Validate `metadata.containerIdentifier` against our container before accepting. If `participantStatus == .pending`, create `CKAcceptSharesOperation`; if already `.accepted`, skip acceptance and bind the zone. Use the modern result callbacks, not the deprecated completion-block API.

```swift
let container = CKContainer(identifier: metadata.containerIdentifier)
let operation = CKAcceptSharesOperation(shareMetadatas: [metadata])
operation.qualityOfService = .utility
operation.perShareResultBlock = { _, result in
    // Inspect individual share errors; do not treat a partial failure as success.
}
operation.acceptSharesResultBlock = { result in
    switch result {
    case .success:
        Task { await shareAcceptance.bindAcceptedShare(metadata) }
    case .failure(let error):
        // Show a retryable joining error; preserve metadata for retry.
        break
    }
}
container.add(operation)
```

After success, CloudKit may still be finishing residual zone setup. Discover the shared zone with `sharedCloudDatabase.allRecordZones()` or database-change fetching, with a short bounded retry/backoff for initial visibility. Save the binding and start the shared engine only after the zone is available. Handle `.participantMayNeedVerification`, `.permissionFailure`, wrong Apple ID, removed share, and wrong container as terminal/retryable errors appropriate to the case. Do not show the library as joined before the shared zone and records are actually readable.

The joining UI then follows the handoff: **1 Joined on iCloud ✓ → 2 Reach homelab [Test] → 3 Connect**. Acceptance makes records readable immediately; it does not prove that the participant can reach the homelab or send messages. Keep sending disabled until the local Connect check succeeds, including for a CloudKit `.readWrite` participant.

## 7. Participant reachability and “Fix”

### 7.1 What can be tracked honestly

A participant runs a lightweight `GET /v1/models` check with a short timeout against the shared normalized base URL, using only that participant's local credentials. Save only a status, timestamps, and optional latency. Throttle automatic checks (for example, manual Test plus a five-minute background check); never send status updates per chat token.

For a **read-write** participant, a `MemberStatus` row in the family zone can report `reachable`, `unreachable`, or `testing` to the owner. CloudKit cannot enforce per-member authorship fields, so validate `participantID` against the current user and treat status as advisory rather than a security signal. The owner shows green only for a recent success and amber + **Fix** for a recent failure. “Fix” opens remediation instructions for that participant; it must not ask the owner to reveal or enter the participant's API key.

For a **read-only** participant, CloudKit rejects writes to the family zone. Their Reach result remains in local `device_state`; the owner must show **Not reported / check with participant**, not a fabricated green or amber state. If the product requires the owner to see read-only users' failures automatically, implement a separate status zone/share that only that participant and the owner can access. Do not weaken the family share to read-write, do not put status in `PrivateChatsZone` where the owner cannot read it, and do not expose private chats to obtain a status channel. A separate per-member status zone is the cleanest option; a single status zone shared read-write with everyone is simpler but allows participants to falsify one another's status and should be a conscious trust decision.

Use a freshness TTL: stale status is `unknown`, not proof that a server is down. The owner can still provide a manual remediation sheet, but cannot directly test another person's network or credentials.

## 8. Entitlements, provisioning, and CloudKit production setup

### 8.1 Capabilities and plist keys

In Xcode **Signing & Capabilities**, enable **iCloud → CloudKit**, choose/create one container, and enable **Background Modes → Remote notifications**. Xcode manages the signed entitlements and push capability; verify the final signed profile rather than hand-editing production values.

The logical entitlements are:

```xml
<key>com.apple.developer.icloud-services</key>
<array><string>CloudKit</string></array>
<key>com.apple.developer.icloud-container-identifiers</key>
<array><string>iCloud.com.example.local-ai-chat</string></array>
```

Also expect the signed push environment keys (`aps-environment` and, where Xcode emits it, `com.apple.developer.aps-environment`) and this `Info.plist` entry:

```xml
<key>UIBackgroundModes</key>
<array><string>remote-notification</string></array>
<key>CKSharingSupported</key><true/>
```

Use a real reverse-DNS container such as `iCloud.com.<team>.local-ai-chat`; the example above is a placeholder, not a value to copy blindly. `CKSyncEngine` requires CloudKit and remote-notification support. Apple's iCloud setup automatically adds Push Notifications when CloudKit is enabled. [Apple: configuring iCloud services](https://developer.apple.com/documentation/xcode/configuring-icloud-services), [background modes](https://developer.apple.com/documentation/xcode/configuring-background-execution-modes).

Do **not** add `com.apple.developer.icloud-extended-share-access` by default. It is a restricted iOS 26 entitlement for custom sharing UIs that need participant information, and Apple says end-user information may only be used transiently for display, not stored. A developer report identifies `InProcessShareOwnerParticipantInfo` as the value needed for owner identity access; verify approval and purpose with Apple before requesting it. Our app-owned `Member` names and share title avoid making this entitlement a dependency.

### 8.2 Developer Portal and TestFlight checklist

1. Register the app ID and enable iCloud/CloudKit and Push Notifications in the Developer Portal; associate the exact iCloud container with that app ID. Use automatic signing so the provisioning profile contains the capabilities.
2. Create/select the container in Xcode and confirm the same container identifier in every app target and in `CKContainer` construction. Do not change it after production data exists.
3. In CloudKit Console (`https://icloud.developer.apple.com/`), create/verify every record type, field, and required index in the development schema. Avoid relying on unique constraints; deterministic record IDs and conflict handling are more portable.
4. Deploy the development schema to **production** with **Deploy Schema Changes**. Production schema changes are additive; plan field additions before release. TestFlight uses production.
5. Enable iCloud Drive for the app on each test device, allow notifications, and use physical devices for sharing/remote-notification tests. Apple's CKSyncEngine sample notes that simulators cannot reliably register for the remote push notifications used by the sample.
6. If a test link falls back to iCloud web instead of opening the installed app, check app association/provisioning, `CKSharingSupported`, container environment settings, and the test Apple ID. Do not add a custom URL scheme as a substitute for fixing the native flow; a web fallback is a separate product decision.

## 9. iOS 26 / WWDC25–26 pitfalls and workarounds

| Finding | Status and evidence | Required workaround |
|---|---|---|
| Owner `userIdentity.nameComponents` can be empty on iOS 26 | **Reported and consistent with Apple's new restricted entitlement.** A June 2025 Stack Overflow question and a 2026 developer blog describe this; Apple documents `com.apple.developer.icloud-extended-share-access` from iOS 26. It is not safe to call every occurrence an Apple bug. | Use `Member.displayName`, stable participant IDs, and `CKShare.SystemFieldKey.title`/thumbnail. Fall back to initials/color. Request restricted entitlement only after approval and a demonstrated need. |
| Cold-launched share acceptance does not call the warm `windowScene` method | **Confirmed API lifecycle behavior, not merely a forum bug.** Apple says cold launch supplies metadata in `UIScene.ConnectionOptions.cloudKitShareMetadata`; warm launch calls `windowScene(_:userDidAcceptCloudKitShareWith:)`. Older developer reports describe missing the second tap. | Implement both paths and test force-quit/cold launch separately from warm/suspended launch. Add `CKSharingSupported`. |
| `UICloudSharingController.init(preparationHandler:)` is deprecated | **Confirmed by Apple availability (through iOS 17).** | Use lazy `NSItemProvider.registerCKShare` or `CKShareTransferRepresentation.ExportedShare.prepareShare`; use `init(share:container:)` for an existing share. |
| Core Data sharing can deadlock / permissions not persisting on iOS 26 | **Unverified developer report**, with no answer or Apple confirmation in the sources reviewed. It specifically concerns `NSPersistentCloudKitContainer.share()` and `CKShareTransferRepresentation.prepareShare`. | Avoid making this architecture depend on Core Data share calls. If Core Data is reconsidered, reproduce on a real TestFlight device and file Feedback with a minimal project. |
| Initial share sheet delay / cancelled invites leave zombie shares | **Developer report, not an Apple-confirmed bug.** | Use lazy preparation, stable zone/share IDs, progress UI, and cancel/retry tests. |
| Empty participant/owner names | **Expected privacy restriction risk, not something to “fix” with a blank label.** | Use app-owned names and non-empty fallbacks; never use email addresses as public display names. |
| CloudKit is not real-time | **Confirmed Apple behavior.** Sync timing is system-determined; notifications are hints, not a reliable change log. | Use change tokens/`CKSyncEngine`, local optimistic UI, manual fetch for critical actions, and offline outbox. |
| Read-only participants cannot report status | **Confirmed CloudKit permission model.** | Use local status or a separate status zone/share; never claim owner visibility that the permissions cannot provide. |

Useful primary references for the first three rows are [Apple's extended-share entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.icloud-extended-share-access), [the developer report](https://contagious.dev/blog/getting-the-owner-identity-and-name-from-cloudkits-ckshare-in-ios-26/), and [Apple's share metadata lifecycle](https://developer.apple.com/documentation/cloudkit/ckshare/metadata). The iOS 26 Core Data report is [this unverified question](https://stackoverflow.com/questions/79912375/nspersistentcloudkitcontainer-share-deadlocks-only-works-in-cksharetransferr); it should not be presented as an Apple-confirmed regression.

## 10. Verification plan

### 10.1 Offline CI: no live iCloud required

**Answer: yes for app logic and local persistence; no for live CloudKit on Linux.** Keep CloudKit behind a protocol and pure value-type DTOs. The Linux package can test models, SQL-independent merge logic, outbox transitions, and the sync state machine with a fake gateway. macOS/Xcode CI can additionally run the GRDB/SQLite repository and record-mapping tests; run those same SQL tests on Linux only when the selected GRDB version supports it. A CloudKit adapter should be compiled only with `#if canImport(CloudKit)`; do not try to instantiate CloudKit classes on Linux.

| Test | Setup and assertion |
|---|---|
| Local migration | Migrate an empty DB and a v1 fixture to the current schema; assert all rows and indexes survive and a second launch is a no-op. |
| Zone isolation | Save family and private conversations with the same local UUID; assert queries return only the requested zone and private rows never enter the family outbox. |
| Streaming write boundary | Feed 100 deltas; assert zero pending CloudKit changes until terminal completion, then exactly one pending save with final content/status. Repeat for Stop and failure. |
| Kill during stream | Recreate the store with a `streaming` row; assert recovery finalizes it once and never uploads partial text as sent. |
| Offline queue | Go offline with a user message and terminal assistant result; assert both local states survive relaunch and pending changes are sent once after reconnect. |
| Conflict merge | Apply older/newer remote records and a local dirty row; assert deterministic winner, no loss of pending edits, and no overwrite of an active stream. |
| State serialization | Feed fetched changes and a state update through the fake adapter; assert serialization is restored with the corresponding local records, not ahead of them. |
| Batch scope/limit | Generate more than 250 pending records and two zones; assert scoped batches never exceed 250 and never contain another zone. |
| Error mapping | Simulate `serverRecordChanged`, `zoneNotFound`, `unknownItem`, `permissionFailure`, `changeTokenExpired`, and `requestRateLimited`; assert the specified recovery action and no infinite retry loop. |
| Assets | Round-trip a small generated PNG and a model photo; assert CKAsset mapping, local file persistence after staged-file cleanup, and asset omission from list metadata. |
| Preferences/secrets | Assert private preferences sync only in the private zone and a fixture containing fake key/header values can never be serialized into a shared record. |
| Swift 6 concurrency | Run the package with Swift 6 language mode/strict concurrency; exercise delegate events serially and verify no mutable MainActor state is captured by the sync actor. |

Use a separate disposable CloudKit test container for any optional device integration tests; never run destructive integration tests against the production family library. Apple's sample also demonstrates two sync engines side by side for offline-ish integration testing, but real sharing still requires physical devices and real accounts. [Apple sample](https://github.com/apple/sample-cloudkit-sync-engine).

### 10.2 Real TestFlight protocol with two Apple IDs

**Prerequisites:** two physical iPhone/iPad devices running iOS 26 or 27, two different Apple IDs, the same TestFlight build/bundle ID/container on both, production schema deployed, iCloud Drive and notifications enabled for the app, and a test homelab/mock server reachable from both networks. Do not test two accounts by repeatedly signing one device in and out unless necessary; separate devices make acceptance and permission failures observable.

1. **Owner seed and privacy inspection.** Create a server name/base URL, model display name/icon/photo, family conversation/message/image, and a private chat. In CloudKit Console verify the family zone contains only intended shared records and no API key, custom header value, certificate pin, private-chat record, local path, or streaming delta. Verify the personal zone is unshared.
2. **Create and invite.** Start sharing with private access and both permission choices available. Send the invite through Messages. Confirm the share title is “Family Library,” not an empty owner name, and that the invite does not contain credentials.
3. **Cold invitee launch.** Force-quit the invitee app, tap the link in Messages, and verify the app launches, the joining screen appears, acceptance completes, and the shared zone/records become readable. Repeat with the app running and suspended. Test a wrong Apple ID, a removed invite, and a link opened when the app is not installed/recognized; record the fallback behavior rather than assuming it works.
4. **Read and connect.** Verify the invitee can read server name/address, model customizations, chats, messages, and images immediately after acceptance. Run Reach with the server up and down, then Connect with a locally entered test key if required. Sending stays disabled until Connect succeeds, even with read-write CloudKit permission.
5. **Read-write collaboration.** As a read-write participant, create/edit a chat, message, and permitted model customization; verify the owner receives them without duplicates. Stream a response and inspect CloudKit Console/operation logs: no per-token saves, exactly one terminal assistant save. Test Stop and failure as well.
6. **Read-only enforcement.** Change the participant to Only read. Verify reading still works, composer/editing controls are unavailable, and any attempted write fails cleanly with no local false “sent” state. Verify read-only Reach remains local and the owner sees the documented not-reported fallback unless a separate status channel exists.
7. **Participant management.** Change display names and permissions; verify empty iCloud names never produce blank UI. Remove one participant and verify their shared zone/cache disappears while other participants and the owner retain access. Repeat with participant-initiated Leave.
8. **Stop sharing and rejoin.** Confirm Stop sharing, verify all participants lose access and private chats remain untouched, and verify the owner's chosen local retention behavior. Rejoin with the original invite if the product permits it; ensure no duplicate zone/share or stale binding is created.
9. **Offline/conflict/background.** Use airplane mode, edit on both devices, reconnect, and resolve a conflict. Force-quit during streaming and during sync, relaunch, and verify outbox/state restoration. Sign out/in to the same and then a different iCloud account and verify cache privacy and rebinding. Test a large library and confirm batched fetches/sends complete.
10. **Reachability diagnostics.** Repeat Reach with VPN on/off, offline, wrong server address, and self-signed certificate states. Verify the participant's step stays open on failure, the owner's amber/Fix behavior matches the permission model, and no credentials or response bodies appear in status records or logs.
11. **Upgrade/migration.** Install the prior TestFlight build, add data, upgrade to the next build with additive CloudKit fields and a local SQLite migration, and verify old chats/assets/preferences remain readable and no duplicate records appear.

For each run record OS/build, Apple ID alias (not the real address in committed notes), zone/share IDs, permission, cold/warm path, and the exact failure. File Apple Feedback for reproducible platform failures with a minimal project; do not encode an unverified forum claim as a product assumption.

## 11. Handoff requirements traceability

| Handoff requirement | Where this document satisfies it |
|---|---|
| One family library in a custom zone, shared with zone-wide `CKShare(recordZoneID:)` | §§0–1, 3, 5: stable `FamilyLibraryZone`, share record, participant binding. |
| Private chats in a second unshared zone in each person's private DB | §§1–3: `PrivateChatsZone`, zone isolation, private preferences, privacy tests. |
| Decide Core Data vs `CKSyncEngine` before model layer | §1: explicit recommendation, comparison, pros/cons, and Swift 6/CI consequences. |
| Shared chats/messages/images/model settings/server address and name | §3: exact record schema and asset rules. |
| Never share API keys or custom header values | §§0, 2.2, 3.3, 10: Keychain-only secrets and privacy tests. |
| System sharing sheet; Chat = read-write and Only read = read-only | §5: current lazy sharing APIs, `UICloudSharingController`, permission options and delegate callbacks. |
| Participant list and display names | §§3, 5–6: `Member` records, `participantID`, non-empty fallback names, iOS 26 identity caveat. |
| Stop sharing and leave cleanly | §5: owner/participant role handling, cache cleanup, retention caveat, real-device steps. |
| Cold and warm invite acceptance | §6: `CKSharingSupported`, app/scene delegate bridge, connection options, `CKAcceptSharesOperation`, post-accept discovery. |
| Reach homelab, Connect, owner amber dot and Fix | §7: participant-initiated checks, status schema, read-only limitation, freshness and remediation behavior. |
| Streaming without CloudKit rate-limit storms | §4: local deltas, one terminal write, recovery, outbox, batching and conflict rules. |
| Swift 6 strict concurrency and Linux/macOS CI | §§1.4, 10.1: adapter boundary, actors/value types, serial delegate handling, fake gateway and SQLite tests. |
| Schema migrations and binary assets | §§3.4, 8.2, 10: additive CloudKit schema, local migrator, CKAsset staging/file handling. |
| Known iOS 26 / WWDC25–26 pitfalls | §9: verified API/entitlement changes and clearly labeled unverified reports; no invented bug claims. |
| Entitlements, provisioning, TestFlight with two Apple IDs | §§8, 10.2: capabilities, production schema deployment, complete physical-device protocol. |

### 11.1 Open product decisions to resolve before implementation

- Confirm whether **Allow private chats** follows the canvas ON state or the conservative OFF default. The technical zone design supports either without changing privacy boundaries.
- Confirm whether non-owners may edit model names/icons. Owner-only is the conservative UI default, but a single read-write family zone cannot technically enforce that for every record. Choose either app policy plus trust, or a separate settings zone/share before promising enforcement.
- Confirm voices are per-person (recommended) or library-wide. The schema currently chooses per-person private preferences; changing that requires an explicit family preference record and product decision.
- Decide whether owner-visible reachability for **read-only** participants is mandatory. If yes, budget for a separate status zone/share and its additional invite/acceptance flow; if no, show “Not reported” honestly.
- Reconcile the canvas footer “server settings never leave your devices” with the handoff's explicit sharing of server address/name. The security rule for keys/header values is unambiguous; the non-secret address/name copy needs design-owner sign-off.

## 12. Sources

### Apple primary sources

- [CloudKit: Shared Records](https://developer.apple.com/documentation/cloudkit/shared-records) — zone-wide shares, acceptance, participant permissions, stop/leave.
- [CloudKit: `CKShare(init(recordZoneID:))`](https://developer.apple.com/documentation/cloudkit/ckshare/init(recordzoneid:)) and [`CKRecordNameZoneWideShare`](https://developer.apple.com/documentation/cloudkit/ckrecordnamezonewideshare) — zone-wide identity and capabilities.
- [CloudKit: `CKSyncEngine`](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5), [configuration](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/configuration), [state](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5/state-swift.class), [delegate](https://developer.apple.com/documentation/cloudkit/cksyncenginedelegate-1q7g8) — database-scoped engines, serialization, events, scopes, errors, and ordering.
- [CloudKit: `CKDatabase`](https://developer.apple.com/documentation/cloudkit/ckdatabase) and [`sharedCloudDatabase`](https://developer.apple.com/documentation/cloudkit/ckcontainer/sharedclouddatabase) — private/shared database behavior.
- [CloudKit: `CKAsset`](https://developer.apple.com/documentation/cloudkit/ckasset), [`CKReference`](https://developer.apple.com/documentation/cloudkit/ckrecord/reference), and [remote records/change tokens](https://developer.apple.com/documentation/cloudkit/remote-records) — assets, same-zone references, and change tracking.
- [UIKit: `UICloudSharingController`](https://developer.apple.com/documentation/uikit/uicloudsharingcontroller), [`availablePermissions`](https://developer.apple.com/documentation/uikit/uicloudsharingcontroller/availablepermissions), and [`UICloudSharingControllerDelegate`](https://developer.apple.com/documentation/uikit/uicloudsharingcontrollerdelegate) — sharing UI and callbacks.
- [Foundation: `NSItemProvider.registerCKShare`](https://developer.apple.com/documentation/foundation/nsitemprovider/registerckshare(container:allowedsharingoptions:preparationhandler:)) and [CloudKit: `CKShareTransferRepresentation`](https://developer.apple.com/documentation/cloudkit/cksharetransferrepresentation) — current lazy sharing APIs.
- [CloudKit: `CKShare.Metadata`](https://developer.apple.com/documentation/cloudkit/ckshare/metadata), [UIKit: `UIWindowSceneDelegate`](https://developer.apple.com/documentation/uikit/uiwindowscenedelegate/windowscene(_:userdidacceptcloudkitsharewith:)), [UIScene.ConnectionOptions](https://developer.apple.com/documentation/uikit/uiscene/connectionoptions), and [Core Data: accepting invitations in SwiftUI](https://developer.apple.com/documentation/coredata/accepting-share-invitations-in-a-swiftui-app) — acceptance lifecycle.
- [Bundle Resources: `CKSharingSupported`](https://developer.apple.com/documentation/bundleresources/information-property-list/cksharingsupported) and [`com.apple.developer.icloud-extended-share-access`](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.icloud-extended-share-access) — plist and iOS 26 entitlement.
- [Xcode: configuring iCloud services](https://developer.apple.com/documentation/xcode/configuring-icloud-services), [background execution modes](https://developer.apple.com/documentation/xcode/configuring-background-execution-modes), and [CloudKit schema deployment](https://developer.apple.com/documentation/cloudkit/deploying-an-icloud-container-s-schema) — provisioning and production schema.
- [Core Data: sharing objects between iCloud users](https://developer.apple.com/documentation/coredata/sharing-core-data-objects-between-icloud-users) and [WWDC21 10015](https://developer.apple.com/videos/play/wwdc2021/10015/) — Core Data sharing limitations and private/shared stores.
- [SwiftData: syncing across a person's devices](https://developer.apple.com/documentation/swiftdata/syncing-model-data-across-a-persons-devices) and [`ModelConfiguration.CloudKitDatabase`](https://developer.apple.com/documentation/swiftdata/modelconfiguration/cloudkitdatabase-swift.struct) — automatic/private/none, not multi-user sharing.
- [WWDC26: What's new in SwiftData](https://developer.apple.com/videos/play/wwdc2026/274/) — 2027 session covers query sections, codable attributes, and observation/history, not a multi-user sharing API.
- [Apple: Get the most out of CloudKit Sharing](https://developer.apple.com/videos/play/tech-talks/10874/) — zone-wide versus hierarchical sharing and lifecycle.
- [Apple: CKSyncEngine sample](https://github.com/apple/sample-cloudkit-sync-engine) — current configuration and test patterns.

### Reports used as risk signals, not as Apple confirmation

- [Stack Overflow: owner name missing on iOS 26](https://stackoverflow.com/questions/79669033/see-owner-name-when-joining-a-public-shared-icloud-ckrecord-through-a-ckshare-on).
- [Developer blog: owner identity/name and the iOS 26 extended-share entitlement](https://contagious.dev/blog/getting-the-owner-identity-and-name-from-cloudkits-ckshare-in-ios-26/).
- [Stack Overflow: unverified iOS 26 Core Data share deadlock report](https://stackoverflow.com/questions/79912375/nspersistentcloudkitcontainer-share-deadlocks-only-works-in-cksharetransferr).
- [Stack Overflow: initial share sheet delay report](https://stackoverflow.com/questions/79831309/cloudkit-data-initial-share-sheet-in-swift-ui-and-ios-26).
- [Stack Overflow: older cold-launch acceptance report](https://stackoverflow.com/questions/75790739/problem-with-swiftui-cloud-sharing-apple-bug-or-not-work-around) and [fallback URL discussion](https://stackoverflow.com/questions/50937353/cloudkit-ckshare-url-goes-nowhere).

The research confirms the API/lifecycle requirements above; it does not claim that every reported iOS 26 sharing bug is Apple-confirmed. The real-device protocol is therefore a release gate, not a formality.
