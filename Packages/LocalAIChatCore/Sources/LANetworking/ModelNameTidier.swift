import Foundation

/// Produces a deterministic, human-readable suggestion without changing the
/// raw model ID used on the wire.
public enum ModelNameTidier {
    public static func tidy(_ rawID: String) -> String {
        suggestedName(rawID: rawID)
    }

    public static func tidy(rawID: String) -> String {
        tidy(rawID)
    }

    public static func suggestedName(rawID: String) -> String {
        var id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        let providerPrefixes = [
            "openai", "litellm", "ollama", "hosted_vllm", "hosted-vllm",
            "vllm", "localai", "speaches"
        ]
        let lowercasedID = id.lowercased()
        for prefix in providerPrefixes where lowercasedID.hasPrefix(prefix + "/") {
            id = String(id.dropFirst(prefix.count + 1))
            break
        }

        id = id.replacingOccurrences(of: "_", with: "-")
        let tokens = id.split(separator: "-", omittingEmptySubsequences: true).map(String.init)
        var kept: [String] = []
        var dropRest = false
        for (index, token) in tokens.enumerated() {
            let lower = token.lowercased()
            if isQuant(lower) || (index > 0 && isDate(lower)) {
                dropRest = true
                continue
            }
            if ["instruct", "instruction", "chat", "it"].contains(lower) {
                continue
            }
            if !dropRest {
                kept.append(token)
            }
        }

        var result = kept.map(cased).joined(separator: " ")
        result = result.replacingOccurrences(of: "DALL E", with: "DALL-E")
        result = result.replacingOccurrences(of: "GPT Image", with: "GPT-Image")
        return result
    }

    public static func isQuant(_ value: String) -> Bool {
        let lower = value.lowercased().replacingOccurrences(of: "_", with: "-")
        if lower.range(of: #"^(?:q[45678]|fp|bf|int)[0-9]*(?:-k(?:-m)?)?$"#, options: .regularExpression) != nil {
            return true
        }
        return ["awq", "gptq", "exl2", "nf4", "gguf"].contains(lower)
    }

    public static func isDate(_ value: String) -> Bool {
        let lower = value.lowercased()
        if lower.range(of: #"^(?:19|20)[0-9]{2}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil {
            return true
        }
        if lower.count == 4 && (lower.hasPrefix("19") || lower.hasPrefix("20")) {
            return true
        }
        if lower.count == 4, let month = Int(lower.suffix(2)), (1...12).contains(month) {
            return true
        }
        if lower.count == 6, let year = Int(lower.prefix(4)), (1900...2099).contains(year),
           let month = Int(lower.suffix(2)), (1...12).contains(month) {
            return true
        }
        return false
    }

    public static func cased(_ token: String) -> String {
        let lower = token.lowercased()
        let special: [String: String] = [
            "flux": "FLUX",
            "flux.1": "FLUX.1",
            "sd": "SD",
            "sdxl": "SDXL",
            "dall": "DALL",
            "gpt": "GPT",
            "deepseek": "DeepSeek",
            "bge": "BGE",
            "qwen3": "Qwen3",
            "whisper": "Whisper",
            "kokoro": "Kokoro",
            "llava": "LLaVA",
            "pixtral": "Pixtral"
        ]
        if let known = special[lower] {
            return known
        }
        if lower.range(of: #"^a?[0-9]+(?:\.[0-9]+)?[bm]$"#, options: .regularExpression) != nil {
            return lower.uppercased()
        }
        if lower.range(of: #"^v[0-9]+(?:\.[0-9]+)*$"#, options: .regularExpression) != nil {
            return lower
        }
        if lower.range(of: #"^(?:r|o|qwen|gemma|llama)[0-9]+$"#, options: .regularExpression) != nil {
            return lower == "qwen3" ? "Qwen3" : lower.uppercased()
        }
        return lower.prefix(1).uppercased() + lower.dropFirst()
    }
}
