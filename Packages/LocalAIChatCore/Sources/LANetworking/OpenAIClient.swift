import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// These helpers are shared with MediaClients.swift. They intentionally use
// only the public contracts from NetworkingTypes.swift and do not depend on a
// particular URLNormalizer helper name.
internal func LAEndpointURL(baseURL: URL, path: String) -> URL? {
    guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
          components.scheme != nil,
          components.host != nil else { return nil }

    var basePath = components.path
    while basePath.hasSuffix("/") { basePath.removeLast() }
    let requestedPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    let baseHasV1 = basePath.split(separator: "/", omittingEmptySubsequences: true)
        .last?.lowercased() == "v1"
    let requestedHasV1 = requestedPath.split(separator: "/", omittingEmptySubsequences: true)
        .first?.lowercased() == "v1"

    let combined: String
    if baseHasV1 && requestedHasV1 {
        let withoutV1 = requestedPath.split(separator: "/", omittingEmptySubsequences: true)
            .dropFirst().joined(separator: "/")
        combined = basePath + "/" + withoutV1
    } else if baseHasV1 {
        combined = basePath + "/" + requestedPath
    } else if requestedHasV1 {
        combined = (basePath.isEmpty ? "" : basePath + "/") + requestedPath
    } else {
        combined = (basePath.isEmpty ? "" : basePath + "/") + "v1/" + requestedPath
    }
    components.path = combined.hasPrefix("/") ? combined : "/" + combined
    components.query = nil
    components.fragment = nil
    return components.url
}

internal func LARequest(
    config: EndpointConfiguration,
    url: URL,
    method: String = "POST"
) -> URLRequest {
    var request = URLRequest(url: url)
    request.httpMethod = method
    if let apiKey = config.apiKey {
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
    }
    // Custom headers are applied last so an explicit gateway header can override
    // a default without ever being written to a log or persisted payload.
    for pair in config.customHeaders {
        request.setValue(pair.value, forHTTPHeaderField: pair.name)
    }
    return request
}

internal func LAIsHTTPSuccess(_ statusCode: Int) -> Bool {
    (200..<300).contains(statusCode)
}

internal func LAContentType(_ response: HTTPResponseData) -> String {
    for (name, value) in response.headers where name.lowercased() == "content-type" {
        return value.lowercased()
    }
    return ""
}

private func LACleanErrorMessage(_ value: String?) -> String? {
    guard let value else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    return String(trimmed.prefix(2_048))
}

private func LAErrorMessage(in object: [String: Any]) -> String? {
    if let error = object["error"], !(error is NSNull) {
        if let message = error as? String { return LACleanErrorMessage(message) }
        if let errorObject = error as? [String: Any] {
            for key in ["message", "detail", "error"] {
                if let message = errorObject[key] as? String {
                    return LACleanErrorMessage(message)
                }
            }
        }
    }
    if let detail = object["detail"], !(detail is NSNull) {
        if let message = detail as? String { return LACleanErrorMessage(message) }
        if let detailObject = detail as? [String: Any],
           let message = detailObject["message"] as? String {
            return LACleanErrorMessage(message)
        }
    }
    if let message = object["message"] as? String {
        return LACleanErrorMessage(message)
    }
    return nil
}

internal func LAErrorMessage(from data: Data) -> String? {
    let bounded = data.count > 65_536 ? Data(data.prefix(65_536)) : data
    guard let root = try? JSONSerialization.jsonObject(with: bounded) as? [String: Any] else {
        return LACleanErrorMessage(String(data: bounded, encoding: .utf8))
    }
    return LAErrorMessage(in: root)
}

internal func LANetworkError(statusCode: Int, message: String?) -> NetworkError {
    let cleaned = LACleanErrorMessage(message)
    switch statusCode {
    case 401:
        return .unauthorized
    case 403:
        return .forbidden(cleaned)
    case 404:
        return .notFound(cleaned)
    default:
        return .httpError(statusCode: statusCode, message: cleaned)
    }
}

internal func LANetworkError(statusCode: Int, body: Data) -> NetworkError {
    LANetworkError(statusCode: statusCode, message: LAErrorMessage(from: body))
}

