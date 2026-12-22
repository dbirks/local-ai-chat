import Foundation

public struct ReasoningDelta: Equatable, Sendable {
    public var reasoningText: String
    public var visibleText: String
    public var isCurrentlyThinking: Bool

    public init(
        reasoningText: String = "",
        visibleText: String = "",
        isCurrentlyThinking: Bool = false
    ) {
        self.reasoningText = reasoningText
        self.visibleText = visibleText
        self.isCurrentlyThinking = isCurrentlyThinking
    }
}

/// Extracts reasoning from the several OpenAI-compatible delta spellings and
/// from inline thinking tags. The parser is deliberately independent of JSON
/// so it can also be used with already-decoded provider payloads.
public struct ReasoningParser: Sendable {
    private enum Mode: Sendable {
        case content
        case thinking
    }

    private enum InlineTag: Sendable {
        case open
        case close
    }

    private var mode: Mode = .content
    private var pending = ""
    private var thinkingDepth = 0
    private var explicitReasoningActive = false

    public init() {}

    public var isCurrentlyThinking: Bool {
        mode == .thinking || explicitReasoningActive
    }

    /// Consumes a decoded `delta` dictionary. Explicit reasoning fields are
    /// considered in the backend priority order before inline content tags.
    public mutating func consume(delta: [String: Any]) -> ReasoningDelta {
        let reasoningContent = Self.explicitText(delta["reasoning_content"])
        let reasoning = Self.explicitText(delta["reasoning"])
        let thinking = Self.explicitText(delta["thinking"])
        let content = Self.stringValue(delta["content"])
        return consume(
            reasoningContent: reasoningContent,
            reasoning: reasoning,
            thinking: thinking,
            content: content
        )
    }

    public mutating func consume(_ delta: [String: Any]) -> ReasoningDelta {
        consume(delta: delta)
    }

    /// Convenience for inline-only callers.
    public mutating func consume(_ content: String) -> ReasoningDelta {
        consume(content: content)
    }

    public mutating func consumeInline(_ content: String) -> ReasoningDelta {
        consume(content: content)
    }

    /// Labeled entry point for callers that do not have a dictionary. The
    /// argument order follows the provider priority chain; all arguments are
    /// optional so `consume(content:)` and reasoning-only calls are concise.
    public mutating func consume(
        reasoningContent: String? = nil,
        reasoning: String? = nil,
        thinking: String? = nil,
        content: String? = nil
    ) -> ReasoningDelta {
        var reasoningText = ""
        var visibleText = ""
        let explicit = [reasoningContent, reasoning, thinking]
            .compactMap { $0 }
            .first { !$0.isEmpty }

        if let explicit {
            // A provider that uses an explicit field should not also have its
            // content interpreted using a different, inline reasoning grammar.
            resetInline()
            reasoningText.append(explicit)
            explicitReasoningActive = true
        }

        if let content, !content.isEmpty {
            explicitReasoningActive = false
            let inline = consumeInlineContent(content)
            reasoningText.append(inline.reasoningText)
            visibleText.append(inline.visibleText)
        }

        return ReasoningDelta(
            reasoningText: reasoningText,
            visibleText: visibleText,
            isCurrentlyThinking: isCurrentlyThinking
        )
    }

    /// Closes any open inline reasoning block. A possible partial tag at EOF is
    /// discarded rather than leaking a fragment into the visible answer.
    public mutating func finish() -> ReasoningDelta {
        var reasoningText = ""
        var visibleText = ""
        if !pending.isEmpty {
            if !Self.isPossibleTagPrefix(pending) {
                emit(pending, reasoning: &reasoningText, visible: &visibleText)
            }
            pending = ""
        }
        mode = .content
        thinkingDepth = 0
        explicitReasoningActive = false
        return ReasoningDelta(
            reasoningText: reasoningText,
            visibleText: visibleText,
            isCurrentlyThinking: false
        )
    }

    public mutating func reset() {
        resetInline()
        explicitReasoningActive = false
    }

    private mutating func resetInline() {
        mode = .content
        pending = ""
        thinkingDepth = 0
    }

    private mutating func consumeInlineContent(_ input: String) -> ReasoningDelta {
        pending += input
        var reasoningText = ""
        var visibleText = ""

        while !pending.isEmpty {
            guard let lessThan = pending.firstIndex(of: "<") else {
                emit(pending, reasoning: &reasoningText, visible: &visibleText)
                pending = ""
                break
            }

            if lessThan > pending.startIndex {
                emit(
                    String(pending[..<lessThan]),
                    reasoning: &reasoningText,
                    visible: &visibleText
                )
                pending = String(pending[lessThan...])
            }

            guard let greaterThan = pending.firstIndex(of: ">") else {
                // Keep only a suffix that can still become a recognized tag.
                // Everything else is literal text and is safe to emit now.
                if Self.isPossibleTagPrefix(pending) {
                    break
                }
                emit(pending, reasoning: &reasoningText, visible: &visibleText)
                pending = ""
                break
            }

            let tag = String(pending[...greaterThan])
            pending = String(pending[pending.index(after: greaterThan)...])
            if let kind = Self.inlineTag(tag) {
                transition(to: kind)
            } else {
                // Unknown HTML-like text is not a reasoning directive.
                emit(tag, reasoning: &reasoningText, visible: &visibleText)
            }
        }

        return ReasoningDelta(
            reasoningText: reasoningText,
            visibleText: visibleText,
            isCurrentlyThinking: isCurrentlyThinking
        )
    }

    private mutating func transition(to tag: InlineTag) {
        switch tag {
        case .open:
            if mode == .content {
                mode = .thinking
                thinkingDepth = 1
            } else {
                thinkingDepth += 1
            }
        case .close:
            guard mode == .thinking, thinkingDepth > 0 else { return }
            thinkingDepth -= 1
            if thinkingDepth == 0 {
                mode = .content
            }
        }
    }

    private func emit(
        _ text: String,
        reasoning: inout String,
        visible: inout String
    ) {
        guard !text.isEmpty else { return }
        if mode == .thinking {
            reasoning.append(text)
        } else {
            visible.append(text)
        }
    }

    private static let openingTags = ["<think>", "<thinking>", "<reasoning>"]
    private static let closingTags = ["</think>", "</thinking>", "</reasoning>"]
    private static let allTags = openingTags + closingTags

    private static func inlineTag(_ tag: String) -> InlineTag? {
        let lowercase = tag.lowercased()
        if openingTags.contains(lowercase) { return .open }
        if closingTags.contains(lowercase) { return .close }
        return nil
    }

    private static func isPossibleTagPrefix(_ value: String) -> Bool {
        let lowercase = value.lowercased()
        return allTags.contains { $0.hasPrefix(lowercase) }
    }

    private static func explicitText(_ value: Any?) -> String? {
        guard let value else { return nil }
        if let string = value as? String, !string.isEmpty {
            return string
        }
        if let object = value as? [String: Any] {
            for key in ["text", "content"] {
                if let string = object[key] as? String, !string.isEmpty {
                    return string
                }
            }
        }
        return nil
    }

    private static func stringValue(_ value: Any?) -> String? {
        guard let value else { return nil }
        if let string = value as? String { return string }
        if let object = value as? [String: Any] {
            for key in ["text", "content"] {
                if let string = object[key] as? String { return string }
            }
        }
        return nil
    }
}
