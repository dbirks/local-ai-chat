import Foundation

/// URL construction shared by discovery, inference, audio, and realtime clients.
/// A base URL may either end in `/v1` or omit it; endpoint construction never
/// introduces a second adjacent `v1` component.
public enum URLNormalizer {
    public enum Endpoint: String, Sendable {
        case models = "models"
        case modelInfo = "model/info"
        case chatCompletions = "chat/completions"
        case audioTranscriptions = "audio/transcriptions"
        case audioSpeech = "audio/speech"
        case imagesGenerations = "images/generations"
        case realtimeWebSocket = "realtime"
    }

    /// Normalizes a user-entered base URL. An explicit scheme is preserved;
    /// otherwise HTTPS is added. Userinfo, query, and fragment are rejected so
    /// credentials cannot accidentally become part of a shared server profile.
    public static func normalize(_ input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme: String
        if trimmed.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*://"#, options: .regularExpression) != nil {
            withScheme = trimmed
        } else {
            withScheme = "https://" + trimmed
        }
        guard var components = URLComponents(string: withScheme),
              components.scheme != nil,
              components.host != nil,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            return nil
        }

        var path = collapsingDuplicateV1(components.path)
        while path.hasSuffix("/") {
            path.removeLast()
        }
        components.path = path
        components.query = nil
        components.fragment = nil
        return components.url
    }

    public static func normalizedURL(_ input: String) -> URL? {
        normalize(input)
    }

    public static func normalizedBaseURL(_ input: String) -> URL? {
        normalize(input)
    }

    public static func hasV1Suffix(_ baseURL: URL) -> Bool {
        baseURL.path.split(separator: "/", omittingEmptySubsequences: true).last?.lowercased() == "v1"
    }

    /// Builds an endpoint from a base URL. The optional model query is intended
    /// for realtime; other endpoints simply ignore it when it is nil.
    public static func endpointURL(
        baseURL: URL,
        endpoint: Endpoint,
        model: String? = nil
    ) -> URL? {
        guard var components = validComponents(baseURL) else { return nil }
        let basePath = normalizedPath(components.path)
        let hasV1 = basePath.split(separator: "/", omittingEmptySubsequences: true).last?.lowercased() == "v1"
        let prefix: String
        if hasV1 {
            prefix = basePath + "/"
        } else if basePath.isEmpty {
            prefix = "/v1/"
        } else {
            prefix = basePath + "/v1/"
        }
        components.path = prefix + endpoint.rawValue
        if let model {
            components.queryItems = [URLQueryItem(name: "model", value: model)]
        }
        guard var result = components.url else { return nil }
        if endpoint == .realtimeWebSocket {
            guard var webSocketComponents = URLComponents(url: result, resolvingAgainstBaseURL: false) else {
                return nil
            }
            switch result.scheme?.lowercased() {
            case "http": webSocketComponents.scheme = "ws"
            case "https": webSocketComponents.scheme = "wss"
            case "ws": webSocketComponents.scheme = "ws"
            case "wss": webSocketComponents.scheme = "wss"
            default: return nil
            }
            guard let webSocketURL = webSocketComponents.url else { return nil }
            result = webSocketURL
        }
        return result
    }

    public static func endpointURL(
        _ baseURL: URL,
        for endpoint: Endpoint,
        model: String? = nil
    ) -> URL? {
        endpointURL(baseURL: baseURL, endpoint: endpoint, model: model)
    }

    /// A path-based convenience for clients that already use wire paths such as
    /// `/v1/chat/completions`. It accepts both rooted and unrooted paths.
    public static func endpointURL(
        baseURL: URL,
        path: String,
        model: String? = nil
    ) -> URL? {
        guard var components = validComponents(baseURL) else { return nil }
        let basePath = normalizedPath(components.path)
        let baseHasV1 = basePath.split(separator: "/", omittingEmptySubsequences: true).last?.lowercased() == "v1"
        var requestedPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        requestedPath = collapsingDuplicateV1("/" + requestedPath).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let requestedHasV1 = requestedPath.split(separator: "/", omittingEmptySubsequences: true).first?.lowercased() == "v1"
        let combined: String
        if baseHasV1 && requestedHasV1 {
            let withoutV1 = requestedPath.split(separator: "/", omittingEmptySubsequences: true).dropFirst().joined(separator: "/")
            combined = basePath + "/" + withoutV1
        } else if baseHasV1 {
            combined = basePath + "/" + requestedPath
        } else if requestedHasV1 {
            combined = (basePath.isEmpty ? "" : basePath + "/") + requestedPath
        } else {
            combined = (basePath.isEmpty ? "" : basePath + "/") + "v1/" + requestedPath
        }
        components.path = combined.isEmpty ? "/" : (combined.hasPrefix("/") ? combined : "/" + combined)
        if let model {
            components.queryItems = [URLQueryItem(name: "model", value: model)]
        }
        return components.url
    }

    public static func modelsURL(baseURL: URL) -> URL? {
        endpointURL(baseURL: baseURL, endpoint: .models)
    }

    public static func modelInfoURL(baseURL: URL) -> URL? {
        endpointURL(baseURL: baseURL, endpoint: .modelInfo)
    }

    public static func chatCompletionsURL(baseURL: URL) -> URL? {
        endpointURL(baseURL: baseURL, endpoint: .chatCompletions)
    }

    public static func audioTranscriptionsURL(baseURL: URL) -> URL? {
        endpointURL(baseURL: baseURL, endpoint: .audioTranscriptions)
    }

    public static func audioSpeechURL(baseURL: URL) -> URL? {
        endpointURL(baseURL: baseURL, endpoint: .audioSpeech)
    }

    public static func imagesGenerationsURL(baseURL: URL) -> URL? {
        endpointURL(baseURL: baseURL, endpoint: .imagesGenerations)
    }

    public static func imageGenerationsURL(baseURL: URL) -> URL? {
        imagesGenerationsURL(baseURL: baseURL)
    }

    public static func realtimeWebSocketURL(baseURL: URL, model: String) -> URL? {
        endpointURL(baseURL: baseURL, endpoint: .realtimeWebSocket, model: model)
    }

    private static func validComponents(_ url: URL) -> URLComponents? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme != nil,
              components.host != nil,
              components.user == nil,
              components.password == nil else {
            return nil
        }
        var clean = components
        clean.query = nil
        clean.fragment = nil
        return clean
    }

    private static func normalizedPath(_ path: String) -> String {
        var result = collapsingDuplicateV1(path)
        while result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }

    private static func collapsingDuplicateV1(_ path: String) -> String {
        let absolute = path.hasPrefix("/")
        let segments = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var result: [String] = []
        for segment in segments {
            if segment.lowercased() == "v1", result.last?.lowercased() == "v1" {
                continue
            }
            result.append(segment)
        }
        let joined = result.joined(separator: "/")
        return absolute ? "/" + joined : joined
    }
}
