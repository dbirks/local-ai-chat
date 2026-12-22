#if canImport(CloudKit)
import CloudKit
import Foundation

public enum ShareManagerError: Error, Equatable, Sendable {
    case wrongContainer
    case invalidShare
    case acceptanceFailed(String)
    case notShareOwner
}

extension ShareManagerError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .wrongContainer:
            return "The share belongs to a different iCloud container"
        case .invalidShare:
            return "The CloudKit record is not a zone-wide family share"
        case .acceptanceFailed(let reason):
            return "Could not accept the family share: \(reason)"
        case .notShareOwner:
            return "Only the share owner can stop sharing"
        }
    }
}

private final class CloudKitShareAcceptanceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var acceptedShare: CKShare?
    private var perShareError: (any Error)?

    func succeed(_ share: CKShare) {
        lock.lock()
        acceptedShare = share
        lock.unlock()
    }

    func fail(_ error: any Error) {
        lock.lock()
        perShareError = error
        lock.unlock()
    }

    func result(fallback: CKShare) -> Result<CKShare, any Error> {
        lock.lock()
        defer { lock.unlock() }
        if let perShareError { return .failure(perShareError) }
        return .success(acceptedShare ?? fallback)
    }
}

/// Owns the stable zone-wide Family Library share and invitee acceptance.
/// No API keys, header values, or TLS pins are read or written by this type.
public actor ShareManager {
    public let container: CKContainer
    public let familyZoneID: CKRecordZone.ID
    public private(set) var defaultPermission: FamilyPermission
    private var appOwnedDisplayNames: [String: String]

    public init(
        container: CKContainer = CKContainer(identifier: CloudKitSchema.containerID),
        defaultPermission: FamilyPermission = .chat,
        appOwnedDisplayNames: [String: String] = [:]
    ) {
        self.container = container
        self.familyZoneID = CKRecordZone.ID(zoneName: CloudKitSchema.familyLibraryZoneName)
        self.defaultPermission = defaultPermission
        self.appOwnedDisplayNames = appOwnedDisplayNames
    }

    public var zoneWideShareRecordID: CKRecord.ID {
        CKRecord.ID(
            recordName: CKRecordNameZoneWideShare,
            zoneID: familyZoneID
        )
    }

    /// Ensures the stable zone exists, then lazily creates or fetches the one
    /// zone-wide share. Existing shares are reused rather than duplicated.
    public func createOrFetchFamilyShare() async throws -> CKShare {
        let database = container.privateCloudDatabase
        let zone = CKRecordZone(zoneID: familyZoneID)
        do {
            try await database.save(zone)
        } catch {
            // Saving an already-existing custom zone is harmless. Verify that
            // it is visible instead of assuming every save error is benign.
            _ = try await database.recordZone(for: familyZoneID)
        }

        if let existing = try await fetchFamilyShare() {
            return existing
        }
        let share = CKShare(recordZoneID: familyZoneID)
        share.publicPermission = .none
        share[CKShare.SystemFieldKey.title] = "Family Library"
        do {
            try await database.save(share)
            return share
        } catch {
            // A concurrent preparation can win the race. Reuse its saved share.
            if let existing = try? await fetchFamilyShare() {
                return existing
            }
            throw error
        }
    }

    public func fetchFamilyShare() async throws -> CKShare? {
        do {
            let record = try await container.privateCloudDatabase.record(for: zoneWideShareRecordID)
            guard let share = record as? CKShare else { throw ShareManagerError.invalidShare }
            return share
        } catch let error as CKError {
            if error.code == .itemNotFound || error.code == .unknownItem {
                return nil
            }
            throw error
        }
    }

    /// Accepts metadata supplied by either cold-launch connection options or a
    /// warm-launch window-scene callback. Already accepted shares are rebound
    /// without issuing another acceptance operation.
    public func accept(_ metadata: CKShare.Metadata) async throws -> CKShare {
        guard let containerID = container.containerIdentifier,
              containerID == metadata.containerIdentifier else {
            throw ShareManagerError.wrongContainer
        }
        if metadata.participantStatus == .accepted {
            return metadata.share
        }
        if metadata.participantStatus == .removed {
            throw ShareManagerError.acceptanceFailed("the invitation was removed")
        }

        let operation = CKAcceptSharesOperation(shareMetadatas: [metadata])
        operation.qualityOfService = .utility
        let box = CloudKitShareAcceptanceBox()
        let fallbackShare = metadata.share
        return try await withCheckedThrowingContinuation { continuation in
            operation.perShareResultBlock = { _, _, result in
                switch result {
                case .success(let share):
                    box.succeed(share)
                case .failure(let error):
                    box.fail(error)
                }
            }
            operation.acceptSharesResultBlock = { result in
                switch result {
                case .success:
                    continuation.resume(with: box.result(fallback: fallbackShare))
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
            container.add(operation)
        }
    }

    /// Maps participants without depending on iCloud name components, which can
    /// be empty on iOS 26. App-owned names and stable IDs drive the fallback UI.
    public func familyMember(from participant: CKShare.Participant) -> FamilyMember {
        let participantID = participant.participantID
        let displayName = appOwnedDisplayNames[participantID]
            ?? Self.formattedName(from: participant.userIdentity.nameComponents)
            ?? "Family member"
        let permission: FamilyPermission = participant.permission == .readWrite ? .chat : .readOnly
        return FamilyMember(
            id: participantID,
            displayName: displayName,
            isOwner: participant.role == .owner,
            permission: permission
        )
    }

    public func members(from share: CKShare) -> [FamilyMember] {
        share.participants.map { familyMember(from: $0) }.sorted { lhs, rhs in
            if lhs.isOwner != rhs.isOwner { return lhs.isOwner }
            if lhs.displayName != rhs.displayName { return lhs.displayName < rhs.displayName }
            return lhs.id < rhs.id
        }
    }

    public func setDisplayName(_ name: String, forParticipantID participantID: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        appOwnedDisplayNames[participantID] = trimmed.isEmpty ? nil : trimmed
    }

    /// Sets the permission offered for subsequently prepared invitations. The
    /// system sharing controller remains the authority for existing participants.
    public func setDefaultPermission(_ permission: FamilyPermission) {
        defaultPermission = permission
    }

    /// Stops the owner's share while retaining the zone and all local records.
    public func stopSharing() async throws {
        guard let share = try await fetchFamilyShare() else { throw ShareManagerError.invalidShare }
        guard share.currentUserParticipant?.role != .privateUser else {
            throw ShareManagerError.notShareOwner
        }
        try await container.privateCloudDatabase.deleteRecord(withID: share.recordID)
    }

    /// Leaves as a participant by deleting only the participant's shared share
    /// record. The owner's zone and every private database are left untouched.
    public func leaveShare(_ share: CKShare) async throws {
        guard share.currentUserParticipant?.role != .owner else {
            throw ShareManagerError.notShareOwner
        }
        try await container.sharedCloudDatabase.deleteRecord(withID: share.recordID)
    }

    /// Lazy system-share preparation. The handler runs only when the system
    /// requests the share, avoiding network work before the sheet is presented.
    public func makeShareItemProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        let options = CKAllowedSharingOptions(
            allowedParticipantPermissionOptions: [.readOnly, .readWrite],
            allowedParticipantAccessOptions: .specifiedRecipientsOnly
        )
        provider.registerCKShare(
            container: container,
            allowedSharingOptions: options
       ) {
            try await self.createOrFetchFamilyShare()
        }
        return provider
    }

    private static func formattedName(from components: PersonNameComponents?) -> String? {
        guard let components else { return nil }
        let name = PersonNameComponentsFormatter().string(from: components)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

#if canImport(UIKit)
import UIKit

public extension ShareManager {
    /// Management of an existing share uses the current initializer, never the
    /// deprecated preparation-handler initializer.
    func makeSharingController(for share: CKShare) -> UICloudSharingController {
        let controller = UICloudSharingController(share: share, container: container)
        controller.availablePermissions = [.allowPrivate, .allowReadOnly, .allowReadWrite]
        return controller
    }
}
#endif
#endif
