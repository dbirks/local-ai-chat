import Foundation
import LACModels
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct DiscoveryResult: Sendable, Equatable {
    public let models: [ModelDescriptor]
    public let latencyMs: Int
    public let usedModelInfo: Bool
    public let suggestedDisplayNames: [String: String]

    public init(
        models: [ModelDescriptor],
        latencyMs: Int,
        usedModelInfo: Bool,
        suggestedDisplayNames: [String: String]
    ) {
        self.models = models
        self.latencyMs = latencyMs
        self.usedModelInfo = usedModelInfo
        self.suggestedDisplayNames = suggestedDisplayNames
    }
}

/// Performs required model discovery and best-effort LiteLLM metadata discovery.
/// Optional metadata failures never invalidate an otherwise successful model list.
public struct DiscoveryClient: Sendable {
    private let transport: any HTTPTransport

    public init(transport: any HTTPTransport = URLSessionHTTPTransport()) {
        self.transport = transport
    }

    public func discover(config: EndpointConfiguration) async throws -> DiscoveryResult {
        guard let baseURL = URLNormalizer.normalize(config.baseURL.absoluteString) else {
            throw NetworkError.invalidURL(config.baseURL.absoluteString)
        }
        let startedAt = Date()
        let modelURLs = modelURLCandidates(baseURL: baseURL)
        guard !modelURLs.isEmpty else {
            throw NetworkError.invalidURL(config.baseURL.absoluteString)
        }

        var lastResponse: HTTPResponseData?
        var modelResponse: HTTPResponseData?
        for (index, url) in modelURLs.enumerated() {
            let response = try await performGET(url, config: config)
            if (200..<300).contains(response.statusCode) {
                modelResponse = response
                break
            }
            lastResponse = response
            if response.statusCode == 404, index + 1 < modelURLs.count {
                continue
            }
            throw responseError(response)
        }

        guard let modelResponse else {
            throw lastResponse.map(responseError) ?? NetworkError.notFound(nil)
        }
        let summaries = try parseModelSummaries(modelResponse.body)
        let latencyMs = Int(max(0, Date().timeIntervalSince(startedAt) * 1000))

        // Metadata is deliberately outside the required request's error path.
        let metadata = await probeModelInfo(baseURL: baseURL, config: config)
        let descriptors = summaries.map { summary in
            CapabilityDetector.detect(
                id: summary.id,
                info: metadata.infos[summary.id] ?? metadata.infos[summary.id.lowercased()],
                ownedBy: summary.ownedBy
            )
        }
        var suggestedNames: [String: String] = [:]
        for descriptor in descriptors {
            suggestedNames[descriptor.id] = ModelNameTidier.tidy(descriptor.id)
        }
        return DiscoveryResult(
            models: descriptors,
            latencyMs: latencyMs,
            usedModelInfo: metadata.used,
            suggestedDisplayNames: suggestedNames
        )
    }

    private struct ModelSummary {
        let id: String
        let ownedBy: String?
        let contextWindow: Int?
    }

    private struct MetadataResult {
        let infos: [String: ServerModelInfo]
        let used: Bool
    }

    private func modelURLCandidates(baseURL: URL) -> [URL] {
        guard let rooted = URLNormalizer.modelsURL(baseURL: baseURL) else { return [] }
        if URLNormalizer.hasV1Suffix(baseURL) {
            return [rooted]
        }
        guard let unrooted = unrootedURL(baseURL: baseURL, path: "models") else {
            return [rooted]
        }
        return rooted == unrooted ? [rooted] : [rooted, unrooted]
    }

    private func probeModelInfo(baseURL: URL, config: EndpointConfiguration) async -> MetadataResult {
        guard let rooted = URLNormalizer.modelInfoURL(baseURL: baseURL) else {
            return MetadataResult(infos: [:], used: false)
        }
        let unrooted = unrootedURL(baseURL: baseURL, path: "model/info")
        let urls = unrooted.map { rooted == $0 ? [rooted] : [rooted, $0] } ?? [rooted]

        for (index, url) in urls.enumerated() {
            let response: HTTPResponseData
            do {
                response = try await performGET(url, config: config)
            } catch {
                // A timeout, cancellation of this optional probe, or transport
                // failure only means metadata is unknown.
                if index + 1 < urls.count {
                    continue
                }
                return MetadataResult(infos: [:], used: false)
            }

            if (200..<300).contains(response.statusCode) {
                guard let infos = parseModelInfo(response.body) else {
                    return MetadataResult(infos: [:], used: false)
                }
                return MetadataResult(infos: infos, used: true)
            }

            // Auth failures are deliberately non-fatal for this optional route.
            // A missing method/route may be available at the other spelling.
            if response.statusCode == 404 || response.statusCode == 405 {
                if index + 1 < urls.count {
                    continue
                }
            }
            return MetadataResult(infos: [:], used: false)
        }
        return MetadataResult(infos: [:], used: false)
    }

