import Foundation
import LACModels
#if canImport(Security)
import CoreFoundation
import Security
#endif

/// Device-local secret storage. Implementations must never persist these values
/// in SQLite, CloudKit, or logs.
public protocol SecretsStore: Sendable {
    func loadSecrets(for serverID: UUID) async throws -> ServerSecrets
    func saveSecrets(_ secrets: ServerSecrets, for serverID: UUID) async throws
    func deleteSecrets(for serverID: UUID) async throws
}

/// Cross-platform secret store for tests and previews. Production code should
/// inject KeychainSecretsStore instead.
public actor InMemorySecretsStore: SecretsStore {
    private var secretsByServer: [UUID: ServerSecrets] = [:]

    public init(secrets: [UUID: ServerSecrets] = [:]) {
        secretsByServer = secrets
    }

    public func loadSecrets(for serverID: UUID) async throws -> ServerSecrets {
        secretsByServer[serverID] ?? ServerSecrets()
    }

    public func saveSecrets(_ secrets: ServerSecrets, for serverID: UUID) async throws {
        secretsByServer[serverID] = secrets
    }

    public func deleteSecrets(for serverID: UUID) async throws {
        secretsByServer.removeValue(forKey: serverID)
    }

    public func removeAll() {
        secretsByServer.removeAll()
    }
}

#if canImport(Security)
public enum KeychainSecretsStoreError: Error, Equatable, Sendable {
    case status(OSStatus)
    case invalidPayload
}

extension KeychainSecretsStoreError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .status(let status):
            return "Keychain operation failed with status \(status)"
        case .invalidPayload:
            return "The device-local secrets payload is invalid"
        }
    }
}

/// Generic-password Keychain storage scoped by server UUID. Both the
/// synchronizable flag and accessibility class are explicit: secrets never
/// become iCloud items and are unavailable after device lock.
public actor KeychainSecretsStore: SecretsStore {
    private let service: String
    private let accessGroup: String?

    public init(
        service: String = Bundle.main.bundleIdentifier
            ?? "com.davidbirks.localaichat",
        accessGroup: String? = nil
    ) {
        self.service = service
        self.accessGroup = accessGroup
    }

    private func baseQuery(for serverID: UUID) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: serverID.uuidString,
            kSecAttrSynchronizable as String: kCFBooleanFalse
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        return query
    }

    public func loadSecrets(for serverID: UUID) async throws -> ServerSecrets {
        var query = baseQuery(for: serverID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return ServerSecrets() }
        guard status == errSecSuccess else {
            throw KeychainSecretsStoreError.status(status)
        }
        guard let data = result as? Data else {
            throw KeychainSecretsStoreError.invalidPayload
        }
        do {
            return try JSONDecoder().decode(ServerSecrets.self, from: data)
        } catch {
            throw KeychainSecretsStoreError.invalidPayload
        }
    }

    public func saveSecrets(_ secrets: ServerSecrets, for serverID: UUID) async throws {
        let data: Data
        do {
            data = try JSONEncoder().encode(secrets)
        } catch {
            throw KeychainSecretsStoreError.invalidPayload
        }
        let query = baseQuery(for: serverID)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var newItem = query
            newItem[kSecValueData as String] = data
            newItem[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(newItem as CFDictionary, nil)
            // Another writer may have created the item between update and add.
            if status == errSecDuplicateItem {
                status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            }
        }
        guard status == errSecSuccess else {
            throw KeychainSecretsStoreError.status(status)
        }
    }

    public func deleteSecrets(for serverID: UUID) async throws {
        let status = SecItemDelete(baseQuery(for: serverID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainSecretsStoreError.status(status)
        }
    }
}
#endif
