import Foundation
import LACModels

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum RealtimeClientError: Error, Equatable, Sendable {
    case invalidURL
    case unsupportedPlatform
    case sessionNotReady
    case invalidPCM16
    case transportFailed(String)
}

/// Actor-owned realtime session state machine. A transport is supplied by the
/// caller for tests; `connect` creates the native URLSession transport on Apple
/// platforms.
public actor RealtimeClient {
    public let events: AsyncStream<RealtimeEvent>

    private let eventContinuation: AsyncStream<RealtimeEvent>.Continuation
    private let transport: any WebSocketTransport
    private let modelID: String
    private let voice: String
    private var profile: RealtimeProtocolProfile

    private var started = false
    private var closed = false
    private var didFinish = false
    private var sessionCreated = false
    private var sessionUpdateSent = false
    private var sessionReady = false
    private var fallbackAttempted = false
    private var receiveTask: Task<Void, Never>?

    public init(
        transport: any WebSocketTransport,
        modelID: String,
        voice: String = "alloy",
        profile: RealtimeProtocolProfile = .ga
    ) {
        var continuation: AsyncStream<RealtimeEvent>.Continuation!
        let stream = AsyncStream<RealtimeEvent>(bufferingPolicy: .unbounded) { continuation = $0 }
        self.events = stream
        self.eventContinuation = continuation
        self.transport = transport
        self.modelID = modelID
        self.voice = voice
        self.profile = profile
    }

    /// Builds the realtime endpoint without contacting the network.
    public static func realtimeURL(host: String, modelID: String) -> URL? {
        let input = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }

        var components: URLComponents?
        if input.contains("://") {
            guard let parsed = URLComponents(string: input) else { return nil }
            components = parsed
        } else {
            // A bare IPv6 literal needs brackets when it is used as an
            // authority. A single colon is instead the usual host:port form.
            let firstSlash = input.firstIndex(of: "/") ?? input.endIndex
            let authority = String(input[..<firstSlash])
            let remainder = String(input[firstSlash...])
            let colonCount = authority.reduce(into: 0) { $0 += $1 == ":" ? 1 : 0 }
            let bracketedAuthority = colonCount > 1 && !authority.hasPrefix("[")
                ? "[\(authority)]"
                : authority
            guard let parsed = URLComponents(string: "wss://\(bracketedAuthority)\(remainder)") else {
                return nil
            }
            components = parsed
        }

        guard var result = components else { return nil }
        switch result.scheme?.lowercased() {
        case "https":
            result.scheme = "wss"
        case "http":
            result.scheme = "ws"
        case "ws", "wss":
            result.scheme = result.scheme?.lowercased()
        default:
            return nil
        }

        var path = result.path
        if path.hasSuffix("/") && path.count > 1 { path.removeLast() }
        if path.hasSuffix("/v1/realtime") {
            result.path = path
        } else if path.hasSuffix("/v1") {
            result.path = path + "/realtime"
        } else {
            result.path = "/v1/realtime"
        }

        var query = result.queryItems ?? []
        query.removeAll { $0.name == "model" }
        query.append(URLQueryItem(name: "model", value: modelID))
        result.queryItems = query
        return result.url
    }

    /// Header construction is separate from the socket so tests can verify that
    /// GA does not accidentally send the legacy beta header.
    public static func requestHeaders(
        apiKey: String? = nil,
        customHeaders: [HTTPHeaderPair] = [],
        profile: RealtimeProtocolProfile = .ga
    ) -> [String: String] {
        var values: [(name: String, value: String)] = []
        if let apiKey, !apiKey.isEmpty {
            values.append(("Authorization", "Bearer \(apiKey)"))
        }
        if profile == .legacyBeta {
            values.append(("OpenAI-Beta", "realtime=v1"))
        }
        for pair in customHeaders {
            values.removeAll { $0.name.caseInsensitiveCompare(pair.name) == .orderedSame }
            values.append((pair.name, pair.value))
        }
        var result: [String: String] = [:]
        for value in values { result[value.name] = value.value }
        return result
    }

    /// Starts receiving after an injected transport has completed its socket
    /// handshake. The connected event is emitted before the receive loop starts.
    public func start() async {
        guard !started, !closed else { return }
        started = true
        eventContinuation.yield(.connected)
        receiveTask = Task { [transport] in
            await self.receiveLoop(transport: transport)
        }
    }

    public func isSessionReady() async -> Bool {
        sessionReady
    }

    public func currentProfile() async -> RealtimeProtocolProfile {
        profile
    }

    /// Audio is deliberately gated on `session.updated`, not merely on the
    /// socket or `session.created` event.
    public func appendAudio(pcm16Data: Data) async throws {
        guard started, !closed, sessionReady else {
            eventContinuation.yield(.error("Realtime session is not ready"))
            throw RealtimeClientError.sessionNotReady
        }
        guard RealtimeMessages.isPCM16SampleAligned(pcm16Data) else {
            eventContinuation.yield(.error("PCM16 audio must contain complete samples"))
            throw RealtimeClientError.invalidPCM16
        }
        let json = try RealtimeMessages.appendAudioJSON(pcm16Data: pcm16Data)
        do {
            try await transport.send(.text(json))
        } catch {
            eventContinuation.yield(.error(transportErrorMessage(error)))
            throw error
        }
    }

    /// Sends cancellation immediately; audio playback flushing remains the
    /// audio layer's responsibility when it receives `userSpeechStarted`.
    public func cancelResponse() async {
        guard started, !closed else { return }
        do {
            try await transport.send(.text(RealtimeMessages.cancelResponseJSON()))
        } catch {
            eventContinuation.yield(.error(transportErrorMessage(error)))
        }
    }

    public func close() async {
        guard !closed else {
            finishDisconnected()
            return
        }
        closed = true
        sessionReady = false
        receiveTask?.cancel()
        receiveTask = nil
        await transport.close()
        finishDisconnected()
    }

    // MARK: - Receiving and protocol negotiation

    private func receiveLoop(transport: any WebSocketTransport) async {
        while !closed {
            do {
                let message = try await transport.receive()
                if closed { break }
                try await handle(message)
            } catch is CancellationError {
                break
            } catch {
                if !closed { eventContinuation.yield(.error(transportErrorMessage(error))) }
                break
            }
        }
        if !closed { await transport.close() }
        finishDisconnected()
    }

    private func handle(_ message: WebSocketMessage) async throws {
        switch message {
        case .data(let data):
            // Native servers may use binary WebSocket frames for PCM output.
            eventContinuation.yield(.assistantAudioDelta(data))
            return
        case .text:
            break
        }

        guard case .text(let text) = message else { return }
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            eventContinuation.yield(.error("Invalid realtime JSON message"))
            return
        }
        guard let type = object["type"] as? String else {
            if object["error"] != nil { try await handleServerError(object) }
            return
        }

        switch type {
        case "session.created":
            try await handleSessionCreated(object)
        case "session.updated":
            guard sessionCreated, sessionUpdateSent, !sessionReady else { return }
            sessionReady = true
            eventContinuation.yield(.sessionReady)
        case "error":
            try await handleServerError(object)
        case "input_audio_buffer.speech_started":
            eventContinuation.yield(.userSpeechStarted)
            await cancelResponse()
        case "conversation.item.input_audio_transcription.delta",
             "response.input_audio_transcript.delta":
            if let delta = object["delta"] as? String {
                eventContinuation.yield(.userTranscriptDelta(delta))
            }
        case "response.output_audio_transcript.delta", "response.audio_transcript.delta":
            if let delta = object["delta"] as? String {
                eventContinuation.yield(.assistantTranscriptDelta(delta))
            }
        case "response.output_audio.delta", "response.audio.delta":
            guard let data = audioDelta(from: object) else {
                eventContinuation.yield(.error("Invalid realtime audio delta"))
                return
            }
            eventContinuation.yield(.assistantAudioDelta(data))
        case "response.done":
            eventContinuation.yield(.responseCompleted)
        default:
            break
        }
    }

    private func handleSessionCreated(_ object: [String: Any]) async throws {
        sessionCreated = true
        if profile == .ga { profile = detectedProfile(in: object) }
        try await sendSessionUpdate()
    }

    private func detectedProfile(in object: [String: Any]) -> RealtimeProtocolProfile {
        guard let session = object["session"] as? [String: Any], session["audio"] == nil else {
            return .ga
        }
        // Some beta servers include a top-level voice as well as the legacy
        // audio format fields. Any of those fields is a stronger signal than
        // the client's initial GA preference.
        if session["input_audio_format"] != nil ||
            session["output_audio_format"] != nil || session["voice"] != nil {
            return .legacyBeta
        }
        return .ga
    }

    private func sendSessionUpdate() async throws {
        let json = try RealtimeMessages.sessionUpdateJSON(profile: profile, voice: voice)
        try await transport.send(.text(json))
        sessionUpdateSent = true
    }

    private func handleServerError(_ object: [String: Any]) async throws {
        // A GA update can be rejected by an older gateway. Retry once with the
        // complete legacy shape; never send both shapes in the same update.
        if !sessionReady, sessionUpdateSent, profile == .ga, !fallbackAttempted {
            fallbackAttempted = true
            profile = .legacyBeta
            try await sendSessionUpdate()
            return
        }
        eventContinuation.yield(.error(serverErrorMessage(object)))
    }

    private func audioDelta(from object: [String: Any]) -> Data? {
        if let encoded = object["delta"] as? String {
            return Data(base64Encoded: encoded)
        }
        if let delta = object["delta"] as? [String: Any],
           let encoded = delta["audio"] as? String ?? delta["data"] as? String {
            return Data(base64Encoded: encoded)
        }
        return nil
    }

    private func serverErrorMessage(_ object: [String: Any]) -> String {
        if let error = object["error"] as? [String: Any], let message = error["message"] as? String {
            return message
        }
        if let message = object["error"] as? String { return message }
        return object["message"] as? String ?? "Realtime server error"
    }

    private func transportErrorMessage(_ error: Error) -> String {
        if let realtimeError = error as? RealtimeClientError {
            if case .transportFailed(let message) = realtimeError { return message }
        }
        // Do not stringify URLRequest/URLSession errors: they can contain
        // authorization or custom header values.
        return "Realtime WebSocket transport failed"
    }

    private func finishDisconnected() {
        guard !didFinish else { return }
        didFinish = true
        closed = true
        sessionReady = false
        eventContinuation.yield(.disconnected)
        eventContinuation.finish()
    }

    // MARK: - Native transport construction

    #if canImport(Darwin)
    public static func connect(
        host: String,
        modelID: String,
        voice: String = "alloy",
        apiKey: String? = nil,
        customHeaders: [HTTPHeaderPair] = [],
        profile: RealtimeProtocolProfile = .ga,
        session: URLSession? = nil
    ) async throws -> RealtimeClient {
        guard let url = realtimeURL(host: host, modelID: modelID) else {
            throw RealtimeClientError.invalidURL
        }
        try ATSGuard.validateTransportSecurity(for: url)
        var request = URLRequest(url: url)
        for (name, value) in requestHeaders(
            apiKey: apiKey,
            customHeaders: customHeaders,
            profile: profile
        ) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let transport = URLSessionWebSocketTransport(session: session ?? .shared, request: request)
        let client = RealtimeClient(transport: transport, modelID: modelID, voice: voice, profile: profile)
        await client.start()
        return client
    }
    #else
    public static func connect(
        host: String,
        modelID: String,
        voice: String = "alloy",
        apiKey: String? = nil,
        customHeaders: [HTTPHeaderPair] = [],
        profile: RealtimeProtocolProfile = .ga
    ) async throws -> RealtimeClient {
        throw RealtimeClientError.unsupportedPlatform
    }
    #endif
}

#if canImport(Darwin)
private final class URLSessionWebSocketTransport: WebSocketTransport, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    init(session: URLSession, request: URLRequest) {
        self.task = session.webSocketTask(with: request)
    }

    func send(_ message: WebSocketMessage) async throws {
        switch message {
        case .text(let text):
            try await task.send(.string(text))
        case .data(let data):
            try await task.send(.data(data))
        }
    }

    func receive() async throws -> WebSocketMessage {
        let message = try await task.receive()
        switch message {
        case .string(let text):
            return .text(text)
        case .data(let data):
            return .data(data)
        @unknown default:
            throw RealtimeClientError.transportFailed("Unsupported WebSocket message")
        }
    }

    func close() async {
        task.cancel(with: .normalClosure, reason: nil)
    }
}
#endif
