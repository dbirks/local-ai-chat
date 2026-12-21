import Foundation
import Testing
import LACModels

@Suite("Family and sync contract models")
struct FamilyAndSyncModelsTests {
    @Test func memberInitialsAndColorsHaveSafeDefaults() {
        let member = FamilyMember(id: "member-ada", displayName: "Ada Lovelace")
        #expect(member.initials == "AL")
        #expect((0..<6).contains(member.colorIndex))
        #expect(member.reachability == .notReported)

        let sameMember = FamilyMember(id: "member-ada", displayName: "Ada Lovelace")
        #expect(member.colorIndex == sameMember.colorIndex)

        let owner = FamilyMember(id: "owner", displayName: "David", isOwner: true)
        #expect(owner.initials == "D")
        #expect(owner.colorIndex == 0)

        let blank = FamilyMember(id: "blank", displayName: "  ")
        #expect(blank.initials == "?")

        let explicit = FamilyMember(
            id: "explicit",
            displayName: "Grace Hopper",
            initials: "GH",
            colorIndex: 4,
            permission: .readOnly
        )
        #expect(explicit.initials == "GH")
        #expect(explicit.colorIndex == 4)
        #expect(explicit.permission.displayName == "Only read")
    }

    @Test func reachabilityAndFamilyStateRoundTrip() throws {
        let reachable = MemberReachability.reachable(latencyMs: 42, checkedAt: fixtureDate)
        let unreachable = MemberReachability.unreachable(reason: "timeout", checkedAt: fixtureDate)
        #expect(try roundTrip(reachable) == reachable)
        #expect(try roundTrip(unreachable) == unreachable)
        #expect(try roundTrip(MemberReachability.notReported) == .notReported)

        let member = FamilyMember(id: "member-1", displayName: "Sam Example")
        let ownerState = FamilyLibraryState.owner(
            shareURL: URL(string: "https://icloud.example/share/1"),
            members: [member],
            defaultPermission: .readOnly,
            allowPrivateChats: false
        )
        #expect(try roundTrip(ownerState) == ownerState)

        let profile = ServerProfile(baseURLString: "https://homelab.example/v1", updatedAt: fixtureDate)
        let participantState = FamilyLibraryState.participant(
            ownerName: "David",
            permission: .chat,
            joinStep: .connect,
            serverProfile: profile
        )
        #expect(try roundTrip(participantState) == participantState)
        #expect(try roundTrip(FamilyLibraryState.notShared) == .notShared)
    }

    @Test func syncContractsRoundTrip() throws {
        #expect(SyncZoneScope.allCases.count == 2)
        #expect(SyncOutboxOperation.allCases.count == 2)
        #expect(SyncRecordKind.allCases.count == 7)
        #expect(InviteeJoinStep.allCases.count == 4)
        #expect(try roundTrip(SyncStatus.synced(fixtureDate)) == .synced(fixtureDate))
        #expect(try roundTrip(SyncStatus.error("offline")) == .error("offline"))
        #expect(try roundTrip(SyncStatus.idle) == .idle)
        #expect(try roundTrip(SyncStatus.syncing) == .syncing)
        #expect(try roundTrip(SyncStatus.offline) == .offline)
    }
}
