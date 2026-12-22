import Testing
import Foundation
@testable import LANetworking

// MARK: - URL normalization

@Test func normalizeAddsHTTPSSchemeAndStripsTrailingSlash() throws {
    let url = try #require(URLNormalizer.normalize("10.0.0.5:8317"))
    #expect(url.scheme == "https")
    #expect(url.host == "10.0.0.5")
    #expect(url.port == 8317)
    #expect(url.absoluteString == "https://10.0.0.5:8317")

    let withPath = try #require(URLNormalizer.normalize("http://gateway.local:8080/v1///"))
    #expect(withPath.path == "/v1")
}

@Test func normalizePreservesExplicitV1AndCollapsesDuplicateV1() throws {
    let single = try #require(URLNormalizer.normalize("https://ai.example.com/v1"))
    #expect(single.path == "/v1")
    #expect(URLNormalizer.hasV1Suffix(single))

    let duplicated = try #require(URLNormalizer.normalize("https://ai.example.com/v1/v1"))
    #expect(duplicated.path == "/v1", "endpoint construction must never emit /v1/v1")
}

@Test func normalizeRejectsUserinfoQueryAndFragment() {
    #expect(URLNormalizer.normalize("https://user:pass@ai.example.com") == nil)
    #expect(URLNormalizer.normalize("https://ai.example.com/v1?api_key=***") == nil)
    #expect(URLNormalizer.normalize("https://ai.example.com/v1#fragment") == nil)
    #expect(URLNormalizer.normalize("   ") == nil)
    #expect(URLNormalizer.normalize("") == nil)
}

@Test func endpointURLAddsV1ExactlyOnce() throws {
    let bare = try #require(URL(string: URLNormalizer.normalize("http://host.local")!.absoluteString))
    let models = try #require(URLNormalizer.modelsURL(baseURL: bare))
    #expect(models.absoluteString == "http://host.local/v1/models")

    let rooted = try #require(URLNormalizer.normalize("http://host.local/v1"))
    let rootedModels = try #require(URLNormalizer.modelsURL(baseURL: rooted))
    #expect(rootedModels.absoluteString == "http://host.local/v1/models")

    let nested = try #require(URLNormalizer.normalize("http://host.local/proxy/v1"))
    let nestedModels = try #require(URLNormalizer.chatCompletionsURL(baseURL: nested))
    #expect(nestedModels.absoluteString == "http://host.local/proxy/v1/chat/completions")
}

@Test func realtimeEndpointUsesWebSocketSchemesAndModelQuery() throws {
    let secure = try #require(URLNormalizer.normalize("https://ai.example.com"))
    let wsURL = try #require(URLNormalizer.realtimeWebSocketURL(baseURL: secure, model: "gpt-realtime"))
    #expect(wsURL.absoluteString == "wss://ai.example.com/v1/realtime?model=gpt-realtime")

    let plain = try #require(URLNormalizer.normalize("http://10.0.0.5:8000/v1"))
    let plainWS = try #require(URLNormalizer.realtimeWebSocketURL(baseURL: plain, model: "voice模型"))
    #expect(plainWS.scheme == "ws")
    #expect(plainWS.query == "model=voice%E6%A8%A1%E5%9E%8B")
}

@Test func wirePathOverloadDoesNotDuplicateV1() throws {
    let rooted = try #require(URLNormalizer.normalize("http://host.local/v1"))
    let combined = try #require(URLNormalizer.endpointURL(baseURL: rooted, path: "/v1/chat/completions"))
    #expect(combined.absoluteString == "http://host.local/v1/chat/completions")

    let bare = try #require(URLNormalizer.normalize("http://host.local"))
    let bareCombined = try #require(URLNormalizer.endpointURL(baseURL: bare, path: "chat/completions"))
    #expect(bareCombined.absoluteString == "http://host.local/v1/chat/completions")
}

// MARK: - Model name tidying

@Test func tidyKnownModelIDs() {
    #expect(ModelNameTidier.tidy("qwen3-27b-instruct-2507-q4_k_m") == "Qwen3 27B")
    #expect(ModelNameTidier.tidy("openai/whisper-large-v3-turbo") == "Whisper Large v3 Turbo")
    #expect(ModelNameTidier.tidy("kokoro-82m") == "Kokoro 82M")
    #expect(ModelNameTidier.tidy("flux.1-dev-fp8") == "FLUX.1 Dev")
    #expect(ModelNameTidier.tidy("llama-3.3-70b-instruct") == "Llama 3.3 70B")
}

@Test func tidyStripsProviderPrefixesAndQuantTokens() {
    #expect(ModelNameTidier.tidy("ollama/llama3.1") == "Llama3.1")
    #expect(ModelNameTidier.tidy("vllm/Qwen3-30B-A3B-GPTQ") == "Qwen3 30B A3B")
    #expect(ModelNameTidier.tidy("  speaches/whisper-1  ") == "Whisper 1")
}

@Test func quantAndDateDetection() {
    #expect(ModelNameTidier.isQuant("q4_k_m"))
    #expect(ModelNameTidier.isQuant("fp8"))
    #expect(ModelNameTidier.isQuant("GPTQ"))
    #expect(!ModelNameTidier.isQuant("turbo"))

    #expect(ModelNameTidier.isDate("2507"))
    #expect(ModelNameTidier.isDate("2025-07-11"))
    #expect(!ModelNameTidier.isDate("82m"))
}

@Test func casingOfKnownTokens() {
    #expect(ModelNameTidier.cased("qwen3") == "Qwen3")
    #expect(ModelNameTidier.cased("27b") == "27B")
    #expect(ModelNameTidier.cased("v3") == "v3")
    #expect(ModelNameTidier.cased("deepseek") == "DeepSeek")
    #expect(ModelNameTidier.cased("large") == "Large")
}