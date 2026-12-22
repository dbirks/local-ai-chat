import Testing
import Foundation
import LACModels
@testable import LANetworking

// MARK: - Mock WebSocket transport
final class MockWebSocketTransport: WebSocketTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var incoming: [WebSocketMessage] = []
    private var outgoing: [WebSocketMessage] = []
    private var delivered = 0
    private var closed = false
    func enqueue(_ messages: WebSocketMessage...) {
        lock.lock(); incoming.append(contentsOf: messages); lock.unlock()
    }
    var deliveredCount: Int { lock.lock(); defer { lock.unlock() }; return delivered }
    var outgoingTexts: [String] {
        lock.lock(); defer { lock.unlock() }
        return outgoing.compactMap { if case .text(let text) = $0 { text } else { nil } }
    }
    func send(_ message: WebSocketMessage) async throws {
        lock.withLock { outgoing.append(message) }
    }
    func receive() async throws -> WebSocketMessage {
        let deadline = ContinuousClock.now + .milliseconds(500)
        while ContinuousClock.now < deadline {
            let (message, isClosed): (WebSocketMessage?, Bool) = lock.withLock {
                let msg = incoming.isEmpty ? nil : incoming.removeFirst()
                if msg != nil { delivered += 1 }
                return (msg, closed)
            }
            if let message { return message }
            if isClosed { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw CancellationError()
    }
    func close() async { lock.withLock { closed = true } }
}
private func waitUntil(_ condition: () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(2)
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}
private let sessionCreated = #"{"type":"session.created"}"#
private let sessionUpdated = #"{"type":"session.updated"}"#

// MARK: - Handshake, GA vs legacy decoding, audio deltas

@Test func gaHandshakeAudioAndCompletionEvents() async throws {
    let transport = MockWebSocketTransport()
    let pcm = Data([0x01, 0x02, 0x03, 0x04])
    let delta = "{\"type\":\"response.output_audio.delta\",\"delta\":\"\(pcm.base64EncodedString())\"}"
    transport.enqueue(.text(sessionCreated), .text(sessionUpdated), .text(delta),
                      .text(#"{"type":"response.done"}"#))
    let client = RealtimeClient(transport: transport, modelID: "gpt-realtime")
    await client.start()
    #expect(await waitUntil { await transport.outgoingTexts.count >= 1 })
    let update = await transport.outgoingTexts.first!
    #expect(update.contains("session.update"))
    #expect(update.contains("audio/pcm") || update.contains(#"audio\/pcm"#), "GA profile must use the nested audio object")
    #expect(await waitUntil { await client.isSessionReady() })
    try await client.appendAudio(pcm16Data: pcm)
    #expect(await waitUntil { await transport.outgoingTexts.count >= 2 })
    let append = await transport.outgoingTexts[1]
    #expect(append.contains("input_audio_buffer.append"))
    #expect(append.contains(pcm.base64EncodedString()))
    // Drain every queued message; the mock idles out and the stream finishes.
    #expect(await waitUntil { await transport.deliveredCount >= 4 })
    var events: [RealtimeEvent] = []
    for await event in await client.events { events.append(event) }
    #expect(events == [.connected, .sessionReady, .assistantAudioDelta(pcm),
                       .responseCompleted, .disconnected])
}

@Test func legacyEventNamesAndBinaryFramesDecodeToSameEvents() async throws {
    let transport = MockWebSocketTransport()
    let pcm = Data([0xFF, 0xFE])
    transport.enqueue(.text(sessionCreated), .text(sessionUpdated), .data(pcm),
                      .text("{\"type\":\"response.audio.delta\",\"delta\":\"\(pcm.base64EncodedString())\"}"),
                      .text(#"{"type":"response.audio_transcript.delta","delta":"hello"}"#),
                      .text(#"{"type":"error","error":{"message":"boom"}}"#))
    let client = RealtimeClient(transport: transport, modelID: "m")
    await client.start()
    #expect(await waitUntil { await transport.deliveredCount >= 6 })
    var events: [RealtimeEvent] = []
    for await event in await client.events { events.append(event) }
    #expect(events.filter { $0 == .assistantAudioDelta(pcm) }.count == 2,
            "binary frames and legacy JSON deltas both become audio deltas")
    #expect(events.contains(.assistantTranscriptDelta("hello")))
    #expect(events.contains(.error("boom")))
}

// MARK: - Profile negotiation

@Test func legacySessionCreatedSwitchesProfileAndUpdateShape() async throws {
    let transport = MockWebSocketTransport()
    transport.enqueue(.text(#"{"type":"session.created","session":{"input_audio_format":"pcm16"}}"#))
    let client = RealtimeClient(transport: transport, modelID: "m", profile: .ga)
    await client.start()
    #expect(await waitUntil { await transport.outgoingTexts.count >= 1 })
    #expect(await client.currentProfile() == .legacyBeta)
    #expect(await transport.outgoingTexts.first!.contains("input_audio_format"))
}

@Test func rejectedGAUpdateFallsBackToLegacyOnce() async throws {
    let transport = MockWebSocketTransport()
    transport.enqueue(.text(sessionCreated),
                      .text(#"{"type":"error","error":{"message":"unsupported"}}"#))
    let client = RealtimeClient(transport: transport, modelID: "m", profile: .ga)
    await client.start()
    #expect(await waitUntil { await transport.outgoingTexts.count >= 2 })
    #expect(await client.currentProfile() == .legacyBeta)
    #expect(await transport.outgoingTexts[1].contains("input_audio_format"))
    #expect(await waitUntil { await transport.deliveredCount >= 2 })
    var events: [RealtimeEvent] = []
    for await event in await client.events { events.append(event) }
    #expect(!events.contains(.error("unsupported")),
            "the fallback retry must not surface the first error")
}

@Test func cancelResponseSendsExactWireMessage() async throws {
    let transport = MockWebSocketTransport()
    let client = RealtimeClient(transport: transport, modelID: "m")
    await client.start()
    await client.cancelResponse()
    #expect(await waitUntil { await transport.outgoingTexts.count >= 1 })
    #expect(await transport.outgoingTexts.first == #"{"type":"response.cancel"}"#)
    await client.close()
}

@Test func speechStartedEmitsEventAndCancelsResponse() async throws {
    let transport = MockWebSocketTransport()
    transport.enqueue(.text(sessionCreated), .text(sessionUpdated), .text(#"{"type":"input_audio_buffer.speech_started"}"#))
    let client = RealtimeClient(transport: transport, modelID: "m")
    await client.start()
    // The auto-cancel send proves speech_started was fully handled.
    #expect(await waitUntil { await transport.outgoingTexts.count >= 2 })
    await client.close()
    var events: [RealtimeEvent] = []
    for await event in await client.events { events.append(event) }
    #expect(events.contains(.userSpeechStarted))
    #expect(await transport.outgoingTexts.contains(#"{"type":"response.cancel"}"#))
}

@Test func appendAudioRejectsUnreadyOrMisalignedData() async throws {
    let transport = MockWebSocketTransport()
    let client = RealtimeClient(transport: transport, modelID: "m")
    await client.start()
    await #expect(throws: RealtimeClientError.sessionNotReady) {
        try await client.appendAudio(pcm16Data: Data([0x01]))
    }
    transport.enqueue(.text(sessionCreated), .text(sessionUpdated))
    #expect(await waitUntil { await client.isSessionReady() })
    await #expect(throws: RealtimeClientError.invalidPCM16) {
        try await client.appendAudio(pcm16Data: Data([0x01, 0x02, 0x03]))
    }
    await client.close()
}

// MARK: - URL and headers

@Test func realtimeURLAndHeaders() throws {
    let secure = try #require(RealtimeClient.realtimeURL(host: "https://ai.example.com", modelID: "gpt-realtime"))
    #expect(secure.absoluteString == "wss://ai.example.com/v1/realtime?model=gpt-realtime")
    let withV1 = try #require(RealtimeClient.realtimeURL(host: "http://10.0.0.5:8000/v1", modelID: "m"))
    #expect(withV1.absoluteString == "ws://10.0.0.5:8000/v1/realtime?model=m")
    let bare = try #require(RealtimeClient.realtimeURL(host: "10.0.0.5:8000", modelID: "m"))
    #expect(bare.scheme == "wss")
    #expect(RealtimeClient.realtimeURL(host: "  ", modelID: "m") == nil)
    let ga = RealtimeClient.requestHeaders(apiKey: "key", profile: .ga)
    #expect(ga["Authorization"] == "Bearer key")
    #expect(ga["OpenAI-Beta"] == nil, "GA must not send the legacy beta header")
    #expect(RealtimeClient.requestHeaders(apiKey: "key", profile: .legacyBeta)["OpenAI-Beta"] == "realtime=v1")
    let custom = RealtimeClient.requestHeaders(apiKey: "key",
        customHeaders: [HTTPHeaderPair(name: "Authorization", value: "Custom 1")], profile: .ga)
    #expect(custom["Authorization"] == "Custom 1")
}