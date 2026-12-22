import Testing
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import LANetworking

final class MockStreamingTransport: HTTPTransport, @unchecked Sendable {
    var dataResponses: [HTTPResponseData] = []
    var uploadResponse = HTTPResponseData(statusCode: 200, headers: [:], body: Data())
    var byteResponse = HTTPResponseData(
        statusCode: 200, headers: ["Content-Type": "text/event-stream"], body: Data()
    )
    var byteChunks: [[UInt8]] = []
    private(set) var requests: [URLRequest] = []
    private(set) var uploadedFileURLs: [URL] = []
    private(set) var uploadedFileBodies: [Data] = []

    private func record(_ request: URLRequest) { requests.append(request) }

    func data(for request: URLRequest) async throws -> HTTPResponseData {
        record(request)
        if !dataResponses.isEmpty { return dataResponses.removeFirst() }
        return HTTPResponseData(statusCode: 200, headers: [:], body: Data())
    }

    func upload(for request: URLRequest, fromFile fileURL: URL) async throws -> HTTPResponseData {
        record(request)
        uploadedFileURLs.append(fileURL)
        // The client deletes the temporary multipart file when the call
        // returns, so capture its contents while it still exists.
        uploadedFileBodies.append((try? Data(contentsOf: fileURL)) ?? Data())
        return uploadResponse
    }

    func bytes(
        for request: URLRequest
    ) async throws -> (AsyncThrowingStream<UInt8, Error>, HTTPResponseData) {
        record(request)
        let chunks = byteChunks
        let stream = AsyncThrowingStream<UInt8, Error> { continuation in
            for chunk in chunks {
                for byte in chunk { continuation.yield(byte) }
            }
            continuation.finish()
        }
        return (stream, byteResponse)
    }
}

private func sse(_ payload: String) -> [UInt8] {
    Array("data: \(payload)\n\n".utf8)
}

private let testConfig = EndpointConfiguration(
    baseURL: URL(string: "http://127.0.0.1:9000/v1")!, apiKey: "secret"
)

@Suite("OpenAIClient Streaming")
struct OpenAIClientTests {
    @Test("SSE streaming yields reasoning, content and finished events")
    func streamingDeltas() async throws {
        let transport = MockStreamingTransport()
        transport.byteChunks = [
            sse(#"{"choices":[{"delta":{"reasoning_content":"think "}}]}"#),
            sse(#"{"choices":[{"delta":{"content":"Hi"},"finish_reason":"stop"}]}"#),
            Array("data: [DONE]\n\n".utf8),
        ]
        let client = OpenAIClient(transport: transport)
        var events: [ChatStreamEvent] = []
        for try await event in await client.streamChat(
            config: testConfig, modelID: "m", messages: [ChatRequestMessage(role: "user", content: "hey")]
        ) { events.append(event) }
        #expect(events == [
            .reasoningDelta("think "),
            .contentDelta("Hi"),
            .finished(finishReason: "stop"),
        ])
        let request = try #require(transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        #expect(request.url?.path == "/v1/chat/completions")
    }

    @Test("Non-streaming JSON response is handled as a single completion")
    func jsonResponse() async throws {
        let transport = MockStreamingTransport()
        transport.byteResponse = HTTPResponseData(
            statusCode: 200,
            headers: ["Content-Type": "application/json"],
            body: Data(#"{"choices":[{"message":{"content":"hello"},"finish_reason":"stop"}],"usage":{"prompt_tokens":3,"completion_tokens":5}}"#.utf8)
        )
        let client = OpenAIClient(transport: transport)
        var events: [ChatStreamEvent] = []
        for try await event in await client.streamChat(
            config: testConfig, modelID: "m", messages: [ChatRequestMessage(role: "user", content: "hi")]
        ) { events.append(event) }
        #expect(events == [
            .contentDelta("hello"),
            .usage(promptTokens: 3, completionTokens: 5),
            .finished(finishReason: "stop"),
        ])
    }

    @Test("HTTP error bodies are extracted into NetworkError")
    func errorExtraction() async throws {
        let transport = MockStreamingTransport()
        transport.byteResponse = HTTPResponseData(
            statusCode: 500, headers: [:],
            body: Data(#"{"error":{"message":"backend boom"}}"#.utf8)
        )
        let client = OpenAIClient(transport: transport)
        await #expect(throws: NetworkError.self) {
            for try await _ in await client.streamChat(
                config: testConfig, modelID: "m", messages: [ChatRequestMessage(role: "user", content: "hi")]
            ) {}
        }
        do {
            for try await _ in await client.streamChat(
                config: testConfig, modelID: "m", messages: [ChatRequestMessage(role: "user", content: "hi")]
            ) {}
            Issue.record("expected an error")
        } catch let error as NetworkError {
            #expect(error == .httpError(statusCode: 500, message: "backend boom"))
        }
    }

    @Test("401 maps to unauthorized without leaking the body")
    func unauthorized() async throws {
        let transport = MockStreamingTransport()
        transport.byteResponse = HTTPResponseData(statusCode: 401, headers: [:], body: Data())
        let client = OpenAIClient(transport: transport)
        await #expect(throws: NetworkError.self) {
            for try await _ in await client.streamChat(
                config: testConfig, modelID: "m", messages: [ChatRequestMessage(role: "user", content: "hi")]
            ) {}
        }
    }
}

