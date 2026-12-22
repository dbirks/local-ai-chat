import Foundation
import LACModels

/// Errors produced while enforcing the CloudKit schema's privacy and identity rules.
public enum CloudKitSchemaError: Error, Equatable, Sendable {
    case forbiddenSecretKey(String)
    case invalidServerProfile(String)
    case invalidRecordName(String)
}

extension CloudKitSchemaError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .forbiddenSecretKey(let key):
            return "ServerProfile payload contains forbidden secret field: \(key)"
        case .invalidServerProfile(let reason):
            return "Invalid ServerProfile payload: \(reason)"
        case .invalidRecordName(let reason):
            return "Invalid CloudKit record name: \(reason)"
        }
    }
}

/// Platform-neutral CloudKit schema constants and mappers.
///
/// This type deliberately does not import CloudKit or CryptoKit. The same record
/// IDs and payload validation are therefore available in Linux unit tests.
public enum CloudKitSchema {
    public static let containerID = "iCloud.com.davidbirks.localaichat"
    public static let containerIdentifier = containerID

    public static let familyLibraryZoneName = "FamilyLibraryZone"
    public static let privateChatsZoneName = "PrivateChatsZone"
    public static let zoneWideShareRecordName = "CKRecordNameZoneWideShare"

    public static let serverProfileRecordType = "ServerProfile"
    public static let modelCustomizationRecordType = "ModelCustomization"
    public static let conversationRecordType = "Conversation"
    public static let messageRecordType = "Message"
    public static let memberRecordType = "Member"
    public static let memberStatusRecordType = "MemberStatus"
    public static let userPreferencesRecordType = "UserPreferences"

    public static let maxRecordsPerBatch = 250
    public static let modelRecordHashPrefixLength = 16

    public static func recordType(for kind: SyncRecordKind) -> String {
        switch kind {
        case .serverProfile: return serverProfileRecordType
        case .modelCustomization: return modelCustomizationRecordType
        case .conversation: return conversationRecordType
        case .message: return messageRecordType
        case .member: return memberRecordType
        case .memberStatus: return memberStatusRecordType
        case .userPreferences: return userPreferencesRecordType
        }
    }

    public static func zoneName(for scope: SyncZoneScope) -> String {
        switch scope {
        case .familyLibrary: return familyLibraryZoneName
        case .privateChats: return privateChatsZoneName
        }
    }

    /// Returns the stable record name for an outbox identity. UUID conversation
    /// and message IDs are used verbatim; model and member IDs are namespaced.
    public static func recordName(for kind: SyncRecordKind, recordID: String) -> String {
        switch kind {
        case .serverProfile:
            return "server-profile"
        case .modelCustomization:
            return recordID.hasPrefix("model-") ? recordID : modelRecordName(for: recordID)
        case .conversation, .message:
            return recordID
        case .member, .memberStatus:
            return recordID.hasPrefix("member-") ? recordID : memberRecordName(for: recordID)
        case .userPreferences:
            return "preferences"
        }
    }

    public static func modelRecordName(for rawModelID: String) -> String {
        "model-\(sha256Prefix(rawModelID))"
    }

    public static func memberRecordName(for participantID: String) -> String {
        "member-\(participantID)"
    }

    public static func statusRecordName(for participantID: String) -> String {
        memberRecordName(for: participantID)
    }

    public static func recordName(for model: ModelCustomization) -> String {
        modelRecordName(for: model.rawModelID)
    }

    public static func recordName(for profile: ServerProfile) -> String {
        "server-profile"
    }

    public static func recordName(for conversation: Conversation) -> String {
        conversation.id.uuidString
    }

    public static func recordName(for message: ChatMessage) -> String {
        message.id.uuidString
    }

    public static func recordName(for participantID: String, kind: SyncRecordKind) -> String {
        guard kind == .member || kind == .memberStatus else {
            return recordName(for: kind, recordID: participantID)
        }
        return memberRecordName(for: participantID)
    }

    /// Encodes a domain value with deterministic JSON key ordering.
    public static func payload<T: Encodable>(for value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    public static func decodePayload<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(T.self, from: data)
    }

    /// The only payload shape permitted for a shared ServerProfile.
    public static func serverProfilePayload(for profile: ServerProfile) throws -> Data {
        let data = try payload(for: profile)
        try validateServerProfilePayload(data)
        return data
    }

    public static func decodeServerProfilePayload(_ data: Data) throws -> ServerProfile {
        try validateServerProfilePayload(data)
        return try decodePayload(ServerProfile.self, from: data)
    }

    /// Recursively rejects credential/header/pin field names, including spelling
    /// variants such as `api_key` and `custom-headers`.
    public static func assertNoSecretFields(in data: Data) throws {
        let object = try jsonObject(data)
        try inspectForSecretFields(object)
    }

    public static func isServerProfilePayloadSafe(_ data: Data) -> Bool {
        do {
            try validateServerProfilePayload(data)
            return true
        } catch {
            return false
        }
    }

    /// Validates both the field allowlist and the non-secret server URL. Unknown
    /// top-level fields are rejected rather than silently ignored by Codable.
    public static func validateServerProfilePayload(_ data: Data) throws {
        let object = try jsonObject(data)
        guard let dictionary = object as? [String: Any] else {
            throw CloudKitSchemaError.invalidServerProfile("expected a JSON object")
        }
        try inspectForSecretFields(dictionary)

        let allowedFields: Set<String> = [
            "id", "name", "baseURLString", "allowPrivateChats", "updatedAt"
        ]
        for key in dictionary.keys where !allowedFields.contains(key) {
            throw CloudKitSchemaError.invalidServerProfile("unexpected field \(key)")
        }

        guard let profile = try? decodePayload(ServerProfile.self, from: data) else {
            throw CloudKitSchemaError.invalidServerProfile("payload does not match ServerProfile")
        }
        try validateServerURL(profile.baseURLString)
    }

    private static func jsonObject(_ data: Data) throws -> Any {
        do {
            return try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw CloudKitSchemaError.invalidServerProfile("malformed JSON")
        }
    }

    private static func inspectForSecretFields(_ value: Any) throws {
        if let dictionary = value as? [String: Any] {
            for (key, nestedValue) in dictionary {
                if forbiddenSecretKeys.contains(normalizedFieldName(key)) {
                    throw CloudKitSchemaError.forbiddenSecretKey(key)
                }
                try inspectForSecretFields(nestedValue)
            }
        } else if let array = value as? [Any] {
            for element in array {
                try inspectForSecretFields(element)
            }
        }
    }

    private static func normalizedFieldName(_ key: String) -> String {
        String(key.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private static var forbiddenSecretKeys: Set<String> {
        ["apikey", "customheaders", "tlspins"]
    }

    private static func validateServerURL(_ value: String) throws {
        guard let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              components.host != nil,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            throw CloudKitSchemaError.invalidServerProfile(
                "baseURLString must be an HTTP(S) URL without userinfo, query, or fragment"
            )
        }
    }

    // MARK: - Small, dependency-free SHA-256

    public static func sha256Prefix(_ value: String, length: Int = modelRecordHashPrefixLength) -> String {
        let hex = sha256Hex(value)
        let boundedLength = max(0, min(length, hex.count))
        return String(hex.prefix(boundedLength))
    }

    public static func sha256Hex(_ value: String) -> String {
        var message = Array(value.utf8)
        let bitLength = UInt64(message.count) &* 8
        message.append(0x80)
        while message.count % 64 != 56 {
            message.append(0)
        }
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
