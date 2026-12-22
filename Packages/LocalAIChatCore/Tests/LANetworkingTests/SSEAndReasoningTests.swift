import Testing
import Foundation
@testable import LANetworking

@Suite("SSE Parser")
struct SSEParserTests {
    @Test("CRLF and LF framing both dispatch events")
    func framing() throws {
        var parser = SSEParser()
        let events = try parser.consume("data: a\r\n\r\ndata: b\n\n")
        #expect(events == [SSEEvent(data: "a"), SSEEvent(data: "b")])
    }

    @Test("Multi-line data joins with newline and keeps event/id fields")
    func multiline() throws {
        var parser = SSEParser()
        let events = try parser.consume("event: patch\nid: 7\ndata: first\ndata: second\n\n")
        #expect(events == [SSEEvent(data: "first\nsecond", event: "patch", id: "7")])
        #expect(events[0].name == "patch")
    }

    @Test("Default event name is message; comment lines are ignored")
    func commentsAndDefaults() throws {
        var parser = SSEParser()
        let events = try parser.consume(": keep-alive\ndata: hello\n\n")
        #expect(events.map(\.name) == ["message"])
        #expect(events[0].data == "hello")
    }

    @Test("Split UTF-8 code points across chunks still decode")
    func splitUTF8() throws {
        var parser = SSEParser()
        let payload = Array("data: café\n\n".utf8)
        // Slice inside the multi-byte "é" (0xC3 0xA9).
        let index = try #require(payload.firstIndex(of: 0xC3))
        var events: [SSEEvent] = []
        events += try parser.consume(Data(payload[..<(index + 1)]))
        #expect(events.isEmpty)
        events += try parser.consume(Data(payload[(index + 1)...]))
        #expect(events == [SSEEvent(data: "café")])
    }

    @Test("CR at chunk end waits for LF instead of splitting the line")
    func splitCRLF() throws {
        var parser = SSEParser()
        #expect(try parser.consume("data: x\r").isEmpty)
        #expect(try parser.consume("\ndata: y\n\n") == [SSEEvent(data: "x"), SSEEvent(data: "y")])
    }

    @Test("[DONE] stops the stream and swallows later data")
    func done() throws {
        var parser = SSEParser()
        let events = try parser.consume("data: [DONE]\n\ndata: ignored\n\n")
        #expect(events == [SSEEvent(data: "[DONE]")])
        #expect(parser.isDone)
        #expect(try parser.consume("data: more\n\n").isEmpty)
    }

    @Test("finish() flushes an unterminated final line and event")
    func finishFlushes() throws {
        var parser = SSEParser()
        #expect(try parser.consume("data: tail").isEmpty)
        #expect(try parser.finish() == [SSEEvent(data: "tail")])
    }

    @Test("BOM on the first line is stripped")
    func bom() throws {
        var parser = SSEParser()
        let events = try parser.consume("\u{FEFF}data: v\n\n")
        #expect(events == [SSEEvent(data: "v")])
    }

    @Test("IDs containing NUL are ignored")
    func nulID() throws {
        var parser = SSEParser()
        let events = try parser.consume("id: bad\u{0}id\ndata: v\n\n")
        #expect(events[0].id == nil)
    }

    @Test("Overlong lines throw lineTooLong")
    func lineTooLong() throws {
        var parser = SSEParser(maxLineLength: 8)
        #expect(throws: SSEParserError.lineTooLong) {
            _ = try parser.consume("data: averylongvalue\n\n")
        }
    }

    @Test("Invalid UTF-8 throws invalidUTF8")
    func invalidUTF8() throws {
        var parser = SSEParser()
        #expect(throws: SSEParserError.invalidUTF8) {
            _ = try parser.consume([0x64, 0x61, 0x74, 0x61, 0x3A, 0xFF, 0x0A, 0x0A])
        }
    }

    @Test("reset() clears buffered state")
    func resetClears() throws {
        var parser = SSEParser()
        _ = try parser.consume("data: partial")
        parser.reset()
        #expect(!parser.isDone)
        #expect(try parser.finish().isEmpty)
        #expect(try parser.consume("data: fresh\n\n") == [SSEEvent(data: "fresh")])
    }
}

