import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct GeneratedImageResult: Equatable, Sendable {
    public var imageData: Data
    public var revisedPrompt: String?

    public init(imageData: Data, revisedPrompt: String? = nil) {
        self.imageData = imageData
        self.revisedPrompt = revisedPrompt
    }
}

/// Converts Markdown to a small, speakable plain-text representation. It never
/// falls back to speaking the original Markdown when sanitization removes all
/// of the useful content.
public enum MarkdownSpeechSanitizer {
    public static func sanitize(_ markdown: String) -> String {
        var value = stripThinkingBlocks(markdown)
        value = stripFencedCode(value)
        value = stripInlineCode(value)
        value = replacing(value, pattern: #"!\[[^\]]*\]\([^)]*\)"#, template: " ")
        value = replacing(value, pattern: #"!\[[^\]]*\]\[[^\]]*\]"#, template: " ")
        value = replacing(value, pattern: #"\[([^\]]+)\]\([^)]*\)"#, template: "$1")
        value = replacing(value, pattern: #"\[([^\]]+)\]\[[^\]]*\]"#, template: "$1")
        value = replacing(value, pattern: #"<[^>]+>"#, template: " ")
        value = stripMarkdownLinePrefixes(value)
        value = decodeEntities(value)
        value = value.replacingOccurrences(of: "|", with: " ")
        for marker in ["**", "__", "~~", "*", "_", "`"] {
            value = value.replacingOccurrences(of: marker, with: "")
        }
        return value.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private static func replacing(
        _ input: String,
        pattern: String,
        template: String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        return regex.stringByReplacingMatches(
            in: input,
            range: NSRange(location: 0, length: (input as NSString).length),
            withTemplate: template
        )
    }

    private static func stripThinkingBlocks(_ input: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: #"(?i)</?(think|thinking|reasoning)\b[^>]*>"#
        ) else { return input }
        let string = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: string.length))
        var result = ""
        var cursor = 0
        var depth = 0

        for match in matches {
            let range = match.range
            guard range.location >= cursor else { continue }
            if depth == 0 {
                result += string.substring(with: NSRange(location: cursor, length: range.location - cursor))
            }
            let tag = string.substring(with: range).lowercased()
            if tag.hasPrefix("</") {
                if depth > 0 { depth -= 1 }
            } else {
                depth += 1
            }
            cursor = range.location + range.length
        }
        if depth == 0 {
            result += string.substring(from: cursor)
        }
        return result
    }

    private static func stripFencedCode(_ input: String) -> String {
        let lines = input.components(separatedBy: .newlines)
        var output: [String] = []
        var fenceCharacter: Character?
        var fenceLength = 0
        var insertedOmission = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let character = fenceCharacter {
                if isFenceCloser(trimmed, character: character, minimumLength: fenceLength) {
                    fenceCharacter = nil
                    fenceLength = 0
                }
                continue
            }
            if let fence = fenceOpener(trimmed) {
                fenceCharacter = fence.character
                fenceLength = fence.length
                if !insertedOmission {
                    output.append(" ")
                    insertedOmission = true
                }
                continue
            }
            output.append(line)
        }
        return output.joined(separator: "\n")
    }

    private static func fenceOpener(_ line: String) -> (character: Character, length: Int)? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        let length = line.prefix(while: { $0 == first }).count
        guard length >= 3 else { return nil }
        return (first, length)
    }

    private static func isFenceCloser(
        _ line: String,
        character: Character,
        minimumLength: Int
    ) -> Bool {
        line.count >= minimumLength && line.allSatisfy { $0 == character }
    }

    private static func stripInlineCode(_ input: String) -> String {
        var result = ""
        var cursor = input.startIndex
        while cursor < input.endIndex,
              let opening = input[cursor...].firstIndex(of: "`") {
            result.append(contentsOf: input[cursor..<opening])
            let afterOpening = input.index(after: opening)
            guard let closing = input[afterOpening...].firstIndex(of: "`") else {
                // An unclosed inline code span is omitted through EOF.
                return result
            }
            result += " "
            cursor = input.index(after: closing)
        }
        if cursor < input.endIndex {
            result.append(contentsOf: input[cursor...])
        }
        return result
    }

    private static func stripMarkdownLinePrefixes(_ input: String) -> String {
        var output: [String] = []
        for original in input.components(separatedBy: .newlines) {
            var line = original
            line = line.replacingOccurrences(
                of: #"^\s{0,3}#{1,6}\s+"#,
                with: "",
                options: .regularExpression
            )
            line = line.replacingOccurrences(
                of: #"^\s*>\s?"#,
                with: "",
                options: .regularExpression
            )
            line = line.replacingOccurrences(
                of: #"^\s*[-+*]\s+"#,
                with: "",
                options: .regularExpression
            )
            line = line.replacingOccurrences(
                of: #"^\s*\d+[.)]\s+"#,
                with: "",
                options: .regularExpression
            )
            let tableSeparator = line.trimmingCharacters(in: .whitespaces)
            if !tableSeparator.isEmpty,
               tableSeparator.allSatisfy({ $0 == "-" || $0 == ":" || $0 == "|" || $0.isWhitespace }) {
                continue
            }
            output.append(line)
        }
        return output.joined(separator: "\n")
    }

    private static func decodeEntities(_ input: String) -> String {
        var value = input
        let entities = [
            "&nbsp;": " ", "&quot;": "\"", "&apos;": "'", "&#39;": "'",
            "&lt;": "<", "&gt;": ">", "&hellip;": "…", "&mdash;": "—",
            "&ndash;": "–", "&rsquo;": "’", "&lsquo;": "‘",
            "&ldquo;": "“", "&rdquo;": "”", "&amp;": "&"
        ]
        for (entity, replacement) in entities {
            value = value.replacingOccurrences(of: entity, with: replacement)
        }

        guard let regex = try? NSRegularExpression(pattern: #"&#(x[0-9A-Fa-f]+|[0-9]+);"#) else {
            return value
        }
        let string = value as NSString
        let matches = regex.matches(in: value, range: NSRange(location: 0, length: string.length))
        var result = ""
        var cursor = 0
        for match in matches {
            let range = match.range
            result += string.substring(with: NSRange(location: cursor, length: range.location - cursor))
            let token = string.substring(with: range)
            let number = string.substring(with: match.range(at: 1))
            let radix = number.lowercased().hasPrefix("x") ? 16 : 10
            let digits = number.lowercased().hasPrefix("x") ? String(number.dropFirst()) : number
            if let scalarValue = UInt32(digits, radix: radix), let scalar = UnicodeScalar(scalarValue) {
                result += String(Character(scalar))
            } else {
                result += token
            }
            cursor = range.location + range.length
        }
        result += string.substring(from: cursor)
        return result
    }
}

private func LAMediaJSONObject(_ data: Data) throws -> [String: Any] {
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

private func LAJSONRequest(
    config: EndpointConfiguration,
    url: URL,
    object: [String: Any]
) throws -> URLRequest {
    var request = LARequest(config: config, url: url)
    request.httpBody = try JSONSerialization.data(withJSONObject: object)
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    return request
}

private func LAWriteMultipart(
    destination: URL,
    audioFileURL: URL?,
    audioData: Data?,
    modelID: String,
    boundary: String
) throws {
    guard audioFileURL != nil || audioData != nil else {
        throw NetworkError.transportError("Missing dictation audio")
    }
    guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
        throw NetworkError.transportError("Could not create temporary multipart file")
    }
    let output = try FileHandle(forWritingTo: destination)
    defer { output.closeFile() }

    func write(_ string: String) {
        output.write(Data(string.utf8))
    }
    write("--\(boundary)\r\n")
    write("Content-Disposition: form-data; name=\"model\"\r\n\r\n")
    write("\(modelID)\r\n")
    write("--\(boundary)\r\n")
    write("Content-Disposition: form-data; name=\"file\"; filename=\"dictation.wav\"\r\n")
    write("Content-Type: audio/wav\r\n\r\n")

    if let audioFileURL {
        let input = try FileHandle(forReadingFrom: audioFileURL)
        defer { input.closeFile() }
        while true {
            let chunk = input.readData(ofLength: 64 * 1024)
            if chunk.isEmpty { break }
            output.write(chunk)
        }
    } else {
        output.write(audioData ?? Data())
    }

    write("\r\n--\(boundary)\r\n")
    write("Content-Disposition: form-data; name=\"response_format\"\r\n\r\n")
    write("json\r\n")
    write("--\(boundary)--\r\n")
}

private func LAParseTranscription(_ data: Data) throws -> String {
    if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
        guard let text = object["text"] as? String else {
            throw NetworkError.decodingFailed("Transcription response did not contain text")
        }
        return text
    }
    guard let text = String(data: data, encoding: .utf8),
          !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw NetworkError.decodingFailed("Empty transcription response")
    }
    return text.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func LAImageURL(_ value: String, baseURL: URL) -> URL? {
    if let url = URL(string: value), url.scheme != nil { return url }
    return URL(string: value, relativeTo: baseURL)?.absoluteURL
}

