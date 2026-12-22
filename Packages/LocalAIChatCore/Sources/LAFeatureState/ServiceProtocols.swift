import Foundation
import LACModels

// MARK: - DTOs

/// Result of a successful discovery probe (`GET /v1/models` + optional `/model/info`).
public struct DiscoverySummary: Sendable, Equatable {
    public var baseURLString: String
    public var latencyMs: Int
    public var models: [ModelDescriptor]
    /// Tidied first-run suggestions, keyed by raw model ID.
    public var suggestedDisplayNames: [String: String]

    public init(
        baseURLString: String,
        latencyMs: Int,
        models: [ModelDescriptor] = [],
        suggestedDisplayNames: [String: String] = [:]
    ) {
        self.baseURLString = baseURLString
        self.latencyMs = latencyMs
        self.models = models
        self.suggestedDisplayNames = suggestedDisplayNames
    }
}

/// One delta yielded by an SSE chat stream. Reasoning is separated upstream so
/// the UI can render the collapsible "Thought for Ns" disclosure independently.
public enum ChatStreamChunk: Sendable, Equatable {
    case reasoningDelta(String)
    case contentDelta(String)
}

/// A generated image cached by the asset store; the UI renders it from the asset ID.
public struct GeneratedImagePayload: Sendable, Equatable {
    public var localAssetID: String
    public var revisedPrompt: String?

    public init(localAssetID: String, revisedPrompt: String? = nil) {
        self.localAssetID = localAssetID
        self.revisedPrompt = revisedPrompt
    }
}

/// Thrown by a discovery service when the server presents an untrusted
/// self-signed certificate. The setup screen offers inline trust for this host.
public struct SelfSignedCertificateChallenge: Error, Sendable, Equatable {
    public var host: String
    public var port: Int
    public var fingerprintSHA256: String
    public var subjectSummary: String?

    public init(
        host: String,
        port: Int,
        fingerprintSHA256: String,
        subjectSummary: String? = nil
    ) {
        self.host = host
        self.port = port
        self.fingerprintSHA256 = fingerprintSHA256
        self.subjectSummary = subjectSummary
    }
}

// MARK: - Service protocols
// These decouple the UI stores from concrete networking / GRDB / CloudKit /
// AVFoundation implementations so every store compiles and unit-tests in isolation.

public protocol DiscoveryServicing: Sendable {
    func testConnection(
        baseURL: String,
        apiKey: String?,
        headers: [HTTPHeaderPair],
        trustPin: Bool
    ) async throws -> DiscoverySummary
}

public protocol ChatStreamingServicing: Sendable {
    func streamReply(
        conversationID: UUID,
        messages: [ChatMessage],
        modelID: String
    ) -> AsyncThrowingStream<ChatStreamChunk, Error>

    func generateImage(prompt: String, modelID: String) async throws -> GeneratedImagePayload

    func transcribe(audioFileURL: URL, modelID: String) async throws -> String

    func synthesizeSpeech(text: String, modelID: String, voiceID: String) async throws -> Data
}

public protocol PersistenceServicing: Sendable {
    func loadServerProfile() async throws -> ServerProfile?
    func saveServerProfile(_ profile: ServerProfile) async throws

    /// Device-local Keychain payload. Never leaves the device.
    func loadServerSecrets() async throws -> ServerSecrets?
    func saveServerSecrets(_ secrets: ServerSecrets) async throws

    func loadModelCustomizations() async throws -> [ModelCustomization]
    func saveModelCustomizations(_ customizations: [ModelCustomization]) async throws

    func loadConversations() async throws -> [Conversation]
    func saveConversation(_ conversation: Conversation) async throws
    func deleteConversation(id: UUID) async throws

    func loadMessages(conversationID: UUID) async throws -> [ChatMessage]
    func saveMessages(_ messages: [ChatMessage]) async throws

    /// The single terminal write performed when a streamed reply completes,
    /// stops, or fails. Token deltas are never persisted.
    func saveTerminalMessage(_ message: ChatMessage) async throws
    func deleteMessage(id: UUID) async throws

    func loadPreferences() async throws -> UserPreferences
    func savePreferences(_ preferences: UserPreferences) async throws
}

public protocol FamilySyncServicing: Sendable {
    func currentLibraryState() async -> FamilyLibraryState
    func syncNow() async throws
    func updatePermission(_ permission: FamilyPermission, memberID: String) async throws
    func setAllowPrivateChats(_ allow: Bool) async throws
    func stopSharing() async throws
    func leaveShare() async throws
    func testInviteeReachability() async -> MemberReachability
}

public protocol TitleGenerating: Sendable {
    /// 3–5 word title for a conversation, generated from the first exchange.
    func generateTitle(firstPrompt: String, firstReply: String) async -> String
}
