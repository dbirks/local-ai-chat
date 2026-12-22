import Foundation
import LACModels

/// One item in an OpenAI-compatible multimodal message content array.
public enum ChatContentPart: Codable, Equatable, Sendable {
    case text(String)
    case imageURL(dataURL: String, detail: String?)

    private enum CodingKeys: String, CodingKey {
        case type, text, imageURL = "image_url"
    }

    private struct ImageURL: Codable, Equatable, Sendable {
        let url: String
        let detail: String?
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "text":
            self = .text(try container.decode(String.self, forKey: .text))
        case "image_url":
            let image = try container.decode(ImageURL.self, forKey: .imageURL)
            self = .imageURL(dataURL: image.url, detail: image.detail)
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: container,
                debugDescription: "Unsupported chat content part type: \(type)"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let text):
            try container.encode("text", forKey: .type)
            try container.encode(text, forKey: .text)
        case .imageURL(let dataURL, let detail):
            try container.encode("image_url", forKey: .type)
            try container.encode(ImageURL(url: dataURL, detail: detail), forKey: .imageURL)
        }
    }
}

/// A chat message in the wire format accepted by OpenAI-compatible servers.
///
/// `content` is a string for ordinary messages. `parts` is used for multimodal
/// messages and is encoded as the `content` array instead of the string.
public struct ChatRequestMessage: Codable, Equatable, Sendable {
    public var role: String
    public var content: String
    public var parts: [ChatContentPart]?

    public init(role: String, content: String) {
        self.role = role
        self.content = content
        self.parts = nil
    }

    public init(role: String, parts: [ChatContentPart]) {
        self.role = role
        self.parts = parts
        self.content = Self.text(from: parts)
    }

    public init(role: String, content: [ChatContentPart]) {
        self.init(role: role, parts: content)
    }

    private static func text(from parts: [ChatContentPart]) -> String {
        parts.compactMap { part -> String? in
            if case .text(let text) = part { return text }
            return nil
        }.joined()
    }

    private enum CodingKeys: String, CodingKey {
        case role, content
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        role = try container.decode(String.self, forKey: .role)
        if let string = try? container.decode(String.self, forKey: .content) {
            content = string
            parts = nil
        } else {
            let decodedParts = try container.decode([ChatContentPart].self, forKey: .content)
            parts = decodedParts
            content = Self.text(from: decodedParts)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(role, forKey: .role)
        if let parts {
            try container.encode(parts, forKey: .content)
        } else {
            try container.encode(content, forKey: .content)
        }
    }
}

public struct ChatCompletionRequest: Codable, Equatable, Sendable {
    public var model: String
    public var messages: [ChatRequestMessage]
    public var temperature: Double?
    public var stream: Bool

    public init(
        model: String,
        messages: [ChatRequestMessage],
        temperature: Double? = nil,
        stream: Bool = true
    ) {
        self.model = model
        self.messages = messages
        self.temperature = temperature
        self.stream = stream
    }
}

public enum ChatStreamEvent: Equatable, Sendable {
    case reasoningDelta(String)
    case contentDelta(String)
    case usage(promptTokens: Int, completionTokens: Int)
    case finished(finishReason: String?)
}

/// Converts persisted chat messages and resolved attachment bytes into request
/// messages. Image lookup accepts either UUID keys or attachment/local-asset
/// string keys; this keeps the builder independent of the persistence layer.
public enum MessageContentBuilder {
    public static func build(messages: [ChatMessage]) -> [ChatRequestMessage] {
        build(messages: messages, lookup: [:], imageDetail: nil)
    }

    public static func build<T: Hashable & Sendable>(
        messages: [ChatMessage],
        imageData: [T: Data],
        imageDetail: String? = nil
    ) -> [ChatRequestMessage] {
        build(messages: messages, lookup: anyHashableLookup(imageData), imageDetail: imageDetail)
    }

    public static func build<T: Hashable & Sendable>(
        messages: [ChatMessage],
        resolvedImageData: [T: Data],
        imageDetail: String? = nil
    ) -> [ChatRequestMessage] {
        build(messages: messages, imageData: resolvedImageData, imageDetail: imageDetail)
    }

    public static func build<T: Hashable & Sendable>(
        messages: [ChatMessage],
        imageBytes: [T: Data],
        imageDetail: String? = nil
    ) -> [ChatRequestMessage] {
        build(messages: messages, imageData: imageBytes, imageDetail: imageDetail)
    }

    public static func build<T: Hashable & Sendable>(
        messages: [ChatMessage],
        resolvedImages: [T: Data],
        imageDetail: String? = nil
    ) -> [ChatRequestMessage] {
        build(messages: messages, imageData: resolvedImages, imageDetail: imageDetail)
    }

    private static func anyHashableLookup<T: Hashable>(_ values: [T: Data]) -> [AnyHashable: Data] {
        var lookup: [AnyHashable: Data] = [:]
        for (key, value) in values {
            lookup[AnyHashable(key)] = value
        }
        return lookup
    }

    private static func build(
        messages: [ChatMessage],
        lookup: [AnyHashable: Data],
        imageDetail: String?
    ) -> [ChatRequestMessage] {
        messages.map { message in
            let text = messageText(message)
            var parts: [ChatContentPart] = []
            if !text.isEmpty {
                parts.append(.text(text))
            }

            for attachment in message.attachments where attachment.kind == .image {
                guard let imageData = resolvedData(for: attachment, lookup: lookup),
                      !imageData.isEmpty else { continue }
                let mimeType = attachment.mimeType.lowercased().hasPrefix("image/")
                    ? attachment.mimeType
                    : "image/jpeg"
                let dataURL = "data:\(mimeType);base64,\(imageData.base64EncodedString())"
                parts.append(.imageURL(dataURL: dataURL, detail: imageDetail))
            }

            guard !parts.isEmpty, parts.contains(where: { part in
                if case .imageURL(_, _) = part { return true }
                return false
            }) else {
                return ChatRequestMessage(role: message.role.rawValue, content: text)
            }
            return ChatRequestMessage(role: message.role.rawValue, parts: parts)
        }
    }

    private static func resolvedData(
        for attachment: MessageAttachment,
        lookup: [AnyHashable: Data]
    ) -> Data? {
        lookup[AnyHashable(attachment.id)]
            ?? lookup[AnyHashable(attachment.localAssetID)]
            ?? lookup[AnyHashable(attachment.filename)]
    }

    private static func messageText(_ message: ChatMessage) -> String {
        var sections = [message.content]
        for attachment in message.attachments {
            guard let extracted = attachment.extractedText?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                !extracted.isEmpty else { continue }
            sections.append("[Attachment: \(attachment.filename)]\n\(extracted)")
        }
        return sections.joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