private func LASameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
    guard let leftScheme = lhs.scheme?.lowercased(), let rightScheme = rhs.scheme?.lowercased(),
          let leftHost = lhs.host?.lowercased(), let rightHost = rhs.host?.lowercased() else {
        return false
    }
    func port(_ url: URL, scheme: String) -> Int {
        url.port ?? (scheme == "https" ? 443 : 80)
    }
    return leftScheme == rightScheme
        && leftHost == rightHost
        && port(lhs, scheme: leftScheme) == port(rhs, scheme: rightScheme)
}

private func LADecodeBase64Image(_ value: String) -> Data? {
    var encoded = value.trimmingCharacters(in: .whitespacesAndNewlines)
    if let comma = encoded.firstIndex(of: ","),
       encoded[..<comma].lowercased().contains("base64") {
        encoded = String(encoded[encoded.index(after: comma)...])
    }
    guard let data = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters),
          !data.isEmpty else { return nil }
    return data
}

public actor MediaClient {
    private let transport: any HTTPTransport

    public init(transport: any HTTPTransport = URLSessionHTTPTransport()) {
        self.transport = transport
    }

    public func transcribe(
        config: EndpointConfiguration,
        modelID: String,
        audioFileURL: URL
    ) async throws -> String {
        try await transcribeMultipart(config: config, modelID: modelID, audioFileURL: audioFileURL)
    }

    public func transcribe(
        config: EndpointConfiguration,
        modelID: String,
        audioURL: URL
    ) async throws -> String {
        try await transcribe(config: config, modelID: modelID, audioFileURL: audioURL)
    }

    public func transcribe(
        config: EndpointConfiguration,
        modelID: String,
        fileURL: URL
    ) async throws -> String {
        try await transcribe(config: config, modelID: modelID, audioFileURL: fileURL)
    }

    public func transcribe(
        config: EndpointConfiguration,
        modelID: String,
        wavData: Data
    ) async throws -> String {
        try await transcribeMultipart(config: config, modelID: modelID, audioData: wavData)
    }

    public func transcribe(
        config: EndpointConfiguration,
        modelID: String,
        audioData: Data
    ) async throws -> String {
        try await transcribe(config: config, modelID: modelID, wavData: audioData)
    }

    private func transcribeMultipart(
        config: EndpointConfiguration,
        modelID: String,
        audioFileURL: URL? = nil,
        audioData: Data? = nil
    ) async throws -> String {
        let temporaryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LocalAIChat-\(UUID().uuidString).multipart")
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        let boundary = "----LocalAIChatBoundary-\(UUID().uuidString)"

        do {
            try LAWriteMultipart(
                destination: temporaryURL,
                audioFileURL: audioFileURL,
                audioData: audioData,
                modelID: modelID,
                boundary: boundary
            )
            guard let url = LAEndpointURL(baseURL: config.baseURL, path: "audio/transcriptions") else {
                throw NetworkError.invalidURL(config.baseURL.absoluteString)
            }
            var request = LARequest(config: config, url: url)
            request.setValue(
                "multipart/form-data; boundary=\(boundary)",
                forHTTPHeaderField: "Content-Type"
            )
            let response = try await transport.upload(for: request, fromFile: temporaryURL)
            guard LAIsHTTPSuccess(response.statusCode) else {
                throw LANetworkError(statusCode: response.statusCode, body: response.body)
            }
            return try LAParseTranscription(response.body)
        } catch let error as NetworkError {
            throw error
        } catch {
            throw LAMapTransportError(error)
        }
    }

    public func synthesizeSpeech(
        config: EndpointConfiguration,
        modelID: String,
        input: String,
        voice: String = "alloy",
        responseFormat: String? = nil
    ) async throws -> Data {
        try await speech(
            config: config,
            modelID: modelID,
            input: input,
            voice: voice,
            responseFormat: responseFormat
        )
    }

    public func synthesizeSpeech(
        config: EndpointConfiguration,
        modelID: String,
        text: String,
        voice: String = "alloy",
        responseFormat: String? = nil
    ) async throws -> Data {
        try await synthesizeSpeech(
            config: config,
            modelID: modelID,
            input: text,
            voice: voice,
            responseFormat: responseFormat
        )
    }

    public func synthesizeSpeech(
        config: EndpointConfiguration,
        modelID: String,
        markdown: String,
        voice: String = "alloy",
        responseFormat: String? = nil
    ) async throws -> Data {
        try await synthesizeSpeech(
            config: config,
            modelID: modelID,
            input: markdown,
            voice: voice,
            responseFormat: responseFormat
        )
    }

    private func speech(
        config: EndpointConfiguration,
        modelID: String,
        input: String,
        voice: String,
        responseFormat: String?
    ) async throws -> Data {
        let sanitized = MarkdownSpeechSanitizer.sanitize(input)
        if sanitized.isEmpty { return Data() }
        let requestedFormat = (responseFormat ?? "mp3").lowercased()
        guard let url = LAEndpointURL(baseURL: config.baseURL, path: "audio/speech") else {
            throw NetworkError.invalidURL(config.baseURL.absoluteString)
        }

        do {
            var request = try LAJSONRequest(
                config: config,
                url: url,
                object: [
                    "model": modelID,
                    "input": sanitized,
                    "voice": voice,
                    "response_format": requestedFormat
                ]
            )
            var response = try await transport.data(for: request)
            if requestedFormat == "mp3", [400, 415, 422].contains(response.statusCode) {
                request = try LAJSONRequest(
                    config: config,
                    url: url,
                    object: [
                        "model": modelID,
                        "input": sanitized,
                        "voice": voice,
                        "response_format": "wav"
                    ]
                )
                response = try await transport.data(for: request)
            }
            guard LAIsHTTPSuccess(response.statusCode) else {
                throw LANetworkError(statusCode: response.statusCode, body: response.body)
            }
            return response.body
        } catch let error as NetworkError {
            throw error
        } catch {
            throw LAMapTransportError(error)
        }
    }

    public func generateImage(
        config: EndpointConfiguration,
        modelID: String,
        prompt: String,
        size: String? = nil,
        responseFormat: String? = nil
    ) async throws -> GeneratedImageResult {
        guard let url = LAEndpointURL(baseURL: config.baseURL, path: "images/generations") else {
            throw NetworkError.invalidURL(config.baseURL.absoluteString)
        }
        var object: [String: Any] = ["model": modelID, "prompt": prompt, "n": 1]
        if let size { object["size"] = size }
        if let responseFormat { object["response_format"] = responseFormat }

        do {
            let request = try LAJSONRequest(config: config, url: url, object: object)
            let response = try await transport.data(for: request)
            guard LAIsHTTPSuccess(response.statusCode) else {
                throw LANetworkError(statusCode: response.statusCode, body: response.body)
            }
            let root = try LAMediaJSONObject(response.body)
            let items = (root["data"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? [root]
            var revisedPrompt = root["revised_prompt"] as? String
                ?? root["revisedPrompt"] as? String

            for item in items {
                if let revised = item["revised_prompt"] as? String ?? item["revisedPrompt"] as? String {
                    revisedPrompt = revised
                }
                if let base64 = item["b64_json"] as? String,
                   let imageData = LADecodeBase64Image(base64) {
                    return GeneratedImageResult(imageData: imageData, revisedPrompt: revisedPrompt)
                }
                if let urlString = item["url"] as? String {
                    guard let imageURL = LAImageURL(urlString, baseURL: config.baseURL) else {
                        throw NetworkError.invalidURL(urlString)
                    }
                    return try await downloadImage(
                        imageURL,
                        config: config,
                        revisedPrompt: revisedPrompt
                    )
                }
            }
            throw NetworkError.decodingFailed("Image response did not contain b64_json or url")
        } catch let error as NetworkError {
            throw error
        } catch {
            throw LAMapTransportError(error)
        }
    }

    private func downloadImage(
        _ url: URL,
        config: EndpointConfiguration,
        revisedPrompt: String?
    ) async throws -> GeneratedImageResult {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host != nil else {
            throw NetworkError.invalidURL(url.absoluteString)
        }
        // Credentials and custom headers are origin-scoped. A third-party image
        // host can be fetched without them, but never receives server secrets.
        let request: URLRequest
        if LASameOrigin(url, config.baseURL) {
            request = LARequest(config: config, url: url, method: "GET")
        } else {
            var anonymous = URLRequest(url: url)
            anonymous.httpMethod = "GET"
            request = anonymous
        }
        var authenticatedRequest = request
        authenticatedRequest.setValue("image/*", forHTTPHeaderField: "Accept")
        do {
            let response = try await transport.data(for: authenticatedRequest)
            guard LAIsHTTPSuccess(response.statusCode) else {
                throw LANetworkError(statusCode: response.statusCode, body: response.body)
            }
            guard !response.body.isEmpty else {
                throw NetworkError.decodingFailed("Downloaded image was empty")
            }
            return GeneratedImageResult(imageData: response.body, revisedPrompt: revisedPrompt)
        } catch let error as NetworkError {
            throw error
        } catch {
            throw LAMapTransportError(error)
        }
    }
}

public extension OpenAIClient {
    func transcribe(
        config: EndpointConfiguration,
        modelID: String,
        audioFileURL: URL
    ) async throws -> String {
        try await mediaClient.transcribe(config: config, modelID: modelID, audioFileURL: audioFileURL)
    }

    func transcribe(
        config: EndpointConfiguration,
        modelID: String,
        audioURL: URL
    ) async throws -> String {
        try await mediaClient.transcribe(config: config, modelID: modelID, audioURL: audioURL)
    }

    func transcribe(
        config: EndpointConfiguration,
        modelID: String,
        fileURL: URL
    ) async throws -> String {
        try await mediaClient.transcribe(config: config, modelID: modelID, fileURL: fileURL)
    }

    func transcribe(
        config: EndpointConfiguration,
        modelID: String,
        wavData: Data
    ) async throws -> String {
        try await mediaClient.transcribe(config: config, modelID: modelID, wavData: wavData)
    }

    func transcribe(
        config: EndpointConfiguration,
        modelID: String,
        audioData: Data
    ) async throws -> String {
        try await mediaClient.transcribe(config: config, modelID: modelID, audioData: audioData)
    }

    func synthesizeSpeech(
        config: EndpointConfiguration,
        modelID: String,
        input: String,
        voice: String = "alloy",
        responseFormat: String? = nil
    ) async throws -> Data {
        try await mediaClient.synthesizeSpeech(
            config: config,
            modelID: modelID,
            input: input,
            voice: voice,
            responseFormat: responseFormat
        )
    }

    func synthesizeSpeech(
        config: EndpointConfiguration,
        modelID: String,
        text: String,
        voice: String = "alloy",
        responseFormat: String? = nil
    ) async throws -> Data {
        try await mediaClient.synthesizeSpeech(
            config: config,
            modelID: modelID,
            text: text,
            voice: voice,
            responseFormat: responseFormat
        )
    }

    func synthesizeSpeech(
        config: EndpointConfiguration,
        modelID: String,
        markdown: String,
        voice: String = "alloy",
        responseFormat: String? = nil
    ) async throws -> Data {
        try await mediaClient.synthesizeSpeech(
            config: config,
            modelID: modelID,
            markdown: markdown,
            voice: voice,
            responseFormat: responseFormat
        )
    }

    func generateImage(
        config: EndpointConfiguration,
        modelID: String,
        prompt: String,
        size: String? = nil,
        responseFormat: String? = nil
    ) async throws -> GeneratedImageResult {
        try await mediaClient.generateImage(
            config: config,
            modelID: modelID,
            prompt: prompt,
            size: size,
            responseFormat: responseFormat
        )
    }
}