internal func LAMapTransportError(_ error: Error) -> Error {
    if let networkError = error as? NetworkError { return networkError }
    if error is CancellationError { return NetworkError.cancelled }
    return NetworkError.transportError(String(describing: error))
}

public actor OpenAIClient {
    private let transport: any HTTPTransport
    internal let mediaClient: MediaClient

    public init(transport: any HTTPTransport = URLSessionHTTPTransport()) {
        self.transport = transport
        self.mediaClient = MediaClient(transport: transport)
    }

    public var media: MediaClient { mediaClient }

    public func streamChat(
        config: EndpointConfiguration,
        modelID: String,
        messages: [ChatRequestMessage],
        temperature: Double? = nil
    ) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        let request: URLRequest
        do {
            guard let url = LAEndpointURL(baseURL: config.baseURL, path: "chat/completions") else {
                throw NetworkError.invalidURL(config.baseURL.absoluteString)
            }
            let body = try JSONEncoder().encode(ChatCompletionRequest(
                model: modelID,
                messages: messages,
                temperature: temperature,
                stream: true
            ))
            var madeRequest = LARequest(config: config, url: url)
            madeRequest.httpBody = body
            madeRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            madeRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            request = madeRequest
        } catch {
            let error = LAMapTransportError(error)
            return AsyncThrowingStream { continuation in
                continuation.finish(throwing: error)
            }
        }

        let transport = self.transport
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await LAConsumeChatStream(
                        transport: transport,
                        request: request,
                        continuation: continuation
                    )
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch let error as NetworkError {
                    if error == .cancelled {
                        continuation.finish()
                    } else {
                        continuation.finish(throwing: error)
                    }
                } catch {
                    continuation.finish(throwing: LAMapTransportError(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

private typealias LAChatContinuation = AsyncThrowingStream<ChatStreamEvent, Error>.Continuation

private func LAYieldReasoning(_ delta: ReasoningDelta, to continuation: LAChatContinuation) {
    if !delta.reasoningText.isEmpty {
        continuation.yield(.reasoningDelta(delta.reasoningText))
    }
    if !delta.visibleText.isEmpty {
        continuation.yield(.contentDelta(delta.visibleText))
    }
}

private func LABoundedBody(
    from stream: AsyncThrowingStream<UInt8, Error>,
    initial: Data,
    limit: Int
) async throws -> Data {
    if !initial.isEmpty {
        return initial.count > limit ? Data(initial.prefix(limit)) : initial
    }
    var result = Data()
    do {
        for try await byte in stream {
            if Task.isCancelled { throw CancellationError() }
            if result.count >= limit { break }
            result.append(byte)
        }
    } catch is CancellationError {
        throw CancellationError()
    } catch let error as NetworkError {
        throw error
    } catch {
        throw LAMapTransportError(error)
    }
    return result
}

private func LAJSONObject(_ data: Data) throws -> [String: Any] {
    do {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NetworkError.decodingFailed("Expected a JSON object")
        }
        return object
    } catch let error as NetworkError {
        throw error
    } catch {
        throw NetworkError.decodingFailed("Invalid JSON response")
    }
}

private func LAInteger(_ value: Any?) -> Int? {
    if let number = value as? NSNumber { return number.intValue }
    if let string = value as? String { return Int(string) }
    return nil
}

private func LAHandleChatObject(
    _ object: [String: Any],
    statusCode: Int,
    reasoningParser: inout ReasoningParser,
    didFinish: inout Bool,
    continuation: LAChatContinuation
) throws {
    if object["error"] != nil, !(object["error"] is NSNull) {
        throw LANetworkError(
            statusCode: statusCode,
            message: LAErrorMessage(in: object) ?? "Backend returned an error"
        )
    }
    if object["detail"] != nil, !(object["detail"] is NSNull), object["choices"] == nil {
        throw LANetworkError(
            statusCode: statusCode,
            message: LAErrorMessage(in: object) ?? "Backend returned an error"
        )
    }

    var finishReason: String?
    var shouldFinish = false
    if let choices = object["choices"] as? [Any],
       let choice = choices.compactMap({ $0 as? [String: Any] }).first {
        let delta = choice["delta"] as? [String: Any]
            ?? choice["message"] as? [String: Any]
        if let delta {
            LAYieldReasoning(reasoningParser.consume(delta: delta), to: continuation)
        }
        if let finishValue = choice["finish_reason"] {
            shouldFinish = true
            if let reason = finishValue as? String { finishReason = reason }
        }
    }

    if let usage = object["usage"] as? [String: Any] {
        let promptTokens = LAInteger(usage["prompt_tokens"]) ?? 0
        let completionTokens = LAInteger(usage["completion_tokens"]) ?? 0
        continuation.yield(.usage(promptTokens: promptTokens, completionTokens: completionTokens))
    }

    if !shouldFinish, let finishValue = object["finish_reason"] {
        shouldFinish = true
        if let reason = finishValue as? String { finishReason = reason }
    }
    if shouldFinish, !didFinish {
        didFinish = true
        continuation.yield(.finished(finishReason: finishReason))
    }
}

private func LAHandleSSEEvent(
    _ event: SSEEvent,
    statusCode: Int,
    reasoningParser: inout ReasoningParser,
    didFinish: inout Bool,
    continuation: LAChatContinuation
) throws -> Bool {
    let payload = event.data.trimmingCharacters(in: .whitespacesAndNewlines)
    if payload == "[DONE]" { return true }
    if payload.isEmpty { return false }
    if event.event?.lowercased() == "error" {
        throw LANetworkError(statusCode: statusCode, message: payload)
    }
    let object = try LAJSONObject(Data(event.data.utf8))
    try LAHandleChatObject(
        object,
        statusCode: statusCode,
        reasoningParser: &reasoningParser,
        didFinish: &didFinish,
        continuation: continuation
    )
    return false
}

private func LAConsumeChatStream(
    transport: any HTTPTransport,
    request: URLRequest,
    continuation: LAChatContinuation
) async throws {
    let byteResponse: (AsyncThrowingStream<UInt8, Error>, HTTPResponseData)
    do {
        byteResponse = try await transport.bytes(for: request)
    } catch {
        throw LAMapTransportError(error)
    }
    let (bytes, response) = byteResponse

    guard LAIsHTTPSuccess(response.statusCode) else {
        let body = try await LABoundedBody(from: bytes, initial: response.body, limit: 65_536)
        throw LANetworkError(statusCode: response.statusCode, body: body)
    }

    if LAContentType(response).contains("json") {
        let body = try await LABoundedBody(from: bytes, initial: response.body, limit: 1_048_576)
        let object = try LAJSONObject(body)
        var reasoningParser = ReasoningParser()
        var didFinish = false
        try LAHandleChatObject(
            object,
            statusCode: response.statusCode,
            reasoningParser: &reasoningParser,
            didFinish: &didFinish,
            continuation: continuation
        )
        LAYieldReasoning(reasoningParser.finish(), to: continuation)
        if !didFinish {
            continuation.yield(.finished(finishReason: nil))
        }
        return
    }

    var parser = SSEParser()
    var reasoningParser = ReasoningParser()
    var didFinish = false
    var done = false
    do {
        for try await byte in bytes {
            if Task.isCancelled { throw CancellationError() }
            for event in try parser.consume([byte]) {
                if try LAHandleSSEEvent(
                    event,
                    statusCode: response.statusCode,
                    reasoningParser: &reasoningParser,
                    didFinish: &didFinish,
                    continuation: continuation
                ) {
                    done = true
                    break
                }
            }
            if done { break }
        }
        if !done {
            for event in try parser.finish() {
                if try LAHandleSSEEvent(
                    event,
                    statusCode: response.statusCode,
                    reasoningParser: &reasoningParser,
                    didFinish: &didFinish,
                    continuation: continuation
                ) {
                    done = true
                    break
                }
            }
        }
    } catch let error as NetworkError {
        throw error
    } catch let error as SSEParserError {
        throw NetworkError.decodingFailed("Invalid SSE stream: \(error)")
    } catch is CancellationError {
        throw CancellationError()
    } catch {
        throw LAMapTransportError(error)
    }

    LAYieldReasoning(reasoningParser.finish(), to: continuation)
    if !didFinish {
        continuation.yield(.finished(finishReason: nil))
    }
}
