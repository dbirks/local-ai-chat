import Foundation

/// A dispatched server-sent event. Data lines are joined with a newline exactly
/// as required by the SSE grammar.
public struct SSEEvent: Equatable, Sendable {
    public var data: String
    public var event: String?
    public var id: String?

    public init(data: String, event: String? = nil, id: String? = nil) {
        self.data = data
        self.event = event
        self.id = id
    }

    /// The SSE event name, using the specification's default when none was set.
    public var name: String { event ?? "message" }
}

public enum SSEParserError: Error, Equatable, Sendable {
    case lineTooLong
    case eventTooLong
    case invalidUTF8
}

/// Incremental, allocation-conscious SSE byte parser.
///
/// Bytes are buffered until a complete line is available. In particular, a
/// UTF-8 code point and a CRLF pair may be split between any two input chunks.
public struct SSEParser: Sendable {
    private let maximumLineLength: Int
    private let maximumEventLength: Int
    private var buffer: [UInt8] = []
    private var dataLines: [String] = []
    private var currentEvent: String?
    private var lastEventID: String?
    private var firstLine = true
    private var finished = false

    public private(set) var isDone = false

    public init(maxLineLength: Int = 65_536, maxEventLength: Int = 1_048_576) {
        self.maximumLineLength = max(1, maxLineLength)
        self.maximumEventLength = max(1, maxEventLength)
    }

    public mutating func consume(_ chunk: Data) throws -> [SSEEvent] {
        try consume(Array(chunk))
    }

    public mutating func consume(_ chunk: String) throws -> [SSEEvent] {
        try consume(Array(chunk.utf8))
    }

    public mutating func consume(_ chunk: [UInt8]) throws -> [SSEEvent] {
        guard !finished else { return [] }
        buffer.append(contentsOf: chunk)
        var events: [SSEEvent] = []

        while !isDone {
            guard let lineEnd = buffer.firstIndex(where: { $0 == 10 || $0 == 13 }) else {
                break
            }

            // A CR at the end of a chunk may be the first half of CRLF. Wait
            // for the next byte instead of emitting two line boundaries.
            if buffer[lineEnd] == 13, lineEnd == buffer.count - 1 {
                break
            }

            if lineEnd > maximumLineLength {
                throw SSEParserError.lineTooLong
            }
            let lineBytes = Array(buffer[..<lineEnd])
            var nextLineStart = lineEnd + 1
            if buffer[lineEnd] == 13,
               nextLineStart < buffer.count,
               buffer[nextLineStart] == 10 {
                nextLineStart += 1
            }
            buffer.removeSubrange(..<nextLineStart)

            guard let line = String(data: Data(lineBytes), encoding: .utf8) else {
                throw SSEParserError.invalidUTF8
            }
            if let event = try consumeLine(line) {
                events.append(event)
            }
        }

        if isDone {
            // The client stops at [DONE]; do not accidentally dispatch events
            // that happened to arrive in the same network chunk.
            buffer.removeAll()
        } else if buffer.count > maximumLineLength {
            throw SSEParserError.lineTooLong
        }
        return events
    }

    /// Flushes an unterminated final line and a final event without a blank
    /// line. This is needed for small self-hosted servers that omit the last
    /// SSE delimiter.
    public mutating func finish() throws -> [SSEEvent] {
        guard !finished else { return [] }
        finished = true
        var events: [SSEEvent] = []

        if !isDone, !buffer.isEmpty {
            let hasTrailingCR = buffer.last == 13
            let lineEnd = hasTrailingCR ? buffer.count - 1 : buffer.count
            if lineEnd > maximumLineLength {
                throw SSEParserError.lineTooLong
            }
            let lineBytes = Array(buffer[..<lineEnd])
            buffer.removeAll()
            guard let line = String(data: Data(lineBytes), encoding: .utf8) else {
                throw SSEParserError.invalidUTF8
            }
            if let event = try consumeLine(line) {
                events.append(event)
            }
        }

        if !isDone, let event = dispatchIfNeeded() {
            events.append(event)
        }
        buffer.removeAll()
        return events
    }

    public mutating func reset() {
        buffer.removeAll()
        dataLines.removeAll()
        currentEvent = nil
        lastEventID = nil
        firstLine = true
        finished = false
        isDone = false
    }

    private mutating func consumeLine(_ originalLine: String) throws -> SSEEvent? {
        var line = originalLine
        if firstLine {
            line = line.hasPrefix("\u{FEFF}") ? String(line.dropFirst()) : line
            firstLine = false
        }

        if line.isEmpty {
            return dispatchIfNeeded()
        }
        if line.hasPrefix(":") {
            return nil
        }

        let colon = line.firstIndex(of: ":")
        let field = colon.map { String(line[..<$0]) } ?? line
        var value = colon.map { String(line[line.index(after: $0)...]) } ?? ""
        if value.hasPrefix(" ") {
            value.removeFirst()
        }

        switch field {
        case "data":
            dataLines.append(value)
            let eventLength = dataLines.reduce(0) { $0 + $1.utf8.count } + max(0, dataLines.count - 1)
            if eventLength > maximumEventLength {
                throw SSEParserError.eventTooLong
            }
        case "event":
            currentEvent = value.isEmpty ? nil : value
        case "id":
            // The HTML event-stream algorithm ignores IDs containing NUL.
            if !value.contains("\0") {
                lastEventID = value
            }
        default:
            // `retry` and extension fields do not affect this one-shot client.
            break
        }
        return nil
    }

    private mutating func dispatchIfNeeded() -> SSEEvent? {
        guard !dataLines.isEmpty else {
            currentEvent = nil
            return nil
        }
        let event = SSEEvent(
            data: dataLines.joined(separator: "\n"),
            event: currentEvent,
            id: lastEventID
        )
        dataLines.removeAll()
        currentEvent = nil
        if event.data.trimmingCharacters(in: .whitespacesAndNewlines) == "[DONE]" {
            isDone = true
        }
        return event
    }
}