@Suite("Media Clients")
struct MediaClientTests {
    @Test("STT uploads multipart WAV and parses JSON text")
    func sttMultipart() async throws {
        let transport = MockStreamingTransport()
        transport.uploadResponse = HTTPResponseData(
            statusCode: 200, headers: [:], body: Data(#"{"text":"hello world"}"#.utf8)
        )
        let client = OpenAIClient(transport: transport)
        let audio = Data([0x52, 0x49, 0x46, 0x46, 0x00, 0x01])
        let text = try await client.transcribe(config: testConfig, modelID: "whisper", wavData: audio)
        #expect(text == "hello world")
        let request = try #require(transport.requests.first)
        #expect(request.url?.path == "/v1/audio/transcriptions")
        #expect(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
        #expect(!transport.uploadedFileURLs.isEmpty)
        let body = try #require(transport.uploadedFileBodies.first)
        let bodyString = try #require(String(data: body, encoding: .utf8))
        #expect(bodyString.contains("name=\"model\""))
        #expect(bodyString.contains("whisper"))
        #expect(bodyString.contains("filename=\"dictation.wav\""))
        #expect(bodyString.contains("audio/wav"))
        #expect(bodyString.contains("response_format"))
    }

    @Test("STT falls back to plain-text transcription bodies")
    func sttPlainTextFallback() async throws {
        let transport = MockStreamingTransport()
        transport.uploadResponse = HTTPResponseData(
            statusCode: 200, headers: [:], body: Data("  raw transcript  ".utf8)
        )
        let client = OpenAIClient(transport: transport)
        let text = try await client.transcribe(config: testConfig, modelID: "whisper", wavData: Data([1, 2]))
        #expect(text == "raw transcript")
    }

    @Test("TTS retries mp3 requests as wav on 415")
    func ttsMp3ToWavFallback() async throws {
        let transport = MockStreamingTransport()
        transport.dataResponses = [
            HTTPResponseData(statusCode: 415, headers: [:], body: Data()),
            HTTPResponseData(statusCode: 200, headers: [:], body: Data([0x52, 0x49, 0x46, 0x46])),
        ]
        let client = OpenAIClient(transport: transport)
        let audio = try await client.synthesizeSpeech(
            config: testConfig, modelID: "tts", input: "Hello there"
        )
        #expect(audio == Data([0x52, 0x49, 0x46, 0x46]))
        #expect(transport.requests.count == 2)
        func requestedFormat(_ index: Int) throws -> String? {
            guard let body = transport.requests[index].httpBody else { return nil }
            let object = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            return object?["response_format"] as? String
        }
        #expect(try requestedFormat(0) == "mp3")
        #expect(try requestedFormat(1) == "wav")
    }

    @Test("TTS sanitizes markdown before speaking")
    func ttsSanitizesMarkdown() async throws {
        let transport = MockStreamingTransport()
        transport.dataResponses = [HTTPResponseData(statusCode: 200, headers: [:], body: Data([1]))]
        let client = OpenAIClient(transport: transport)
        _ = try await client.synthesizeSpeech(
            config: testConfig, modelID: "tts", input: "# Title\n**bold** and `code`"
        )
        guard let body = transport.requests.first?.httpBody else {
            Issue.record("no request")
            return
        }
        let object = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        #expect(object?["input"] as? String == "Title bold and")
    }

    @Test("All-markdown input yields empty audio without a request")
    func ttsEmptyAfterSanitization() async throws {
        let transport = MockStreamingTransport()
        let client = OpenAIClient(transport: transport)
        let audio = try await client.synthesizeSpeech(
            config: testConfig, modelID: "tts", input: "```swift\nlet x = 1\n```"
        )
        #expect(audio.isEmpty)
        #expect(transport.requests.isEmpty)
    }

    @Test("MarkdownSpeechSanitizer strips structure and decodes entities")
    func sanitizer() {
        #expect(MarkdownSpeechSanitizer.sanitize("[link](https://x.io)") == "link")
        #expect(MarkdownSpeechSanitizer.sanitize("a&nbsp;b &amp; c") == "a b & c")
        #expect(MarkdownSpeechSanitizer.sanitize("<think>hidden</think>shown") == "shown")
        #expect(MarkdownSpeechSanitizer.sanitize("- item one\n- item two") == "item one item two")
    }

    @Test("Image generation decodes b64_json payloads")
    func imageB64() async throws {
        let transport = MockStreamingTransport()
        let pixels = Data([0xFF, 0xD8, 0xFF])
        let payload = #"{"data":[{"b64_json":"\#(pixels.base64EncodedString())","revised_prompt":"a cat"}]}"#
        transport.dataResponses = [HTTPResponseData(statusCode: 200, headers: [:], body: Data(payload.utf8))]
        let client = OpenAIClient(transport: transport)
        let result = try await client.generateImage(config: testConfig, modelID: "img", prompt: "cat")
        #expect(result.imageData == pixels)
        #expect(result.revisedPrompt == "a cat")
        #expect(transport.requests.first?.url?.path == "/v1/images/generations")
    }

    @Test("Authenticated same-origin image URLs are downloaded with credentials")
    func imageURLAuthenticated() async throws {
        let transport = MockStreamingTransport()
        let pixels = Data([0x01, 0x02])
        transport.dataResponses = [
            HTTPResponseData(
                statusCode: 200, headers: [:],
                body: Data(#"{"data":[{"url":"http://127.0.0.1:9000/v1/files/img.png"}]}"#.utf8)
            ),
            HTTPResponseData(statusCode: 200, headers: [:], body: pixels),
        ]
        let client = OpenAIClient(transport: transport)
        let result = try await client.generateImage(config: testConfig, modelID: "img", prompt: "cat")
        #expect(result.imageData == pixels)
        let download = try #require(transport.requests.dropFirst().first)
        #expect(download.httpMethod == "GET")
        #expect(download.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
    }
}