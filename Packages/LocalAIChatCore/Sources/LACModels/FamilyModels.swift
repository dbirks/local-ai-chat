import Foundation

public enum FamilyPermission: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case chat = "chat"
    case readOnly = "readOnly"

    public var displayName: String {
        switch self {
        case .chat:
            return "Chat"
        case .readOnly:
            return "Only read"
        }
    }
}

public enum MemberReachability: Codable, Equatable, Hashable, Sendable {
    case reachable(latencyMs: Int, checkedAt: Date)
    case unreachable(reason: String?, checkedAt: Date)
    case notReported
}

public struct FamilyMember: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var displayName: String
    public var initials: String
    public var colorIndex: Int
    public var isOwner: Bool
    public var permission: FamilyPermission
    public var reachability: MemberReachability

    public init(
        id: String,
        displayName: String,
        initials: String? = nil,
        colorIndex: Int? = nil,
        isOwner: Bool = false,
        permission: FamilyPermission = .chat,
        reachability: MemberReachability = .notReported
    ) {
        self.id = id
        self.displayName = displayName
        if let initials = initials, !initials.isEmpty {
            self.initials = initials
        } else {
            self.initials = Self.defaultInitials(for: displayName)
        }
        self.colorIndex = colorIndex ?? Self.defaultColorIndex(for: id, isOwner: isOwner)
        self.isOwner = isOwner
        self.permission = permission
        self.reachability = reachability
    }

    private static func defaultInitials(for displayName: String) -> String {
        let words = displayName.split(whereSeparator: { $0.isWhitespace })
        guard !words.isEmpty else { return "?" }
        return words.prefix(2).map { $0.prefix(1).uppercased() }.joined()
    }

    /// Stable across launches (unlike Swift's randomized `hashValue`). Owner zero
    /// reserves the neutral avatar slot; other members use the colored palette.
    private static func defaultColorIndex(for id: String, isOwner: Bool) -> Int {
        if isOwner { return 0 }
        var value = 0
        for byte in id.utf8 {
            value = (value * 33 + Int(byte)) % 6
        }
        return 1 + (value % 5)
    }
}

public enum InviteeJoinStep: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case joinedICloud = "joinedICloud"
    case reachServer = "reachServer"
    case connect = "connect"
    case ready = "ready"
}

public enum FamilyLibraryState: Codable, Equatable, Hashable, Sendable {
    case notShared
    case owner(
        shareURL: URL?,
        members: [FamilyMember],
        defaultPermission: FamilyPermission,
        allowPrivateChats: Bool
    )
    case participant(
        ownerName: String,
        permission: FamilyPermission,
        joinStep: InviteeJoinStep,
        serverProfile: ServerProfile?
    )
}
