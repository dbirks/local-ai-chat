import Foundation
import LAFeatureState

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Generates concise 3–5 word conversation titles.
///
/// Prefers the on-device Apple Foundation Models runtime (iOS 26+, fully
/// private, zero network). `PrivateCloudComputeLanguageModel` is deliberately
/// never used: chat content must not leave the device. When the model is
/// unavailable, declines, or errors, the generator falls back cleanly to a
/// trimmed first-sentence truncation (max 42 characters), so titling never
/// blocks or fails the chat flow.
public struct LocalTitleGenerator: TitleGenerating, Sendable {
    /// Upper bound for the deterministic fallback title.
    public static let maximumFallbackTitleLength = 42

    /// Title used when there is nothing usable to title from.
    public static let placeholderTitle = "New Chat"

    private static let titleInstructions =
        "You generate chat conversation titles. "
        + "Reply with only 3 to 5 words, no quotes, and no ending punctuation."

    /// Bounds the prompt sent to the on-device model; titles never need more.
    private static let maximumPromptExcerptLength = 1_200

    public init() {}

    public func generateTitle(firstPrompt: String, firstReply: String) async -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26, *) {
            if let title = await onDeviceTitle(firstPrompt: firstPrompt, firstReply: firstReply),
               !title.isEmpty {
                return title
            }
        }
        #endif
        return Self.fallbackTitle(firstPrompt: firstPrompt, firstReply: firstReply)
    }

    // MARK: - On-device Foundation Models (iOS 26+)

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    private func onDeviceTitle(firstPrompt: String, firstReply: String) async -> String? {
        let model = SystemLanguageModel.default
        guard model.isAvailable else { return nil }
        do {
            let session = LanguageModelSession(model: model, instructions: Self.titleInstructions)
            let response = try await session.respond(
                to: Self.onDevicePrompt(firstPrompt: firstPrompt, firstReply: firstReply)
            )
            return Self.sanitizeOnDeviceTitle(response.content)
        } catch {
            // Guardrail declines, context limits, and model failures all
            // degrade to the deterministic fallback; none are surfaced.
            return nil
        }
    }

    private static func onDevicePrompt(firstPrompt: String, firstReply: String) -> String {
        """
        Title this conversation from its first exchange. Reply with 3 to 5 words only.

        User: \(firstPrompt.prefix(maximumPromptExcerptLength))
        Assistant: \(firstReply.prefix(maximumPromptExcerptLength))
        """
    }

    /// Strips quotes, wrapping whitespace, and trailing punctuation that
    /// models sometimes add, and caps unusually long replies.
    private static func sanitizeOnDeviceTitle(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        value = value.replacingOccurrences(of: "\"", with: "")
        value = value.components(separatedBy: .newlines).joined(separator: " ")
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = value.last, ".!?,:;".contains(last) {
            value = String(value.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if value.count > 64 {
            value = String(value.prefix(64)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value
    }
    #endif

    // MARK: - Deterministic fallback

    /// First-sentence truncation used when Foundation Models is unavailable
    /// on-device. Never throws and never returns an empty title.
    static func fallbackTitle(firstPrompt: String, firstReply: String) -> String {
        let trimmedPrompt = firstPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = trimmedPrompt.isEmpty ? firstReply : firstPrompt
        guard let sentence = firstSentence(of: source) else { return placeholderTitle }
        return sentence
    }

    /// Returns the first sentence of `text`, truncated to the maximum title
    /// length with a preference for a word boundary.
    static func firstSentence(of text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let firstLine = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        guard !firstLine.isEmpty else { return nil }

        // Cut just past the first `.`, `!`, or `?` that ends a sentence.
        var cut = firstLine.endIndex
        var index = firstLine.startIndex
        while index < firstLine.endIndex {
            let character = firstLine[index]
            if ".!?".contains(character) {
                let next = firstLine.index(after: index)
                if next == firstLine.endIndex || firstLine[next].isWhitespace {
                    cut = next
                    break
                }
            }
            index = firstLine.index(after: index)
        }

        var sentence = String(firstLine[..<cut]).trimmingCharacters(in: .whitespaces)
        if sentence.count > maximumFallbackTitleLength {
            let prefix = String(sentence.prefix(maximumFallbackTitleLength))
            if let lastSpace = prefix.lastIndex(of: " "), lastSpace > prefix.startIndex {
                sentence = String(prefix[..<lastSpace])
            } else {
                sentence = prefix
            }
        }
        return sentence.isEmpty ? nil : sentence
    }
}
