import Foundation
import LACModels
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The non-secret endpoint configuration used by networking clients.
/// Secrets are supplied by the caller and are deliberately not persisted here.
public struct EndpointConfiguration: Sendable, Equatable {
    public let baseURL: URL
    public let apiKey: String?
    public let customHeaders: [HTTPHeaderPair]

    public init(baseURL: URL, apiKey: String? = nil, customHeaders: [HTTPHeaderPair] = []) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.customHeaders = customHeaders
    }
}

public enum NetworkError: Error, Sendable, Equatable {
    case invalidURL(String)
    case insecurePublicHost(String)
    case unauthorized
    case forbidden(String?)
    case notFound(String?)
    case httpError(statusCode: Int, message: String?)
    case decodingFailed(String)
    case transportError(String)
    case tlsTrustRequired(
        host: String,
        port: Int,
        fingerprintSHA256: String,
        subjectSummary: String?
    )
    case tlsPinMismatch(
        host: String,
        port: Int,
        expectedFingerprint: String,
        actualFingerprint: String
    )
    case cancelled
}

public struct HTTPResponseData: Sendable, Equatable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data

    public init(statusCode: Int, headers: [String: String], body: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }
}

public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> HTTPResponseData
    func upload(for request: URLRequest, fromFile fileURL: URL) async throws -> HTTPResponseData
    func bytes(
        for request: URLRequest
    ) async throws -> (AsyncThrowingStream<UInt8, Error>, HTTPResponseData)
}

/// A small URLSession adapter. The Linux fallback buffers `bytes` because
/// FoundationNetworking's streaming bytes API is not available on every
/// Swift 6 Linux toolchain; Apple platforms use URLSession's native stream.
public struct URLSessionHTTPTransport: HTTPTransport, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> HTTPResponseData {
        let (data, response) = try await session.data(for: request)
        return try Self.makeResponseData(response, body: data)
    }

    public func upload(for request: URLRequest, fromFile fileURL: URL) async throws -> HTTPResponseData {
        let (data, response) = try await session.upload(for: request, fromFile: fileURL)
        return try Self.makeResponseData(response, body: data)
    }

    public func bytes(
        for request: URLRequest
    ) async throws -> (AsyncThrowingStream<UInt8, Error>, HTTPResponseData) {
        #if canImport(FoundationNetworking)
        // Keep Linux builds source-compatible even when bytes(for:) is absent.
        let (data, response) = try await session.data(for: request)
        let httpResponse = try Self.makeResponseData(response, body: Data())
        let stream = AsyncThrowingStream<UInt8, Error> { continuation in
            for byte in data {
                continuation.yield(byte)
            }
            continuation.finish()
        }
        return (stream, httpResponse)
        #else
        let (asyncBytes, response) = try await session.bytes(for: request)
        let httpResponse = try Self.makeResponseData(response, body: Data())
        let stream = AsyncThrowingStream<UInt8, Error> { continuation in
            let task = Task {
                do {
                    for try await byte in asyncBytes {
                        continuation.yield(byte)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
        return (stream, httpResponse)
        #endif
    }

    private static func makeResponseData(_ response: URLResponse, body: Data) throws -> HTTPResponseData {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw NetworkError.transportError("Expected an HTTP response")
        }
        var headers: [String: String] = [:]
        for (name, value) in httpResponse.allHeaderFields {
            headers[String(describing: name)] = String(describing: value)
        }
        return HTTPResponseData(
            statusCode: httpResponse.statusCode,
            headers: headers,
            body: body
        )
    }
}

private enum ErrorMessageExtractor {
    private static let maximumDataBytes = 64 * 1024

    static func message(from data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        let boundedData = data.count > maximumDataBytes
            ? Data(data.prefix(maximumDataBytes))
            : data
        guard let root = try? JSONSerialization.jsonObject(with: boundedData) as? [String: Any] else {
            return nil
        }

        if let error = root["error"] {
            if let message = error as? String {
                return cleaned(message)
            }
            if let errorObject = error as? [String: Any],
               let message = errorObject["message"] as? String {
                return cleaned(message)
            }
        }
        if let detail = root["detail"] as? String {
            return cleaned(detail)
        }
        return nil
    }

    private static func cleaned(_ message: String) -> String? {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

public extension NetworkError {
    /// Extracts the bounded, human-readable error payload used by OpenAI and
    /// FastAPI-compatible servers. No response body is retained or logged.
    static func extractErrorMessage(from data: Data) -> String? {
        ErrorMessageExtractor.message(from: data)
    }
}

public extension HTTPResponseData {
    static func extractErrorMessage(from data: Data) -> String? {
        ErrorMessageExtractor.message(from: data)
    }
}
