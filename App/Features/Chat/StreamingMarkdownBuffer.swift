import Foundation

/// A small, append-oriented Markdown partitioner used by the chat timeline.
///
/// Complete blocks are kept separate from the block currently being streamed.
/// Block IDs are based on their position in the append-only document, so a
/// finalized block keeps its identity when the tail grows. The renderer receives
/// a copy with any open code fence closed; the source string is never changed.
public struct StreamingMarkdownBuffer: Equatable, Sendable {
    public enum BlockKind: String, Equatable, Sendable {
        case text
        case code
    }

    public struct Block: Identifiable, Equatable, Sendable {
        public let id: String
        public let kind: BlockKind
        public let markdown: String
        public let language: String?
        public let code: String?
        public let isStreaming: Bool

        public init(
            id: String,
            kind: BlockKind,
            markdown: String,
            language: String? = nil,
            code: String? = nil,
            isStreaming: Bool = false
        ) {
            self.id = id
            self.kind = kind
            self.markdown = markdown
            self.language = language
            self.code = code
            self.isStreaming = isStreaming
        }

        public var isCode: Bool { kind == .code }

        /// Markdown suitable for a parser, including a synthetic closing fence
        /// when this block is still streaming inside a code fence.
        public var renderMarkdown: String {
            guard kind == .code else { return markdown }
            return StreamingMarkdownBuffer.closeUnclosedFences(markdown)
        }
    }

    public private(set) var finalizedBlocks: [Block] = []
    public private(set) var tailBlock: Block?
    public private(set) var sourceMarkdown = ""
    public private(set) var isStreaming = false

    public init(markdown: String = "", isStreaming: Bool = false) {
        self.sourceMarkdown = markdown
        self.isStreaming = isStreaming
        self.finalizedBlocks = []
        self.tailBlock = nil
        rebuild()
    }

    /// Replaces the document snapshot. Callers should append deltas to the
    /// existing source rather than rebuilding unchanged finalized blocks.
    public mutating func update(markdown: String, isStreaming: Bool) {
        sourceMarkdown = markdown
        self.isStreaming = isStreaming
        rebuild()
    }

    /// Convenience for stream consumers that already have deltas.
    public mutating func append(_ delta: String, isStreaming: Bool = true) {
        update(markdown: sourceMarkdown + delta, isStreaming: isStreaming)
    }

    public var finalized: [Block] { finalizedBlocks }
    public var tail: Block? { tailBlock }
    public var blocks: [Block] {
        guard let tailBlock else { return finalizedBlocks }
        return finalizedBlocks + [tailBlock]
    }
    public var tailMarkdown: String { tailBlock?.markdown ?? "" }
    public var renderTailMarkdown: String { tailBlock?.renderMarkdown ?? "" }
    public var renderMarkdown: String { Self.closeUnclosedFences(sourceMarkdown) }

    /// Returns a parse-safe render copy without mutating the original markdown.
    public static func closeUnclosedFences(_ markdown: String) -> String {
        let normalized = Self.normalized(markdown)
        var activeFence: FenceMarker?

        for line in normalized.components(separatedBy: "\n") {
            if let active = activeFence {
                if Self.isClosingFence(line, matching: active) {
                    activeFence = nil
                }
            } else if let marker = Self.fenceMarker(in: line) {
                activeFence = marker
            }
        }

        guard let active = activeFence else { return normalized }
        var renderCopy = normalized
        if !renderCopy.hasSuffix("\n") { renderCopy += "\n" }
        renderCopy += String(repeating: String(active.character), count: active.length)
        return renderCopy
    }

    // MARK: - Partitioning

