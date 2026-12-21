import Foundation

/// Non-secret server metadata that may be shared with family participants.
/// Credentials and certificate pin material deliberately have no fields here.
public struct ServerProfile: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var baseURLString: String
    public var allowPrivateChats: Bool
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String = "homelab",
        baseURLString: String,
        allowPrivateChats: Bool = true,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.baseURLString = baseURLString
        self.allowPrivateChats = allowPrivateChats
        self.updatedAt = updatedAt
    }

    // Use an explicit allowlist so adding a secret-bearing type to this file can
    // never accidentally make it part of a shared ServerProfile payload.
    private enum CodingKeys: String, CodingKey {
        case id, name, baseURLString, allowPrivateChats, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "homelab"
        baseURLString = try container.decode(String.self, forKey: .baseURLString)
        allowPrivateChats = try container.decodeIfPresent(Bool.self, forKey: .allowPrivateChats) ?? true
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(baseURLString, forKey: .baseURLString)
        try container.encode(allowPrivateChats, forKey: .allowPrivateChats)
        try container.encode(updatedAt, forKey: .updatedAt)
    }
}

public struct HTTPHeaderPair: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var value: String

    public init(id: UUID = UUID(), name: String, value: String) {
        self.id = id
        self.name = name
        self.value = value
    }
}

/// The certificate material to hash when creating a SHA-256 pin.
public enum TLSPinTarget: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case leafDER = "leafDER"
    case leafSPKI = "leafSPKI"
    case anchorSPKI = "anchorSPKI"
}

public struct TLSPinRecord: Codable, Equatable, Hashable, Sendable {
    public var host: String
    public var port: Int
    /// Base64-encoded SHA-256 digest; the target identifies the hashed bytes.
    public var fingerprintSHA256: String
    public var target: TLSPinTarget
    public var pinnedAt: Date
    public var subjectSummary: String?

    public init(
        host: String,
        port: Int,
        fingerprintSHA256: String,
        target: TLSPinTarget,
        pinnedAt: Date = Date(),
        subjectSummary: String? = nil
    ) {
        self.host = host
        self.port = port
        self.fingerprintSHA256 = fingerprintSHA256
        self.target = target
        self.pinnedAt = pinnedAt
        self.subjectSummary = subjectSummary
    }
}

/// Device-local Keychain payload. This type must never be written to CloudKit.
public struct ServerSecrets: Codable, Equatable, Hashable, Sendable {
    public var apiKey: String?
    public var customHeaders: [HTTPHeaderPair]
    public var tlsPins: [String: TLSPinRecord]

    public init(
        apiKey: String? = nil,
        customHeaders: [HTTPHeaderPair] = [],
        tlsPins: [String: TLSPinRecord] = [:]
    ) {
        self.apiKey = apiKey
        self.customHeaders = customHeaders
        self.tlsPins = tlsPins
    }
}
