import Foundation
import LACModels
#if canImport(Observation)
import Observation
#endif

/// Owner and invitee state for the shared Family Library.
#if canImport(Observation)
@Observable
#endif
@MainActor
public final class FamilyStore {
    public var state: FamilyLibraryState = .notShared
    public var syncStatus: SyncStatus = .idle
    public var isTestingReachability = false
    public var reachabilityResult: MemberReachability = .notReported
    public var errorMessage: String?

    private let family: any FamilySyncServicing
    private let discovery: (any DiscoveryServicing)?
    private let persistence: (any PersistenceServicing)?

    public init(
        family: any FamilySyncServicing,
        discovery: (any DiscoveryServicing)? = nil,
        persistence: (any PersistenceServicing)? = nil
    ) {
        self.family = family
        self.discovery = discovery
        self.persistence = persistence
    }

    public convenience init(
        familySync: any FamilySyncServicing,
        discovery: (any DiscoveryServicing)? = nil,
        persistence: (any PersistenceServicing)? = nil
    ) {
        self.init(family: familySync, discovery: discovery, persistence: persistence)
    }

    public func refreshState() async {
        state = await family.currentLibraryState()
        syncStatus = .synced(Date())
        errorMessage = nil
    }

    public func syncNow() async {
        syncStatus = .syncing
        do {
            try await family.syncNow()
            state = await family.currentLibraryState()
            syncStatus = .synced(Date())
            errorMessage = nil
        } catch {
            syncStatus = .error(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    public func updatePermission(_ permission: FamilyPermission, memberID: String) async {
        do {
            try await family.updatePermission(permission, memberID: memberID)
            await refreshState()
        } catch {
            syncStatus = .error(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    public func updatePermission(memberID: String, permission: FamilyPermission) async {
        await updatePermission(permission, memberID: memberID)
    }

    public func setAllowPrivateChats(_ allow: Bool) async {
        do {
            try await family.setAllowPrivateChats(allow)
            await refreshState()
        } catch {
            syncStatus = .error(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    public func stopSharing() async {
        do {
            try await family.stopSharing()
            await refreshState()
        } catch {
            syncStatus = .error(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    public func leaveShare() async {
        do {
            try await family.leaveShare()
            await refreshState()
        } catch {
            syncStatus = .error(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    /// CloudKit acceptance completes step one. The invite already carries the
    /// server profile; credentials are never added to the shared state.
    public func acceptInvite() {
        guard case .participant(_, _, _, _) = state else {
            errorMessage = "No family invite is available to accept."
            return
        }
        setInviteeJoinStep(.reachServer)
        reachabilityResult = .notReported
        errorMessage = nil
    }

    public func joinLibrary() {
        acceptInvite()
    }

    public func markJoinedICloud() {
        acceptInvite()
    }

    /// Explicitly set the invitee step when a CloudKit delegate reports an
    /// acceptance or a later remediation event.
    public func setInviteeJoinStep(_ step: InviteeJoinStep) {
        guard case let .participant(ownerName, permission, _, serverProfile) = state else { return }
        state = .participant(
            ownerName: ownerName,
            permission: permission,
            joinStep: step,
            serverProfile: serverProfile
        )
    }

    public func testInviteeReachability() async {
        guard !isTestingReachability else { return }
        isTestingReachability = true
        defer { isTestingReachability = false }
        let result = await family.testInviteeReachability()
        reachabilityResult = result
        switch result {
        case .reachable:
            setInviteeJoinStep(.connect)
            errorMessage = nil
        case .unreachable(let reason, _):
            setInviteeJoinStep(.reachServer)
            errorMessage = reason
        case .notReported:
            errorMessage = nil
        }
    }

    public func testReachability() async {
        await testInviteeReachability()
    }

    /// Perform the invite address's actual discovery/model check. Only after it
    /// succeeds does the participant become ready to send.
    public func connectInvitee(
        apiKey: String? = nil,
        customHeaders: [HTTPHeaderPair] = []
    ) async {
        guard let discovery else {
            errorMessage = "Connection service is not configured."
            return
        }
        guard case let .participant(_, _, joinStep, invitedProfile) = state,
              (joinStep == .connect || joinStep == .ready) else {
            errorMessage = "Test the server reachability before connecting."
            return
        }
        guard let serverProfile = invitedProfile else {
            errorMessage = "The invite does not include a server address."
            return
        }
        do {
            _ = try await discovery.testConnection(
                baseURL: serverProfile.baseURLString,
                apiKey: apiKey,
                headers: customHeaders,
                trustPin: false
            )
            if let persistence {
                let secrets = (try await persistence.loadServerSecrets()) ?? ServerSecrets()
                try await persistence.saveServerSecrets(ServerSecrets(
                    apiKey: apiKey,
                    customHeaders: customHeaders,
                    tlsPins: secrets.tlsPins
                ))
                try await persistence.saveServerProfile(serverProfile)
            }
            setInviteeJoinStep(.ready)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func connect(
        apiKey: String? = nil,
        customHeaders: [HTTPHeaderPair] = []
    ) async {
        await connectInvitee(apiKey: apiKey, customHeaders: customHeaders)
    }
}