    private mutating func rebuild() {
        var finalized: [Block] = []
        var tail: Block?
        var textLines: [String] = []
        var activeFence: FenceMarker?
        var codeLines: [String] = []
        var codeOpeningLine = ""
        var codeLanguage: String?

        for line in Self.normalized(sourceMarkdown).components(separatedBy: "\n") {
            if let active = activeFence {
                if Self.isClosingFence(line, matching: active) {
                    finalized.append(
                        Self.makeCodeBlock(
                            id: "markdown-block-\(finalized.count)",
                            language: codeLanguage,
                            openingLine: codeOpeningLine,
                            codeLines: codeLines,
                            closingLine: line,
                            isStreaming: false
                        )
                    )
                    activeFence = nil
                    codeLines = []
                    codeOpeningLine = ""
                    codeLanguage = nil
                } else {
                    codeLines.append(line)
                }
                continue
            }

            if let marker = Self.fenceMarker(in: line) {
                if !textLines.isEmpty {
                    finalized.append(
                        Self.makeTextBlock(
                            id: "markdown-block-\(finalized.count)",
                            lines: textLines,
                            isStreaming: false
                        )
                    )
                    textLines = []
                }
                activeFence = marker
                codeOpeningLine = line
                codeLanguage = Self.language(from: marker.info)
                codeLines = []
                continue
            }

            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !textLines.isEmpty {
                    finalized.append(
                        Self.makeTextBlock(
                            id: "markdown-block-\(finalized.count)",
                            lines: textLines,
                            isStreaming: false
                        )
                    )
                    textLines = []
                }
            } else {
                textLines.append(line)
            }
        }

        if activeFence != nil {
            let block = Self.makeCodeBlock(
                id: "markdown-block-\(finalized.count)",
                language: codeLanguage,
                openingLine: codeOpeningLine,
                codeLines: codeLines,
                closingLine: nil,
                isStreaming: isStreaming
            )
            if isStreaming {
                tail = block
            } else {
                finalized.append(block)
            }
        } else if !textLines.isEmpty {
            let block = Self.makeTextBlock(
                id: "markdown-block-\(finalized.count)",
                lines: textLines,
                isStreaming: isStreaming
            )
            if isStreaming {
                tail = block
            } else {
                finalized.append(block)
            }
        }

        finalizedBlocks = finalized
        tailBlock = tail
    }

    private static func makeTextBlock(
        id: String,
        lines: [String],
        isStreaming: Bool
    ) -> Block {
        Block(
            id: id,
            kind: .text,
            markdown: lines.joined(separator: "\n"),
            isStreaming: isStreaming
        )
    }

    private static func makeCodeBlock(
        id: String,
        language: String?,
        openingLine: String,
        codeLines: [String],
        closingLine: String?,
        isStreaming: Bool
    ) -> Block {
        var sourceLines = [openingLine] + codeLines
        if let closingLine { sourceLines.append(closingLine) }
        return Block(
            id: id,
            kind: .code,
            markdown: sourceLines.joined(separator: "\n"),
            language: language,
            code: codeLines.joined(separator: "\n"),
            isStreaming: isStreaming
        )
    }

    private static func normalized(_ markdown: String) -> String {
        markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    private static func fenceMarker(in line: String) -> FenceMarker? {
        let leading = line.prefix { $0 == " " || $0 == "\t" }
        guard leading.count <= 3 else { return nil }
        let remainder = line.dropFirst(leading.count)
        guard let marker = remainder.first, marker == "`" || marker == "~" else {
            return nil
        }
        let length = remainder.prefix { $0 == marker }.count
        guard length >= 3 else { return nil }
        let info = remainder
            .dropFirst(length)
            .trimmingCharacters(in: .whitespaces)
        return FenceMarker(character: marker, length: length, info: info)
    }

    private static func isClosingFence(_ line: String, matching active: FenceMarker) -> Bool {
        guard let marker = fenceMarker(in: line),
              marker.character == active.character,
              marker.length >= active.length,
              marker.info.isEmpty else {
            return false
        }
        return true
    }

    private static func language(from info: String) -> String? {
        guard let first = info.split(whereSeparator: { $0.isWhitespace }).first else {
            return nil
        }
        return String(first)
    }
}

private struct FenceMarker: Equatable {
    let character: Character
    let length: Int
    let info: String
}
