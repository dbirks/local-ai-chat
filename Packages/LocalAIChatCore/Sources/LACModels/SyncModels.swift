import Foundation

public enum SyncZoneScope: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case familyLibrary = "familyLibrary"
    case privateChats = "privateChats"
}

public enum SyncOutboxOperation: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case upsert = "upsert"
    case delete = "delete"
}

public enum SyncRecordKind: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case serverProfile = "serverProfile"
    case modelCustomization = "modelCustomization"
    case conversation = "conversation"
    case message = "message"
    case member = "member"
    case memberStatus = "memberStatus"
    case userPreferences = "userPreferences"
}

public enum SyncStatus: Codable, Equatable, Hashable, Sendable {
    case idle
    case syncing
    case synced(Date)
    case offline
    case error(String)
}
