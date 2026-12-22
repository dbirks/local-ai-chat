import Testing
import Foundation
import LACModels
@testable import LANetworking

// MARK: - Mock transport

final class MockHTTPTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [HTTPResponseData] = []
    private var recorded: [URLRequest] = []

    func enqueue(_ statusCode: Int, _ body: String = "") {
        lock.lock()
        pending.append(HTTPResponseData(
            statusCode: statusCode,
            headers: ["Content-Type": "application/json"],
            body: Data(body.utf8)
        ))
        lock.unlock()
    }

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func data(for request: URLRequest) async throws -> HTTPResponseData {
        lock.lock()
        recorded.append(request)
        let response = pending.isEmpty
            ? HTTPResponseData(statusCode: 404, headers: [:], body: Data())
            : pending.removeFirst()
        lock.unlock()
        return response
    }

    func upload(for request: URLRequest, fromFile fileURL: URL) async throws -> HTTPResponseData {
        throw NetworkError.transportError("upload is not used by discovery")
    }

    func bytes(for request: URLRequest) async throws
        -> (AsyncThrowingStream<UInt8, Error>, HTTPResponseData) {
        throw NetworkError.transportError("bytes is not used by discovery")
    }
}

private func json(_ string: String) -> Data { Data(string.utf8) }

private let modelsBody = #"{"data":[{"id":"qwen3-27b","owned_by":"local"},{"id":"whisper-large-v3"}]}"#
private let infoBody = #"{"data":[{"model_name":"qwen3-27b","model_info":{"mode":"chat","supports_vision":true,"supports_reasoning":true,"max_input_tokens":32768}}]}"#

private func config(_ base: String = "http://host.local/v1") -> EndpointConfiguration {
    EndpointConfiguration(baseURL: URL(string: base)!)
}

// MARK: - DiscoveryClient

@Test func discoveryHappyPathUsesModelInfoMetadata() async throws {
    let transport = MockHTTPTransport()
    transport.enqueue(200, modelsBody)
    transport.enqueue(200, infoBody)
    let result = try await DiscoveryClient(transport: transport).discover(config: config())

    #expect(result.models.count == 2)
    #expect(result.usedModelInfo)
    #expect(result.suggestedDisplayNames["qwen3-27b"] == "Qwen3 27B")
    let chat = try #require(result.models.first { $0.id == "qwen3-27b" })
    #expect(chat.detectedCapabilities.contains(.vision))
    #expect(chat.capabilitySources[.vision] == .serverInfo)
    #expect(chat.contextWindow == 32768)
    #expect(transport.requests.map { $0.url?.path } == ["/v1/models", "/v1/model/info"])
}

@Test func discoverySurvivesForbiddenModelInfo() async throws {
    let transport = MockHTTPTransport()
    transport.enqueue(200, modelsBody)
    transport.enqueue(403, #"{"error":{"message":"nope"}}"#)
    let result = try await DiscoveryClient(transport: transport).discover(config: config())

    #expect(result.models.count == 2)
    #expect(!result.usedModelInfo)
    #expect(transport.requests.count == 2)
}

@Test func discoveryFallsBackToUnrootedModelInfoOn404() async throws {
    let transport = MockHTTPTransport()
    transport.enqueue(200, modelsBody)
    transport.enqueue(404)
    transport.enqueue(200, infoBody)
    let result = try await DiscoveryClient(transport: transport).discover(config: config())

    #expect(result.usedModelInfo)
    #expect(transport.requests.last?.url?.path == "/model/info")
}

@Test func discoveryIgnoresHTMLModelInfoBody() async throws {
    let transport = MockHTTPTransport()
    transport.enqueue(200, modelsBody)
    transport.enqueue(200, "<html><head><title>LiteLLM</title></head></html>")
    let result = try await DiscoveryClient(transport: transport).discover(config: config())

    #expect(result.models.count == 2)
    #expect(!result.usedModelInfo, "HTML metadata must degrade gracefully, not fail discovery")
}

@Test func discoveryPropagatesUnauthorized() async {
    let transport = MockHTTPTransport()
    transport.enqueue(401, #"{"error":{"message":"bad key"}}"#)
    await #expect(throws: NetworkError.unauthorized) {
        _ = try await DiscoveryClient(transport: transport).discover(config: config())
    }
}

// MARK: - CapabilityDetector heuristics

@Test func heuristicPrimaryModalities() {
    #expect(CapabilityDetector.capabilities(for: "whisper-large-v3").contains(.dictation))
    #expect(CapabilityDetector.capabilities(for: "kokoro-82m").contains(.speech))
    #expect(CapabilityDetector.capabilities(for: "flux.1-dev-fp8").contains(.imageGeneration))
    #expect(CapabilityDetector.capabilities(for: "nomic-embed-text").contains(.hidden))
    #expect(CapabilityDetector.capabilities(for: "bge-m3").contains(.hidden))
    #expect(!CapabilityDetector.capabilities(for: "nomic-embed-text").contains(.chat))
}

@Test func heuristicReasoningAndVisionHints() {
    let o3 = CapabilityDetector.detectCapabilities(id: "openai/o3-mini")
    #expect(o3.capabilities.contains(.reasoning))
    #expect(o3.capabilities.contains(.chat))
    let qvq = CapabilityDetector.detectCapabilities(id: "QwQ-32B")
    #expect(qvq.capabilities.contains(.reasoning))
    let gpt4o = CapabilityDetector.detectCapabilities(id: "gpt-4o")
    #expect(gpt4o.capabilities.contains(.vision))
    #expect(CapabilityDetector.capabilities(for: "llava-v1.6-mistral-7b").contains(.vision))
}

@Test func serverInfoOverridesHeuristics() {
    let overridden = CapabilityDetector.detectCapabilities(
        id: "qwq-32b",
        info: ServerModelInfo(mode: "embedding", supportsReasoning: false)
    )
    #expect(overridden.capabilities.contains(.hidden))
    #expect(!overridden.capabilities.contains(.chat))
    #expect(!overridden.capabilities.contains(.reasoning), "explicit false removes heuristic hints")
    #expect(overridden.sources[.hidden] == .serverInfo)
}

// MARK: - EndpointHealthMonitor

@Test func healthMonitorDegradedThenRecovered() async {
    let monitor = EndpointHealthMonitor()
    let since = Date(timeIntervalSince1970: 1_700_000_000)
    await monitor.recordFailure(.chat, message: "timeout", since: since)
    var snapshot = await monitor.healthSnapshot
    #expect(snapshot[.chat] == .degraded(message: "timeout", since: since))

    await monitor.recordSuccess(.chat)
    snapshot = await monitor.healthSnapshot
    #expect(snapshot[.chat] == .available)
    #expect(snapshot.count == 1)
}

@Test func healthMonitorStatusFallbackMessages() async {
    let monitor = EndpointHealthMonitor()
    await monitor.recordFailure(.dictation, statusCode: 404)
    await monitor.recordFailure(.speech, statusCode: 503)
    let snapshot = await monitor.healthSnapshot
    if case .degraded(let message, _)? = snapshot[.dictation] {
        #expect(message == "Endpoint not found (404)")
    } else {
        Issue.record("expected degraded dictation health")
    }
    if case .degraded(let message, _)? = snapshot[.speech] {
        #expect(message == "Server error (503)")
    } else {
        Issue.record("expected degraded speech health")
    }
}