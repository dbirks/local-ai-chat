import Foundation

public enum MessageRole: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case user = "user"
    case assistant = "assistant"
    case system = "system"
}

public enum MessageStatus: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case queued = "queued"
    case streaming = "streaming"
    case sent = "sent"
    case failed = "failed"
}

public enum AttachmentKind: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case image = "image"
    case textFile = "textFile"
    case pdf = "pdf"
    case other = "other"
}

public struct MessageAttachment: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var kind: AttachmentKind
    public var filename: String
    public var mimeType: String
    public var localAssetID: String
    public var byteCount: Int
    public var extractedText: String?

    public init(
        id: UUID = UUID(),
        kind: AttachmentKind,
        filename: String,
        mimeType: String,
        localAssetID: String,
        byteCount: Int,
        extractedText: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.filename = filename
        self.mimeType = mimeType
        self.localAssetID = localAssetID
        self.byteCount = byteCount
        self.extractedText = extractedText
    }
}

public struct Conversation: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var title: String
    public var isPrivate: Bool
    public var createdByParticipantID: String?
    public var createdByName: String
    public var createdByColorIndex: Int
    public var defaultModelID: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var isDeleted: Bool
    public var hasGeneratedImages: Bool

    public init(
        id: UUID = UUID(),
        title: String = "New Chat",
        isPrivate: Bool = false,
        createdByParticipantID: String? = nil,
        createdByName: String = "You",
        createdByColorIndex: Int = 0,
        defaultModelID: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isDeleted: Bool = false,
        hasGeneratedImages: Bool = false
    ) {
        self.id = id
        self.title = title
        self.isPrivate = isPrivate
        self.createdByParticipantID = createdByParticipantID
        self.createdByName = createdByName
        self.createdByColorIndex = createdByColorIndex
        self.defaultModelID = defaultModelID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isDeleted = isDeleted
        self.hasGeneratedImages = hasGeneratedImages
    }
}

public struct ChatMessage: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var conversationID: UUID
    public var role: MessageRole
    public var content: String
    public var reasoningContent: String?
    public var reasoningDurationSeconds: Double?
    public var modelID: String?
    public var authorParticipantID: String?
    public var authorName: String?
    public var status: MessageStatus
    public var failureReason: String?
    public var attachments: [MessageAttachment]
    public var generatedImageAssetID: String?
    public var revisedImagePrompt: String?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        conversationID: UUID,
        role: MessageRole,
        content: String = "",
        reasoningContent: String? = nil,
        reasoningDurationSeconds: Double? = nil,
        modelID: String? = nil,
        authorParticipantID: String? = nil,
        authorName: String? = nil,
        status: MessageStatus = .queued,
        failureReason: String? = nil,
        attachments: [MessageAttachment] = [],
        generatedImageAssetID: String? = nil,
        revisedImagePrompt: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.conversationID = conversationID
        self.role = role
        self.content = content
        self.reasoningContent = reasoningContent
        self.reasoningDurationSeconds = reasoningDurationSeconds
        self.modelID = modelID
        self.authorParticipantID = authorParticipantID
        self.authorName = authorName
        self.status = status
        self.failureReason = failureReason
        self.attachments = attachments
        self.generatedImageAssetID = generatedImageAssetID
        self.revisedImagePrompt = revisedImagePrompt
        self.createdAt = createdAt
    }
}