@Suite("Reasoning Parser")
struct ReasoningParserTests {
    @Test("reasoning_content deltas are extracted as reasoning")
    func reasoningContent() {
        var parser = ReasoningParser()
        let delta = parser.consume(reasoningContent: "step one ")
        #expect(delta.reasoningText == "step one ")
        #expect(delta.visibleText.isEmpty)
        #expect(parser.isCurrentlyThinking)
        let second = parser.consume(reasoningContent: "step two")
        #expect(second.reasoningText == "step two")
    }

    @Test("reasoning and thinking fields are also supported")
    func otherExplicitFields() {
        var parser = ReasoningParser()
        #expect(parser.consume(reasoning: "r").reasoningText == "r")
        #expect(parser.consume(thinking: "t").reasoningText == "t")
    }

    @Test("Explicit fields take priority over each other")
    func priority() {
        var parser = ReasoningParser()
        let delta = parser.consume(reasoningContent: "best", reasoning: "second", thinking: "third")
        #expect(delta.reasoningText == "best")
    }

    @Test("Dictionary deltas decode explicit reasoning fields")
    func dictionaryDelta() {
        var parser = ReasoningParser()
        let delta = parser.consume(delta: ["reasoning_content": "deep", "content": "answer"])
        #expect(delta.reasoningText == "deep")
        #expect(delta.visibleText == "answer")
    }

    @Test("Inline <think> tags split reasoning from visible content")
    func inlineThinkTags() {
        var parser = ReasoningParser()
        #expect(parser.consume("<think>").isCurrentlyThinking)
        #expect(parser.consume("hidden ").reasoningText == "hidden ")
        let closed = parser.consume("</think>visible")
        #expect(closed.reasoningText.isEmpty)
        #expect(closed.visibleText == "visible")
        #expect(!parser.isCurrentlyThinking)
    }

    @Test("Split <think> tags across chunks are buffered, not leaked")
    func splitTags() {
        var parser = ReasoningParser()
        #expect(parser.consume("<thi").visibleText.isEmpty)
        #expect(parser.consume("nk>").isCurrentlyThinking)
        #expect(parser.consume("</thi").reasoningText.isEmpty)
        #expect(parser.consume("nk>done").visibleText == "done")
    }

    @Test("Nested thinking tags track depth")
    func nestedTags() {
        var parser = ReasoningParser()
        parser.consume("<think>")
        parser.consume("<think>")
        let firstClose = parser.consume("</think>")
        #expect(parser.isCurrentlyThinking)
        let lastClose = parser.consume("</think>out")
        #expect(!parser.isCurrentlyThinking)
        #expect(lastClose.visibleText == "out")
        #expect(firstClose.visibleText.isEmpty)
    }

    @Test("Unknown HTML-like tags are emitted as visible text")
    func unknownTags() {
        var parser = ReasoningParser()
        let delta = parser.consume("<b>bold</b>")
        #expect(delta.visibleText == "<b>bold</b>")
        #expect(delta.reasoningText.isEmpty)
    }

    @Test("finish() closes an open block and discards a partial tag")
    func finishBehavior() {
        var parser = ReasoningParser()
        let consumed = parser.consume("<think>tail")
        #expect(consumed.reasoningText == "tail")
        let finished = parser.finish()
        #expect(finished.reasoningText.isEmpty)
        #expect(!finished.isCurrentlyThinking)

        var other = ReasoningParser()
        other.consume("<th")
        let discarded = other.finish()
        #expect(discarded.visibleText.isEmpty)
        #expect(discarded.reasoningText.isEmpty)
    }

    @Test("reset() returns the parser to content mode")
    func resetBehavior() {
        var parser = ReasoningParser()
        parser.consume("<think>inner")
        parser.reset()
        #expect(!parser.isCurrentlyThinking)
        #expect(parser.consume("plain").visibleText == "plain")
    }
}