    private func performGET(_ url: URL, config: EndpointConfiguration) async throws -> HTTPResponseData {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10

        let hasCustomAuthorization = config.customHeaders.contains {
            $0.name.caseInsensitiveCompare("Authorization") == .orderedSame
        }
        for header in config.customHeaders {
            request.setValue(header.value, forHTTPHeaderField: header.name)
        }
        if let apiKey = config.apiKey, !apiKey.isEmpty, !hasCustomAuthorization {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        do {
            return try await transport.data(for: request)
        } catch let error as NetworkError {
            throw error
        } catch let error as URLError where error.code == .cancelled {
            throw NetworkError.cancelled
        } catch {
            throw NetworkError.transportError(error.localizedDescription)
        }
    }

    private func responseError(_ response: HTTPResponseData) -> NetworkError {
        let message = NetworkError.extractErrorMessage(from: response.body)
        switch response.statusCode {
        case 401:
            return .unauthorized
        case 403:
            return .forbidden(message)
        case 404:
            return .notFound(message)
        default:
            return .httpError(statusCode: response.statusCode, message: message)
        }
    }

    private func unrootedURL(baseURL: URL, path: String) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var basePath = baseURL.path
        while basePath.hasSuffix("/") {
            basePath.removeLast()
        }
        if URLNormalizer.hasV1Suffix(baseURL) {
            let segments = basePath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            guard segments.last?.lowercased() == "v1" else { return nil }
            let withoutV1 = segments.dropLast().joined(separator: "/")
            basePath = withoutV1.isEmpty ? "" : "/" + withoutV1
        }
        components.path = basePath + "/" + path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.query = nil
        components.fragment = nil
        return components.url
    }

    private func parseModelSummaries(_ data: Data) throws -> [ModelSummary] {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw NetworkError.decodingFailed("Invalid model list JSON")
        }
        guard let root = object as? [String: Any] else {
            throw NetworkError.decodingFailed("Model list must be a JSON object")
        }
        let entries: [Any]
        if let dataEntries = root["data"] as? [Any] {
            entries = dataEntries
        } else if let modelEntries = root["models"] as? [Any] {
            entries = modelEntries
        } else {
            throw NetworkError.decodingFailed("Model list has no data array")
        }

        var summaries: [ModelSummary] = []
        for entry in entries {
            guard let object = entry as? [String: Any] else { continue }
            let id = string(object["id"]) ?? string(object["name"]) ?? string(object["model"])
            guard let id, !id.isEmpty else { continue }
            summaries.append(ModelSummary(
                id: id,
                ownedBy: string(object["owned_by"]) ?? string(object["ownedBy"]),
                contextWindow: integer(object["max_model_len"])
                    ?? integer(object["maxModelLen"])
                    ?? integer(object["context_window"])
            ))
        }
        return summaries
    }

    private func parseModelInfo(_ data: Data) -> [String: ServerModelInfo]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = object["data"] as? [Any] else {
            return nil
        }
        var infos: [String: ServerModelInfo] = [:]
        for entry in entries {
            guard let entryObject = entry as? [String: Any],
                  let modelName = string(entryObject["model_name"])
                    ?? string(entryObject["id"])
                    ?? string(entryObject["name"]),
                  !modelName.isEmpty else {
                continue
            }
            let infoObject = entryObject["model_info"] as? [String: Any] ?? entryObject
            let info = ServerModelInfo(
                mode: string(infoObject["mode"]),
                supportsVision: boolean(infoObject["supports_vision"])
                    ?? boolean(infoObject["supportsVision"]),
                supportsFunctionCalling: boolean(infoObject["supports_function_calling"])
                    ?? boolean(infoObject["supportsFunctionCalling"]),
                supportsReasoning: boolean(infoObject["supports_reasoning"])
                    ?? boolean(infoObject["supportsReasoning"]),
                contextWindow: integer(infoObject["max_input_tokens"])
                    ?? integer(infoObject["context_window"])
                    ?? integer(infoObject["max_model_len"])
            )
            infos[modelName] = info
            infos[modelName.lowercased()] = info
        }
        return infos
    }

    private func string(_ value: Any?) -> String? {
        guard let value = value as? String else { return nil }
        return value
    }

    private func boolean(_ value: Any?) -> Bool? {
        value as? Bool
    }

    private func integer(_ value: Any?) -> Int? {
        if let value = value as? Int {
            return value
        }
        if let value = value as? NSNumber {
            return value.intValue
        }
        return nil
    }
}
