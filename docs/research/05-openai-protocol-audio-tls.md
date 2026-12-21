# OpenAI-compatible backend, audio/realtime, TLS, and mock-server research

## Scope and conventions

This is an integration design for the single origin in `design/handoff/README.md`: one OpenAI-compatible base URL, optional bearer key and custom headers, and optional per-origin self-signed-certificate trust. Chat and model discovery are required; dictation, read aloud, live voice, and image generation are independently optional. The raw model ID is always retained; a tidied name is only a first-run suggestion or an explicit user rename.

The examples below distinguish the standardized wire contract from backend extensions. “Supported” means the server actually implements the route and model, not merely that a model name looks like a modality. Swift snippets are pseudocode at the boundaries where UIKit, Security, and AVFAudio need device testing; they are not a drop-in app target. No inference request is needed for discovery or route probing.

## 1. Discovery and capability detection

### 1.1 Wire schemas and backend variations

The normal OpenAI response is:

```json
{
  "object": "list",
  "data": [
    {"id": "qwen3-27b-instruct-2507-q4_k_m", "object": "model", "created": 1750000000, "owned_by": "local"},
    {"id": "whisper-large-v3-turbo", "object": "model", "created": 0, "owned_by": "local"}
  ]
}
```

The current OpenAI reference documents `id`, `created`, `object: "model"`, `owned_by`, and optional `shutdown_date`; clients must ignore unknown fields. vLLM's `ModelCard` additionally has `root`, `parent`, `max_model_len`, and `permission`, with `owned_by: "vllm"` and `object: "list"`/`data`: https://github.com/vllm-project/vllm/blob/main/vllm/entrypoints/serve/engine/protocol.py . LocalAI and Speaches generally expose the same `/v1/models` shape; Speaches also documents aliases such as `whisper-1` and `tts-1`: https://speaches.ai/usage/model-discovery/ .

Ollama is different when addressed natively. `GET /api/tags` returns `models`, not `data`:

```json
{
  "models": [{
    "name": "qwen3:27b-instruct",
    "model": "qwen3:27b-instruct",
    "modified_at": "2025-07-01T00:00:00Z",
    "size": 16000000000,
    "digest": "sha256:...",
    "details": {"format": "gguf", "family": "qwen3", "parameter_size": "27.0B", "quantization_level": "Q4_K_M"}
  }]
}
```

See https://docs.ollama.com/api/tags and https://github.com/ollama/ollama/blob/main/docs/api.md . Ollama `/api/show` can additionally expose `capabilities` and `model_info`; those are model metadata, not a reason to run inference. A native Ollama server is therefore a discovery fallback, while the app's normal request path still needs an OpenAI-compatible proxy such as LiteLLM.

LiteLLM has two related but differently shaped metadata routes. Both `/model/info` and `/v1/model/info` return a `data` array of deployment objects. Each object can contain `model_name`, `litellm_params`, and nested `model_info`; the nested object can contain `mode`, `supports_vision`, `supports_function_calling`, `supports_reasoning`, context/pricing fields, and deployment IDs. `litellm_params.model` is the upstream routing ID, not the public model name to send back to the client. The route and response are visible in https://github.com/BerriAI/litellm/blob/main/litellm/proxy/proxy_server.py (search `model_info_v1`) .

```json
{
  "data": [{
    "model_name": "qwen3-27b",
    "litellm_params": {"model": "hosted_vllm/qwen3-27b", "api_base": "http://internal/v1"},
    "model_info": {
      "mode": "chat",
      "supports_vision": true,
      "supports_function_calling": true,
      "supports_reasoning": true,
      "max_input_tokens": 131072
    }
  }]
}
```

`/model_group/info` is useful when the gateway exposes flattened group capabilities instead. Its entries have `model_group`, `providers`, `mode`, `supports_vision`, `supports_function_calling`, `supports_parallel_function_calling`, and `supported_openai_params`; see the same LiteLLM source, `model_group_info`. Do not require either route: a 404 is normal for non-LiteLLM servers, and a missing boolean is unknown, not false.

Speaches has an optional, non-standard `GET /v1/registry?task=automatic-speech-recognition` or `task=text-to-speech`. Its `data[].id` values can supplement ID heuristics, but registry entries are not necessarily downloaded/installed models; intersect them with `/v1/models`: https://speaches.ai/usage/model-discovery/ .

### 1.2 Tolerant Swift model

Use a small `JSONValue` enum for extension dictionaries rather than force-casting `[String: Any]`. Set `JSONDecoder.keyDecodingStrategy = .convertFromSnakeCase`; it ignores unknown keys by default, and `decodeIfPresent` is important because `false` and “absent” have different meanings.

```swift
struct ModelListWire: Decodable {
    let object: String?
    let data: [ModelSummary]?
    let models: [OllamaSummary]?
}
struct ModelSummary: Decodable {
    let id: String?
    let object: String?
    let created: Int64?
    let ownedBy: String?
    let root: String?
    let maxModelLen: Int?
}
struct OllamaSummary: Decodable {
    let name: String?
    let model: String?
    let details: OllamaDetails?
}
struct OllamaDetails: Decodable {
    let family: String?
    let parameterSize: String?
    let quantizationLevel: String?
}
struct LiteLLMInfoEntry: Decodable {
    let modelName: String?
    let litellmParams: [String: JSONValue]?
    let modelInfo: [String: JSONValue]?
}
struct ModelCapabilities {
    var chat = false
    var dictation = false
    var readAloud = false
    var liveVoice = false
    var images = false
    var vision: Bool?
    var tools: Bool?
    var reasoning: Bool?
    var hidden = false
}
```

Decode `data` first, then `models` for Ollama. Normalize `name`/`model` to the raw ID, and merge metadata by public `model_name`/`model_group`, not by upstream `litellm_params.model`. Never persist `api_base`, `api_key`, or other `litellm_params` values from a metadata response.

### 1.3 Capability precedence and fallback heuristics

Use independent flags; a model can be chat + vision + reasoning, or STT + live transcription. The merge order is:

1. Explicit user override (`yes`, `no`, or `unset`).
2. Explicit server boolean/metadata (`supports_vision`, `supports_function_calling`, `supports_reasoning`, `mode`).
3. ID heuristic below.
4. Unknown; never treat an absent field as a negative capability.

`mode` maps conservatively: `chat`/`completion` -> chat, `embedding`/`rerank` -> hidden for this app, and audio/image modes only when the corresponding route is also known. `supported_openai_params` containing `tools` or `reasoning_effort` is supporting evidence, not a substitute for a successful request. Hidden is a presentation flag and does not make a model unusable by ID.

Apply these case-insensitive rules after removing a known provider prefix and normalizing `_` to `-`. Match tokens or the explicitly requested substring patterns; do not use unbounded `contains("live")` for unrelated words such as “living”.

| Primary class | Rule | Result |
|---|---|---|
| Hidden | `*embed*`, `*rerank*`, `bge*`, `nomic-embed*` | Hidden from model menu; no chat button |
| Dictation | `whisper*`, `faster-whisper*`, `parakeet*`, `stt*` | Dictation candidate |
| Read aloud | `kokoro*`, `tts*`, `orpheus*`, `piper*` | Read-aloud candidate |
| Images | `flux*`, `sd*`, `dall-e*`, `gpt-image*`, `z-image*`, `qwen-image*` | Image-generation candidate |
| Live voice | `*realtime*`, `*live*` | Live-voice candidate, unless a more specific STT/TTS/image class wins |
| Reasoning hint | token `r1`, `qwq`, `o1`, `o3`, `o4`, `thinking`, `reasoner` | `reasoning = true` hint |
| Vision hint | token/prefix `vl`, `vlm`, `vision`, `4o`, `pixtral`, `llava`, `gemma-3`, `qwen3` | `vision = true` hint only |
| Default | no special rule | Chat candidate; other flags unknown |

Precedence for the primary class is hidden, then the specific STT/TTS/image rules, then live voice, then chat. Thus `whisper-realtime` remains dictation rather than becoming a full-duplex voice model. Reasoning and vision are hints and can coexist with any primary class. An explicit server `supports_vision: false` must beat the `qwen3`/`4o` heuristic.

### 1.4 Deterministic display-name tidying

The following token algorithm is intentionally small and testable. It removes provider prefixes, quantisation/date/instruction suffixes, and then applies a fixed casing dictionary. It does not rename the stored raw ID.

```swift
enum ModelNameTidier {
    static let providerPrefixes = ["openai", "litellm", "ollama", "hosted_vllm", "vllm", "localai", "speaches"]
    static let special = [
        "flux": "FLUX", "flux.1": "FLUX.1", "sd": "SD", "sdxl": "SDXL",
        "dall": "DALL", "gpt": "GPT", "deepseek": "DeepSeek", "bge": "BGE",
        "qwen3": "Qwen3", "whisper": "Whisper", "kokoro": "Kokoro"
    ]

    static func suggestedName(rawID: String) -> String {
        var id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in providerPrefixes where id.lowercased().hasPrefix(prefix + "/") {
            id = String(id.dropFirst(prefix.count + 1)); break
        }
        id = id.replacingOccurrences(of: "_", with: "-")
        let tokens = id.split(separator: "-", omittingEmptySubsequences: true).map(String.init)
        var kept: [String] = [], dropRest = false
        for (index, token) in tokens.enumerated() {
            let lower = token.lowercased()
            if isQuant(lower) || (index > 0 && isDate(lower)) { dropRest = true; continue }
            if ["instruct", "instruction", "chat", "it"].contains(lower) { continue }
            if !dropRest { kept.append(token) }
        }
        var result = kept.map(cased).joined(separator: " ")
        // Multi-word brand tokens are split on '-'; normalize them after casing.
        result = result.replacingOccurrences(of: "DALL E", with: "DALL-E")
        result = result.replacingOccurrences(of: "GPT Image", with: "GPT-Image")
        return result
    }

    static func isQuant(_ s: String) -> Bool {
        s.range(of: #"^(q[45678]|fp|bf|int)[0-9]*$"#, options: .regularExpression) != nil
        || ["awq", "gptq", "exl2", "nf4", "gguf"].contains(s)
    }
    static func isDate(_ s: String) -> Bool {
        // YYYY, the common YYMM snapshot suffix (for example 2507), and YYYYMM.
        if s.count == 4 && (s.hasPrefix("19") || s.hasPrefix("20")) { return true }
        if s.count == 4, let month = Int(s.suffix(2)), (1...12).contains(month) { return true }
        if s.count == 6, let year = Int(s.prefix(4)), (1900...2099).contains(year),
           let month = Int(s.suffix(2)), (1...12).contains(month) { return true }
        return false
    }
    static func cased(_ token: String) -> String {
        let lower = token.lowercased()
        if let known = special[lower] { return known }
        if lower.range(of: #"^[0-9]+(?:\.[0-9]+)?[bm]$"#, options: .regularExpression) != nil {
            return lower.uppercased()
        }
        if lower.range(of: #"^v[0-9]+(?:\.[0-9]+)*$"#, options: .regularExpression) != nil {
            return lower // v3, v3.1, not V3
        }
        if lower.range(of: #"^(r|o|qwen|gemma|llama)[0-9]+$"#, options: .regularExpression) != nil {
            return lower == "qwen3" ? "Qwen3" : lower.uppercased()
        }
        return lower.prefix(1).uppercased() + lower.dropFirst()
    }
}
```

Required unit cases (and useful extra cases) are:

| Raw ID | Expected suggestion |
|---|---|
| `qwen3-27b-instruct-2507-q4_k_m` | `Qwen3 27B` |
| `openai/whisper-large-v3-turbo` | `Whisper Large v3 Turbo` |
| `kokoro-82m` | `Kokoro 82M` |
| `flux.1-dev-fp8` | `FLUX.1 Dev` |
| `deepseek-r1-7b` | `DeepSeek R1 7B` |
| `sdxl-turbo` | `SDXL Turbo` |
| `gpt-4o-mini` | `GPT 4o Mini` |
| `dall-e-3` | `DALL-E 3` |
| `gpt-image-1.5` | `GPT-Image 1.5` |

The required four examples are exact; the additional rows pin the brand-casing and multi-word-brand rules. Add tests for `faster-whisper-large-v3`, `nomic-embed-text`, and an ID with no suffixes.

### 1.5 Probe optional routes without inference or false failures

Never probe with `POST /v1/chat/completions`, a one-token audio request, or an image generation. Those consume inference and can create duplicate work. Use this state machine instead:

| Probe/result | Meaning and UI action |
|---|---|
| `GET /v1/models` 2xx with valid list | Connected; required discovery succeeded |
| `GET /model/info`, `/v1/model/info`, `/model_group/info` 2xx | Metadata available; merge it; cache for 5 minutes |
| Metadata 404/405/501 | Not implemented; use ID heuristics; cache negative result for 60 seconds |
| Metadata 401/403 | Reachable but unauthorized; show connection/auth error, not “feature absent” |
| Metadata 5xx or timeout | Unknown/unhealthy; retry later with backoff; do not hide every feature |
| `OPTIONS` or `HEAD` on an optional route returns 2xx/204 | Route reached; mark reachable, not proven model-ready |
| Optional route 404/501 | Unsupported; hide that feature after a candidate was found |
| Optional route 405 | Route may exist but does not implement the probe method; mark unknown, not unsupported |
| Optional route 400/422 | Route exists but probe/request was invalid; mark reachable/unknown, never “dead” |
| Optional route 401/403/429/5xx/timeout | Reachable but auth, rate-limit, or health unknown; do not permanently hide |

There is no universal safe POST probe for STT, TTS, images, or realtime. For realtime only, a WebSocket handshake followed by `session.created`/`session.updated` and immediate close, without sending audio, is a useful optional probe. For the other routes, prefer an explicit gateway `GET /v1/capabilities` extension if the operator provides one. Otherwise keep the feature in `unknown` and hide its control until a safe probe or an explicit user override succeeds; do not show a dead button. The mock server should implement `OPTIONS`/`HEAD` with 204 for every route it supports so automated tests can exercise the “reachable” state.

Cache probes per origin + route + model, with at most one in-flight request. Use a 2–4 second probe timeout, separate from the longer inference timeout. A failed first real use is also evidence: 404/501 or a repeated 5xx/timeout can move that feature to partial failure and hide only its control, with a background safe re-check. Do not automatically retry a generation or transcription POST after a timeout because the server may have completed it.

## 2. Chat and vision streaming

### 2.1 Request and SSE framing

A normal request is `POST /v1/chat/completions` with `model`, `messages`, and `stream: true`. User content can be a string or an array of parts. Omit optional sampling, reasoning, tool, and usage fields unless the selected model/metadata supports them; parameter names such as `max_tokens` versus `max_completion_tokens` vary by backend.

```json
{
  "model": "qwen3-27b",
  "stream": true,
  "messages": [{"role": "user", "content": "Hello"}]
}
```

A chunk has `choices[].delta.content`, `choices[].delta.reasoning_content`, or `choices[].delta.reasoning`, plus `finish_reason`; the final chunk may have empty `choices` and usage. Errors can be non-200 JSON, a JSON body on a 200 response, or an `error` object inside a SSE `data:` event. Accept `{"error":{"message":...}}`, `{"error":"..."}`, FastAPI `{"detail":...}`, and plain text, but bound error bodies to 64 KiB and never log authorization/custom headers.

`URLSession.bytes(for:)` yields arbitrary `UInt8` chunks, not lines and not necessarily UTF-8 character boundaries. Implement a byte-buffered SSE decoder rather than splitting each chunk on `\n`:

```swift
struct SSEEvent { var name = "message"; var dataLines: [String] = [] }
final class SSEDecoder {
    private var bytes = Data()
    private var event = SSEEvent()
    func consume(_ chunk: [UInt8]) throws -> [SSEEvent] {
        bytes.append(contentsOf: chunk)
        var result: [SSEEvent] = []
        // Scan raw bytes for CR, LF, or CRLF. Decode a complete line as UTF-8;
        // this preserves a multi-byte character split across network chunks.
        while let end = firstLineEnd(in: bytes) {
            if end.lineStart > 65_536 { throw SSEError.lineTooLong }
            let lineData = bytes.prefix(upTo: end.lineStart)
            bytes.removeSubrange(..<end.nextLineStart)
            guard let line = String(data: lineData, encoding: .utf8) else {
                throw SSEError.invalidUTF8
            }
            result.append(contentsOf: consumeLine(line))
        }
        if bytes.count > 65_536 { throw SSEError.lineTooLong }
        return result
    }
    func consumeLine(_ line: String) -> [SSEEvent] {
        if line.isEmpty { return dispatchIfNeeded() }
        if line.hasPrefix(":") { return [] } // keep-alive comment
        let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let field = String(parts[0])
        var value = parts.count == 2 ? String(parts[1]) : ""
        if value.hasPrefix(" ") { value.removeFirst() } // one optional space
        switch field {
        case "data": event.dataLines.append(value)
        case "event": event.name = value
        case "id", "retry": break // not needed by this client
        default: break
        }
        return []
    }
    func dispatchIfNeeded() -> [SSEEvent] {
        guard !event.dataLines.isEmpty else { event = SSEEvent(); return [] }
        let result = SSEEvent(name: event.name, dataLines: event.dataLines)
        event = SSEEvent()
        return [result]
    }
    func finish() throws -> [SSEEvent] {
        if !bytes.isEmpty {
            guard let line = String(data: bytes, encoding: .utf8) else { throw SSEError.invalidUTF8 }
            bytes.removeAll()
            return consumeLine(line) + dispatchIfNeeded()
        }
        return dispatchIfNeeded()
    }
}
```

For each dispatched event, join `dataLines` with `\n` exactly as the SSE specification requires. Ignore blank events and comments. Recognize CR, LF, and CRLF (the WHATWG event-stream grammar permits all three), strip an initial UTF-8 BOM, and cap line/event sizes. At EOF, flush a final nonempty data event for compatibility with servers that omit the last blank line; do not emit an empty event.

The request loop is:

```swift
let (byteStream, response) = try await session.bytes(for: request)
guard let http = response as? HTTPURLResponse else { throw BackendError.badResponse }
guard (200..<300).contains(http.statusCode) else {
    let body = try await boundedData(from: byteStream, limit: 65_536)
    throw BackendError.fromHTTP(http.statusCode, body)
}
let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
if contentType.contains("json") {
    // Non-SSE fallback: read one bounded JSON completion and handle it once.
    let body = try await boundedData(from: byteStream, limit: 1_048_576)
    guard let object = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
        throw BackendError.invalidJSONObject
    }
    try deltaHandler(object)
    return
}
guard contentType.hasPrefix("text/event-stream") else { throw BackendError.unexpectedContentType }
let decoder = SSEDecoder()
func handle(_ event: SSEEvent) throws -> Bool { // true means [DONE]
    let payload = event.dataLines.joined(separator: "\n")
    if payload.trimmingCharacters(in: .whitespaces) == "[DONE]" { return true }
    guard let object = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else {
        throw BackendError.invalidJSONObject
    }
    if let error = object["error"] { throw BackendError.streamError(error) }
    try deltaHandler(object)
    return false
}
for try await byte in byteStream {
    for event in try decoder.consume([byte]) {
        if try handle(event) { return }
    }
}
for event in try decoder.finish() {
    if try handle(event) { return }
}
```

The pseudocode deliberately shows the byte loop; an implementation can batch chunks for efficiency while preserving the same buffer. If a 200 response is ordinary JSON rather than SSE, decode one non-streaming completion as a fallback. A mid-stream `error` object must terminate the stream even if earlier text was delivered; preserve the partial reply and mark it incomplete. Stop/cancel must cancel the URL task, not merely stop appending UI text.

Sources: OpenAI chat reference https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create.md , streaming events https://developers.openai.com/api/reference/resources/chat/subresources/completions/streaming-events.md , MDN SSE guide https://developer.mozilla.org/en-US/docs/Web/API/Server-sent_events/Using_server-sent_events , and event grammar https://html.spec.whatwg.org/multipage/server-sent-events.html#parsing-an-event-stream .

### 2.2 Reasoning extraction and elapsed timer

Support all observed spellings without concatenating duplicates:

- `delta.reasoning_content`: DeepSeek and LiteLLM's standardized response (LiteLLM documents this from v1.63.0): https://docs.litellm.ai/docs/reasoning_content .
- `delta.reasoning`: current vLLM `DeltaMessage`; current vLLM also normalizes deprecated request-side `reasoning_content` to `reasoning`: https://github.com/vllm-project/vllm/blob/main/vllm/entrypoints/generate/base/protocol.py and https://github.com/vllm-project/vllm/blob/main/vllm/entrypoints/openai/chat_completion/protocol.py .
- `delta.reasoning` on proxies such as OpenRouter, when present as a string. If a proxy sends an object, accept its `text`/`content` string only.
- Inline `<think>...</think>`, `<reasoning>...</reasoning>`, and `<thinking>...</thinking>` inside `delta.content`. Tags can be split at any byte/character boundary, including `<th` + `ink>`.

Use a state machine with `.content` and `.thinking` modes and a small pending buffer. Explicit reasoning fields take precedence for that delta. For inline content, emit safe text to the current mode, recognize complete tags, and retain only a suffix that could be the beginning of a tag. Unknown `<...>` text is emitted literally; an unclosed thinking block is closed at stream end and never leaks into the visible answer.

```swift
enum ReasoningMode { case content, thinking }
struct ReasoningParser {
    var mode: ReasoningMode = .content
    var pending = ""
    var thinkingStartedAt: Date?
    var thinkingSeconds = 0.0

    mutating func consume(_ delta: String, emit: (ReasoningMode, String) -> Void) {
        pending += delta
        let tags = ["<think>", "</think>", "<reasoning>", "</reasoning>", "<thinking>", "</thinking>"]
        while let found = pending.firstIndex(of: "<") {
            if found > pending.startIndex {
                emit(mode, String(pending[..<found]))
                pending = String(pending[found...])
            }
            let lt = pending.startIndex
            guard let gt = pending[lt...].firstIndex(of: ">") else {
                // Retain a possible partial tag, bounded to prevent a plain '<' from growing forever.
                if pending.count - pending.distance(from: pending.startIndex, to: lt) > 64 {
                    emit(mode, String(pending[lt...])); pending = ""
                }
                return
            }
            let tag = String(pending[lt...gt])
            if ["<think>", "<reasoning>", "<thinking>"].contains(tag) {
                if mode == .content { thinkingStartedAt = Date() }
                mode = .thinking
            } else if ["</think>", "</reasoning>", "</thinking>"].contains(tag) {
                if mode == .thinking, let start = thinkingStartedAt {
                    thinkingSeconds += Date().timeIntervalSince(start); thinkingStartedAt = nil
                }
                mode = .content
            } else { emit(mode, tag) }
            pending = String(pending[pending.index(after: gt)...])
        }
        // Retain only a suffix that is a prefix of a possible tag.
        let maxKeep = min(pending.count, tags.map(\.count).max() ?? 0)
        var keep = 0
        if maxKeep > 0 {
            keep = (1...maxKeep).reversed().first { length in
                let suffix = String(pending.suffix(length))
                return tags.contains { $0.hasPrefix(suffix) }
            } ?? 0
        }
        if keep > 0 { emit(mode, String(pending.dropLast(keep))); pending = String(pending.suffix(keep)) }
        else { emit(mode, pending); pending = "" }
    }
    mutating func finish() {
        if mode == .thinking, let start = thinkingStartedAt {
            thinkingSeconds += Date().timeIntervalSince(start); thinkingStartedAt = nil
        }
        mode = .content; pending = ""
    }
}
```

Extract an explicit field before inline content, preferring `reasoning_content` over `reasoning` if both are present:

```swift
func explicitReasoning(_ delta: [String: Any]) -> String? {
    for key in ["reasoning_content", "reasoning"] {
        if let text = delta[key] as? String, !text.isEmpty { return text }
        if let object = delta[key] as? [String: Any] {
            if let text = object["text"] as? String, !text.isEmpty { return text }
            if let text = object["content"] as? String, !text.isEmpty { return text }
        }
    }
    return nil
}
```

Start the elapsed clock only on the content -> thinking transition (or the first explicit reasoning delta), not on every token. Stop it on thinking -> content and at stream end; accumulate multiple blocks. Drive “Thought for 14s” from a monotonic clock/Timer, not from token count. Keep reasoning out of the ordinary assistant text sent as the next user-visible message. If a provider requires provider-specific thinking blocks for tool history, preserve them separately rather than blindly reserializing them; LiteLLM documents that Anthropic tool calls can require `thinking_blocks`.

### 2.3 Vision and file attachments

For a vision-enabled model, resize before base64 encoding. HEIC is an iOS input format, not a universal backend input format: decode with `UIImage`, normalize orientation, and convert to JPEG. A conservative app policy is max dimension 2048 px, JPEG quality 0.85, no upscaling, and a 2 MB target per image; reduce to 1536 px/0.70 if necessary. This is an app limit, not a claim that every backend has the same limit. OpenAI's current vision guide documents model-specific resize/patch rules and data URLs: https://developers.openai.com/api/docs/guides/images-vision.md .

```swift
func jpegDataURL(image: UIImage) -> String? {
    let maxSide: CGFloat = 2048
    let scale = min(1, maxSide / max(image.size.width, image.size.height))
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let renderer = UIGraphicsImageRenderer(size: size)
    let normalized = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    guard let jpeg = normalized.jpegData(compressionQuality: 0.85), jpeg.count <= 2_000_000 else { return nil }
    return "data:image/jpeg;base64," + jpeg.base64EncodedString()
}
```

The request part is exactly the OpenAI-compatible shape:

```json
[
  {"type": "text", "text": "What is in this image?"},
  {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64,...", "detail": "auto"}}
]
```

Omit `detail` for backends that do not implement it. Do not send HEIC bytes or an arbitrary local file URL. For plain text, decode UTF-8 and append a labelled text part. For PDF, use PDFKit `PDFDocument`/`PDFPage.string`, cap pages and extracted characters (for example 20 pages/100,000 characters), and add page markers. If extraction fails, show an attachment error rather than sending an unreadable file. Only use native `file` content parts when the selected backend explicitly supports them.

## 3. Dictation / STT

### 3.1 Audio session, recording format, and waveform

Request microphone permission, then configure a dictation session separately from live voice:

```swift
let session = AVAudioSession.sharedInstance()
try session.setCategory(.playAndRecord,
                        mode: .default,
                        options: [.defaultToSpeaker, .allowBluetoothHFP])
try session.setActive(true)
recorder.isMeteringEnabled = true
```

`AVAudioRecorder` can write 16 kHz mono AAC in an `.m4a` file:

```swift
[.AVFormatIDKey: kAudioFormatMPEG4AAC,
 .AVSampleRateKey: 16_000,
 .AVNumberOfChannelsKey: 1,
 .AVEncoderAudioQualityKey: AVAudioQualityHigh]
```

For the most conservative self-hosted Whisper/LocalAI/Speaches path, use 16 kHz mono 16-bit PCM WAV instead:

```swift
[.AVFormatIDKey: kAudioFormatLinearPCM,
 .AVSampleRateKey: 16_000,
 .AVNumberOfChannelsKey: 1,
 .AVLinearPCMBitDepthKey: 16,
 .AVLinearPCMIsBigEndianKey: false,
 .AVLinearPCMIsFloatKey: false,
 .AVLinearPCMIsNonInterleaved: false]
```

OpenAI explicitly accepts `flac`, `mp3`, `mp4`, `mpeg`, `mpga`, `m4a`, `ogg`, `wav`, and `webm`, with an extension-bearing filename and appropriate content type: https://developers.openai.com/api/reference/resources/audio/subresources/transcriptions/methods/create.md . LocalAI says its input supports the formats supported by `ffmpeg`: https://localai.io/docs/models/capabilities/audio/audio-to-text/ . Speaches documents WAV upload: https://speaches.ai/usage/speech-to-text/ . LiteLLM's `audio_transcriptions` route reads the uploaded file and assigns `file_object.name = file.filename` before routing, so the extension and MIME type matter: https://github.com/BerriAI/litellm/blob/main/litellm/proxy/proxy_server.py . Therefore WAV PCM is the default compatibility choice; M4A AAC is a smaller optional choice after testing the actual gateway. Do not claim universal AAC support—Speaches explicitly does not support `opus` or `aac` **output** formats, and backend ffmpeg builds differ.

Enable metering and sample at 30–60 Hz:

```swift
recorder.updateMeters()
let db = recorder.averagePower(forChannel: 0) // -160...0 dBFS
let level = max(0, min(1, (db + 60) / 60))   // display normalization only
```

Maintain a ring of about 48 smoothed bars; map level to bar height with a minimum visible bar for silence. Apple documents `updateMeters()` before `averagePower(forChannel:)` and the -160...0 dBFS range: https://developer.apple.com/documentation/avfaudio/avaudiorecorder/averagepower(forchannel:) . Do not treat dB as linear amplitude.

### 3.2 Multipart upload and response

Stop the recorder before upload. Send `model`, `file`, and `response_format=json`; optionally send a user-selected ISO-639-1 `language`, but do not send `stream=true` because the design handoff requires a non-streaming dictation flow and many Whisper implementations ignore or reject it.

```text
POST /v1/audio/transcriptions
Content-Type: multipart/form-data; boundary=----LocalAIChatBoundary

------LocalAIChatBoundary
Content-Disposition: form-data; name="model"

whisper-large-v3-turbo
------LocalAIChatBoundary
Content-Disposition: form-data; name="file"; filename="dictation.wav"
Content-Type: audio/wav

<raw WAV bytes>
------LocalAIChatBoundary
Content-Disposition: form-data; name="response_format"

json
------LocalAIChatBoundary--
```

Build the multipart body in a temporary file and use `URLSession.upload(for:fromFile:)` rather than loading a long recording into memory. Use `dictation.wav` + `audio/wav` for PCM, or `dictation.m4a` + `audio/mp4` for AAC. Accept a JSON object with `text`, and tolerate a plain-text response from a nonconforming backend. Delete the temporary recording after success or cancellation.

Error classification is feature-scoped:

| Result | Action |
|---|---|
| 404/501 | Mark dictation unavailable; hide mic; one-time dismissible notice; safe background re-check |
| 5xx or STT-only timeout | Partial failure; hide mic while chat remains usable; retry with backoff |
| Network failure affecting chat too | Global offline banner and queued messages; hide mic/live/image controls |
| 400/422 | Request/model/format error; show a useful error and try WAV/settings, not a permanent hide |
| 401/403 | Authentication/authorization error; do not mislabel it as missing STT |
| 429 | Temporary rate limit; show retry, do not permanently hide |

## 4. Read aloud / TTS

### 4.1 Request, voices, and formats

`POST /v1/audio/speech` takes JSON `model`, `input`, `voice`, and optionally `response_format`, `speed`, and `instructions`. OpenAI currently documents `mp3`, `opus`, `aac`, `flac`, `wav`, and `pcm`; MP3 is the default and WAV/PCM are lower-latency choices: https://developers.openai.com/api/reference/resources/audio/subresources/speech/methods/create.md . Speaches supports MP3 and WAV but explicitly not Opus/AAC: https://speaches.ai/usage/text-to-speech/ . Start with `mp3`, fall back to `wav` for a backend that rejects it, and only offer `aac` after a device/backend test. Do not automatically repeat a speech POST after a timeout.

There is no universal voice-list endpoint across these self-hosted servers. Use suggestions plus a freeform voice ID field:

- OpenAI built-ins include `alloy`, `ash`, `ballad`, `coral`, `echo`, `fable`, `onyx`, `nova`, `sage`, `shimmer`, `verse`, `marin`, and `cedar`, with model-dependent availability.
- Speaches/Kokoro commonly uses `af_heart`; its docs show that exact default voice.
- Piper and custom gateways use model-specific voice IDs. Leave the field editable rather than inventing a list.

Use a string voice value for maximum compatibility. Current OpenAI also permits a custom voice object `{ "id": "voice_..." }`, but do not send that object to older gateways. If the server supplies voice metadata, merge it; otherwise default to `alloy` for OpenAI-like TTS and `af_heart` for Kokoro/Speaches, while allowing the user to replace it.

### 4.2 Sanitize before speaking

Use a `SpeechSanitizer` before every TTS request. Remove complete and unclosed `<think>`, `<reasoning>`, and `<thinking>` blocks; remove fenced code blocks and inline code; remove HTML tags and image syntax; turn links into their labels; remove heading/bullet/table punctuation and Markdown emphasis; decode HTML entities; collapse whitespace. Preserve sentence boundaries and numbers. Split the result at sentence boundaries into chunks of roughly 500–1,000 characters, and enforce the backend's input limit (OpenAI currently documents 4096 characters). Never speak raw reasoning or source code.

```swift
struct SpeechChunk { let text: String; let index: Int }
func chunksForSpeech(markdown: String) -> [SpeechChunk] {
    // Pseudocode: stripThinkingBlocks -> stripCodeFences -> markdownToPlainText
    // -> decodeEntities -> collapseWhitespace -> sentenceSplit(maxCharacters: 1000)
    // Return empty array for an empty result; never send the original markdown as fallback.
    []
}
```

Test unclosed thinking tags, tags split across streamed deltas, nested code fences, links, and a long answer with no sentence punctuation.

### 4.3 Playback, progress, and interruptions

For a completely downloaded file, `AVAudioPlayer` is sufficient for play/pause/seek and `currentTime`/`duration`. For streamed or large audio, use `AVPlayer`/`AVPlayerItem`, a periodic time observer, and `playbackStalled` handling. Write the response to a temporary file with the correct extension, then play that file; do not pass an error JSON body to the player.

Use `.playback` for TTS-only playback (or coordinate `.playAndRecord` if another feature is active). On `AVAudioSession.interruptionNotification`, pause playback/recording and stop the engine when appropriate. On `.ended`, reactivate the session and resume only if the user had requested playback and the interruption options permit it. Observe `AVAudioSession.routeChangeNotification`; on a route change, rebuild the player/converter and re-resolve formats instead of continuing with stale hardware assumptions. If background audio is not explicitly enabled, pause when the app backgrounds; continuous microphone streaming requires a deliberate background-audio entitlement and testing.

The mini player needs play/pause, seek, elapsed/total time, and dismiss/stop. Stop and delete the temporary file on dismiss. A 404/501 or repeated 5xx/timeout is a read-aloud partial failure, not a global chat failure; 400 for an unsupported voice/format should reopen voice settings rather than permanently hiding TTS.

## 5. Live voice / Realtime

### 5.1 WebSocket protocol and GA/beta compatibility

The legacy OpenAI Realtime WebSocket URL is `wss://HOST/v1/realtime?model=MODEL`, with `Authorization: Bearer ...`; the beta compatibility header was `OpenAI-Beta: realtime=v1`. The current GA guide says to remove that header, use `session.type`, nested `session.audio.output`, and newer event names, and recommends ephemeral client credentials/WebRTC for browser/mobile clients: https://developers.openai.com/api/docs/guides/realtime.md and https://developers.openai.com/api/docs/guides/voice-websockets.md?api=realtime . A native self-hosted client can use its configured bearer key where the gateway supports it; do not put a long-lived cloud key in a browser or log it.

Support two explicit protocol profiles rather than guessing from one event:

| Area | Legacy beta / Speaches-style | Current GA |
|---|---|---|
| Session update | `session.update` with `input_audio_format`, `output_audio_format`, `input_audio_transcription`, `turn_detection` | `session.update` with `session.type: "realtime"`, `audio.input.format`, `audio.output`, `audio.input.turn_detection` |
| Input audio | `input_audio_buffer.append` with base64 PCM | Same event name and base64 raw audio |
| Output audio | Older `response.audio.delta`; later beta `response.output_audio.delta` | `response.output_audio.delta` |
| Transcripts | `response.audio_transcript.delta` / `conversation.item.input_audio_transcription.delta` depending version | `response.output_audio_transcript.delta` and `conversation.item.input_audio_transcription.delta` |
| Barge-in | `input_audio_buffer.speech_started`, `response.cancel` where supported | Same events; GA VAD also has `interrupt_response` |
| Auth/header | Beta header commonly required by older examples | No `OpenAI-Beta` header; ephemeral client secret flow for cloud browser/mobile |

Current GA session update example (24 kHz mono PCM16 is the Realtime audio format):

```json
{
  "type": "session.update",
  "session": {
    "type": "realtime",
    "audio": {
      "input": {
        "format": {"type": "audio/pcm", "rate": 24000},
        "turn_detection": {"type": "server_vad", "threshold": 0.5, "prefix_padding_ms": 300, "silence_duration_ms": 500, "interrupt_response": true}
      },
      "output": {"format": {"type": "audio/pcm", "rate": 24000}, "voice": "alloy"}
    }
  }
}
```

The current reference places transcription under `audio.input.transcription`; use that GA location, not the legacy top-level `input_audio_transcription`, when sending GA:

```json
{"type":"session.update","session":{"type":"realtime","audio":{"input":{"format":{"type":"audio/pcm","rate":24000},"transcription":{"model":"gpt-realtime-whisper"}}}}}
```

Legacy payloads use `input_audio_format: "pcm16"`, `output_audio_format: "pcm16"`, and top-level `input_audio_transcription`. Do not send both shapes blindly; select a profile from the server's `session.created`/error response or an explicit backend setting, and wait for `session.updated` before streaming audio. Audio appends have no acknowledgement. `input_audio_buffer.commit` is needed for manual turns; server VAD normally commits automatically.

Relevant event schemas are in https://developers.openai.com/api/reference/resources/realtime/client-events.md and https://developers.openai.com/api/reference/resources/realtime/server-events.md . Handle `error` events, `session.created`/`session.updated`, `response.created`, `response.done`, `input_audio_buffer.speech_started`/`speech_stopped`, `conversation.item.input_audio_transcription.delta`, `response.output_audio.delta`, and `response.output_audio_transcript.delta`. `response.cancel` requests cancellation and normally produces `response.done` with cancelled status; if no response is active it can produce an error, so treat that as harmless only in the barge-in path.

**Backend caveat:** Speaches documents that `response.cancel` and `conversation.item.truncate` are not supported, and warns about TTS feedback into the microphone: https://speaches.ai/usage/realtime-api/ . Local playback must stop immediately regardless of server support. If cancellation is unsupported, clear the local queue and close/reconnect the session (or use a manually managed session) instead of repeatedly sending an event that only produces errors.

### 5.2 Full-duplex AVAudioEngine pipeline

Use `.voiceChat` plus voice processing for the intended echo-cancellation path:

```swift
let session = AVAudioSession.sharedInstance()
try session.setCategory(.playAndRecord, mode: .voiceChat,
                        options: [.defaultToSpeaker, .allowBluetoothHFP])
try session.setActive(true)
let engine = AVAudioEngine()
try engine.inputNode.setVoiceProcessingEnabled(true)
```

Apple documents `AVAudioIONode.setVoiceProcessingEnabled(_:)` (iOS 13+) and says chat modes with AVAudioEngine voice processing apply voice-specific processing such as echo cancellation and automatic gain correction: https://developer.apple.com/documentation/avfaudio/avaudioionode/setvoiceprocessingenabled(_:) and https://developer.apple.com/documentation/avfaudio/avaudiosession/mode-swift.struct/voicechat . This is not a guarantee of hardware AEC on every Bluetooth route, simulator, or speaker; test on a real device and prefer a suitable headset/dedicated microphone. Do not enable voice processing on a separate recording-only dictation session by accident.

The hardware input format is commonly 48 kHz, while Realtime needs 24 kHz signed 16-bit little-endian mono PCM. Do not force the input node to 24 kHz. Use the actual `inputNode.outputFormat(forBus: 0)` and an `AVAudioConverter` to:

```swift
let target = AVAudioFormat(commonFormat: .pcmFormatInt16,
                           sampleRate: 24_000, channels: 1, interleaved: true)
let converter = AVAudioConverter(from: hardwareFormat, to: target)!
```

Architecture for a real-time-safe implementation:

1. Install a tap with the hardware format. Copy each `AVAudioPCMBuffer` into a serial queue; do no conversion or network JSON encoding on the render thread.
2. On a serial audio queue, drive `AVAudioConverter.convert(to:error:withInputFrom:)` with an input block backed by that queue. Return `.haveData` with the next copied buffer and `.endOfStream` only when closing. Preserve converter state across chunks so resampling does not reset at every tap callback.
3. Allocate output `AVAudioPCMBuffer(pcmFormat: target, frameCapacity: ...)`; after conversion, read `int16ChannelData` for the interleaved mono format and copy exactly `frameLength * bytesPerFrame` bytes. Keep any odd trailing byte for the next chunk; Realtime PCM16 chunks must contain complete samples.
4. Base64 encode the raw bytes (no WAV header) and send `input_audio_buffer.append` in order. Pace chunks at approximately 20 ms (480 samples/960 bytes at 24 kHz), with a small queue to absorb network jitter.
5. For playback, decode `response.output_audio.delta` (and legacy `response.audio.delta`) into the same 24 kHz PCM16 format. Put 100–200 ms of audio in a jitter buffer, then call `AVAudioPlayerNode.scheduleBuffer(_:at:options:completionHandler:)` in order. Connect the player node to the main mixer and start it. Apple documents `stop()` as clearing scheduled events and stopping playback: https://developer.apple.com/documentation/avfaudio/avaudioplayernode/stop() .
6. On user barge-in or `input_audio_buffer.speech_started`: immediately `playerNode.stop()`, clear the app's jitter queue, update the orb to Listening, and send `response.cancel` only if the selected profile supports it. Otherwise close/reconnect as described above. Do not wait for the next audio buffer to stop sound.

For iOS 27, `AVAudioPlayerNode.playAudio()` is the throwing replacement for the deprecated `play()`; use `#available(iOS 27, *)` and fall back to `play()` on iOS 26. See https://developer.apple.com/documentation/avfaudio/avaudioplayernode/playaudio() .

Compute the breathing-orb level from the captured PCM (RMS or peak), smooth attack/release, and map it to 0...1. `AVAudioRecorder.updateMeters()` is not an AVAudioEngine metering API. Keep the microphone active while the model thinks and while audio plays so barge-in remains possible; mute only the outbound audio when the user explicitly mutes.

Handle `AVAudioSession.interruptionNotification` by pausing capture/playback and marking the session interrupted; on `.ended`, reactivate and resume only after checking the interruption options. On `AVAudioSession.routeChangeNotification`, stop the tap, rebuild the converter/player for the new route, and reconnect if necessary. Preserve the transcript across a reconnect; never silently duplicate a partial user/assistant turn.

## 6. Image generation

### 6.1 Request and response normalization

`POST /v1/images/generations` normally takes `model`, `prompt`, `n`, `size`, and optionally `response_format`. Normalize the response to:

```swift
struct GeneratedImage: Decodable {
    let b64Json: String?
    let url: String?
    let revisedPrompt: String?
}
struct ImageResponse: Decodable {
    let created: Int64?
    let data: [GeneratedImage]
    let model: String?
}
```

Handle both `data[].b64_json` and `data[].url`, and optional `revised_prompt`. OpenAI's current reference says GPT Image models return base64 and legacy `response_format` is model-dependent; older models support `url` or `b64_json`: https://developers.openai.com/api/reference/resources/images/methods/generate.md . For maximum compatibility, send only `model`, `prompt`, `n: 1`, and a user-selected size when supported. Offer square/portrait/landscape only when the model advertises those sizes; otherwise use `size: "auto"` or omit it. Do not send OpenAI-only `quality`, `style`, or custom dimensions to FLUX/ComfyUI proxies without a capability override.

ComfyUI's native workflow API is not the same as `/v1/images/generations`; the proxy must translate the prompt and dimensions into a workflow, wait for the result, and return the standard `data` array. A direct native ComfyUI address is not a drop-in backend for this app.

### 6.2 Fetching, caching, and family sync

For `b64_json`, strip an optional data-URL prefix, decode with `Data(base64Encoded:)`, validate with `UIImage`, and save to an app-owned file with the detected extension. For `url`, validate the scheme and host before fetching. Send `Authorization` and custom headers only when the URL is the configured backend origin (or an explicitly trusted same-origin redirect); never leak the key to a third-party image host. Use a timeout and a byte limit, and do not follow a credentialed cross-origin redirect.

Cache by content hash plus model/prompt metadata, not by a secret-bearing URL. Save generated images in app storage and create a `CKAsset(fileURL:)` only for an image record in the shared family zone. Private-chat images belong in the unshared zone and must not become shared `CKAsset`s. Save/Share uses the system activity sheet. Image 404/501/repeated 5xx is an image-mode partial failure; a 400 for an unsupported size/format should be shown to the user without automatically generating a duplicate image.

## 7. Self-signed TLS pinning and Keychain security

### 7.1 Host-scoped trust policy and delegate flow

Use a dedicated `URLSession` per configured server origin with a `URLSessionDelegate`; do not install a process-wide “accept any certificate” handler. The policy key is normalized scheme + exact host + effective port (`wss` maps to `https`). Match the challenge's `protectionSpace.host` exactly after lowercasing and removing one trailing dot; never use a suffix/wildcard match. Apply the same policy to HTTP and WebSocket sessions, and strip credentials on cross-origin redirects.

```swift
struct CertificatePin {
    enum Target { case leafDER, leafSPKI, anchorDER, anchorSPKI }
    let target: Target
    let sha256Base64: String
}
struct ServerTrustPolicy {
    let origin: URL
    var trustSelfSigned = false
    var pin: CertificatePin?
}
final class TrustDelegate: NSObject, URLSessionDelegate {
    let policy: ServerTrustPolicy
    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil); return
        }
        guard policy.matches(challenge.protectionSpace) else {
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        let chain = certificateChain(trust)
        let stored = policy.pin
        if stored == nil && systemTrustIsValid(trust) {
            completionHandler(.performDefaultHandling, nil); return
        }
        guard let pin = stored else {
            guard policy.trustSelfSigned else {
                completionHandler(.cancelAuthenticationChallenge, nil); return
            }
            requestFirstEncounterTrust(chain: chain, host: policy.origin.host!) // UI continuation; reject on timeout/cancel
            return
        }
        guard chain.matches(pin) else {
            reportPinChanged(host: policy.origin.host!, old: pin, new: fingerprint(chain.leaf))
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        if systemTrustIsValid(trust) {
            completionHandler(.performDefaultHandling, nil)
        } else if policy.trustSelfSigned {
            // The user already approved this exact fingerprint; retain the URLSession SSL policy/hostname check.
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}
```

Apple's manual server-trust guide explicitly covers both accepting a development self-signed certificate and rejecting credentials to implement pinning: https://developer.apple.com/documentation/foundation/performing-manual-server-trust-authentication . The delegate must call its completion handler exactly once; a UI continuation must be resumed on the main thread and rejected on cancellation/timeout. Never call `SecTrustSetAnchorCertificates` globally.

A pin mismatch is a security event, not a routine certificate renewal to accept silently. Show the old and new fingerprints, host, subject/issuer, and expiry, and require an explicit “Re-trust new certificate” action. Until then reject the connection and retain the old pin. First-encounter trust is TOFU: the user must compare the fingerprint with a value obtained out-of-band; a setup toggle alone is not proof of identity. The inline setup error can offer the trust switch, but the next challenge must show the fingerprint and require confirmation before storing it.

### 7.2 Fingerprint formats

For an exact self-signed leaf certificate, hash the DER certificate:

```swift
import CryptoKit

func derPin(_ certificate: SecCertificate) -> String {
    let der = SecCertificateCopyData(certificate) as Data
    return Data(SHA256.hash(data: der)).base64EncodedString()
}
```

`CertificatePin.Target.leafDER` is the simplest choice for a self-signed server. For renewal-resistant pins, use the anchor certificate's DER or SPKI, or the leaf SPKI when the operator intentionally reuses a key. SPKI means the DER-encoded `subjectPublicKeyInfo` field inside X.509; do **not** label `SecKeyCopyExternalRepresentation` output as SPKI—it is a raw key representation, not the certificate's SPKI structure. Use a small, reviewed DER parser for SPKI extraction and test it against OpenSSL output. Store the algorithm and target along with the hash so a future format change cannot be ambiguous.

Pins and trust decisions are device-local. UserDefaults may hold non-secret display metadata, but the actual pin/secret material should use the same non-synchronizable Keychain wrapper below. A changed certificate must never silently overwrite a pin.

### 7.3 Keychain wrapper: secrets never enter iCloud Keychain/CloudKit

Use `kSecClassGenericPassword`, a stable service/account, explicit `kSecAttrSynchronizable = false`, and a `...ThisDeviceOnly` accessibility value:

```swift
enum DeviceSecrets {
    static let service = "local-ai-chat.device-secrets"
    static func baseQuery(account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: kCFBooleanFalse]
    }
    static func read(account: String) throws -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError.status(status) }
        return result as? Data
    }
    static func write(_ value: Data, account: String) throws {
        // Update first; if absent, add with kSecValueData. Do not delete-then-add
        // a valid key if the replacement fails. The add query includes
        // kSecAttrAccessibleWhenUnlockedThisDeviceOnly and kSecValueData.
        // Every query includes kSecAttrSynchronizable=false.
    }
}
```

Apple documents that omitting `kSecAttrSynchronizable` or setting it to false means no synchronizable items are added or returned; true opts into iCloud sync: https://developer.apple.com/documentation/security/ksecattrsynchronizable . Use `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` (or another explicit ThisDeviceOnly policy appropriate to background access) and never use `kSecAttrSynchronizableAny` for API keys. If an old item was synchronizable, delete/recreate it as non-synchronizable rather than assuming a read query migrated it.

Store the API key and every custom header **value** in separate Keychain items keyed by server ID and purpose. Header names and non-secret server metadata can be in UserDefaults, but secret values must not be in UserDefaults, logs, analytics, Core Data, or the family library. Each family participant enters their own key on their own device. API keys and custom header values are never shared through CloudKit; generated images and model display settings may be shared only as described in the handoff.

## 8. Local mock OpenAI server specification

### 8.1 Runtime and file layout

Implement `tools/mock-server/` as a deterministic local test double, not a model wrapper. The zero-dependency default is Python 3 standard library: `http.server.ThreadingHTTPServer`, `BaseHTTPRequestHandler`, `socketserver`, `ssl`, `json`, `base64`, `hashlib`, `struct`, `wave`, `threading`, and `argparse`. A small RFC 6455 WebSocket codec is required for the realtime route; an `aiohttp` implementation is an acceptable alternative only if a dependency is explicitly allowed. Bind to `127.0.0.1` and use a random port in 9000–9999 for manual runs.

Suggested files (specification only; this research task does not create them):

```text
tools/mock-server/
  server.py             # HTTP routes, control plane, deterministic fixtures
  websocket.py          # minimal RFC6455 handshake/frame codec if stdlib-only
  fixtures/             # tiny valid WAV/MP3/PNG fixtures, no model weights
  README.md             # commands, profiles, fault matrix, expected UI states
  test_mock.py          # unittest stdlib tests for framing and faults
```

The server must never contact a real model or external service. All responses are seeded/deterministic, and request logging redacts authorization and custom header values. A test-only self-signed certificate/key must be generated into a temporary directory at runtime (for example with the local `openssl` tool); never commit a private key or credential.

### 8.2 Required routes and behaviors

| Route | Mock behavior |
|---|---|
| `GET /v1/models` | Return chat, vision/reasoning, `whisper-large-v3-turbo`, `kokoro-82m`, `flux.1-dev`, `realtime-voice`, and `nomic-embed-text` entries in OpenAI shape |
| `GET /model/info`, `/v1/model/info` | Return LiteLLM-shaped `data` entries with nested `model_info.mode`, `supports_vision`, `supports_function_calling`, `supports_reasoning`, and redacted `litellm_params` |
| `GET /model_group/info` | Optional flattened capability entries for testing the second LiteLLM shape |
| `GET /api/tags` | Optional Ollama-shaped `models` profile for decoder tests |
| `POST /v1/chat/completions` | Support stream and non-stream; emit reasoning, inline thinking, content, usage, comments, and `[DONE]`; inject mid-stream errors |
| `POST /v1/audio/transcriptions` | Parse multipart WAV/M4A, validate model/file/response_format, return `{"text":"deterministic transcript"}`; support STT-only 503 |
| `POST /v1/audio/speech` | Return valid audio for `mp3`/`wav` (and a test AAC fixture only if the fixture is valid); honor voice/model and support 404/501/503 faults |
| `POST /v1/images/generations` | Return either a valid base64 PNG or a same-origin URL plus `revised_prompt`; support both response modes |
| `/v1/realtime` WebSocket | Handshake, session update/created/updated, base64 audio append, simulated 24 kHz PCM16 output, transcripts, VAD, cancel, and close |
| `OPTIONS`/`HEAD` optional routes | 204 for supported routes; 404 for unsupported routes; no inference |
| `POST /__mock/control`, `GET /__mock/state` | Localhost-only fault/configuration control; not part of the product API |

For chat SSE, deliberately fragment JSON and UTF-8 across writes and include a keep-alive comment, a multi-line `data:` event, split `<think>` tags, and a final `[DONE]`. Example fixture sequence:

```text
: keep-alive
data: {"choices":[{"delta":{"reasoning_content":"Plan"}}]}

data: {"choices":[{"delta":{"content":"<th"}}]}

data: {"choices":[{"delta":{"content":"ink>hidden</think>Hello"}}]}

data: [DONE]
```

The mock should also be able to emit `delta.reasoning` (current vLLM spelling), an error object after the first content delta, and a non-200 JSON error before streaming. This lets tests verify the parser rather than only the happy path.

For realtime, implement the RFC6455 accept hash `base64(SHA1(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"))`, masked client-frame decoding, unmasked server frames, fragmentation, ping/pong, and close. On `input_audio_buffer.append`, do not send an acknowledgement; decode base64 and either echo it or generate a 20 ms sine-wave chunk. Emit `response.output_audio.delta` and transcript deltas. Support a `beta` profile with `response.audio.delta` and a `ga` profile with `response.output_audio.delta`; include a `supports_cancel=false` profile to test Speaches-style local barge-in fallback. Generate PCM16 samples with `struct.pack("<h", sample)` and base64 encode the raw bytes.

### 8.3 Fault injection and verification matrix

Control values can be namespaced by route, for example:

```json
{
  "offline": false,
  "latency_ms": 250,
  "stt_status": 503,
  "chat_midstream_error": true,
  "realtime_supports_cancel": false,
  "tls_self_signed": true,
  "certificate_rotation": false
}
```

`offline` should close the listening socket or make the product origin unreachable; use a separate localhost control port if the control plane must remain available. `stt_status` affects only transcription. `latency_ms` delays responses and optionally each SSE chunk. `chat_midstream_error` emits an error event after the first delta. `tls_self_signed` wraps the server in `ssl.SSLContext`; `certificate_rotation` presents a new ephemeral certificate on the next connection for pin-mismatch/re-trust tests. No fault should require inference compute.

Minimum automated/manual checks:

1. Discovery decodes OpenAI, vLLM-extra-field, LiteLLM nested/flattened, Ollama `models`, and Speaches alias IDs; absent metadata remains unknown.
2. SSE tests cover arbitrary chunk splits, CRLF/CR/LF, comments, multi-line data, `[DONE]`, non-200 errors, mid-stream errors, and split thinking tags.
3. Dictation uploads valid WAV and M4A, shows normalized waveform bars, handles cancel/permission denial, and hides only mic on STT 503.
4. TTS validates voice/model errors, strips Markdown/thinking/code, plays valid audio, pauses/seeks, and handles interruption/route change.
5. Realtime tests cover GA and beta event names, 24 kHz PCM16 alignment, jitter buffering, VAD barge-in, unsupported-cancel fallback, and transcript preservation.
6. Images tests cover base64 and authenticated same-origin URL responses, invalid image data, size options, local cache, and private versus shared `CKAsset` placement.
7. TLS tests cover valid public TLS, first-encounter TOFU, exact host scoping, pin match, pin mismatch rejection, explicit re-trust, WebSocket trust, and non-synchronizable Keychain items.
8. Offline, STT-only 503, slow latency, mid-stream error, and self-signed modes produce the handoff's global-offline versus partial-failure UI states.

## Sources and verification notes

Primary protocol sources checked during this research:

- OpenAI models: https://developers.openai.com/api/reference/resources/models/methods/list.md
- OpenAI chat: https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create.md
- OpenAI transcription: https://developers.openai.com/api/reference/resources/audio/subresources/transcriptions/methods/create.md
- OpenAI speech: https://developers.openai.com/api/reference/resources/audio/subresources/speech/methods/create.md
- OpenAI images: https://developers.openai.com/api/reference/resources/images/methods/generate.md
- OpenAI Realtime guides/events: https://developers.openai.com/api/docs/guides/realtime.md , https://developers.openai.com/api/docs/guides/voice-websockets.md?api=realtime , https://developers.openai.com/api/reference/resources/realtime/client-events.md , https://developers.openai.com/api/reference/resources/realtime/server-events.md
- LiteLLM reasoning and proxy source: https://docs.litellm.ai/docs/reasoning_content , https://github.com/BerriAI/litellm/blob/main/litellm/proxy/proxy_server.py
- vLLM server/protocol source: https://github.com/vllm-project/vllm/blob/main/docs/serving/online_serving/openai_compatible_server.md , https://github.com/vllm-project/vllm/blob/main/vllm/entrypoints/serve/engine/protocol.py , https://github.com/vllm-project/vllm/blob/main/vllm/entrypoints/generate/base/protocol.py
- Ollama: https://docs.ollama.com/api/tags and https://github.com/ollama/ollama/blob/main/docs/api.md
- LocalAI audio: https://localai.io/docs/models/capabilities/audio/audio-to-text/
- Speaches discovery/audio/realtime: https://speaches.ai/usage/model-discovery/ , https://speaches.ai/usage/speech-to-text/ , https://speaches.ai/usage/text-to-speech/ , https://speaches.ai/usage/realtime-api/
- Apple URLSession/SSE support: https://developer.apple.com/documentation/foundation/urlsession/bytes(for:delegate:) and https://html.spec.whatwg.org/multipage/server-sent-events.html#parsing-an-event-stream
- Apple audio: https://developer.apple.com/documentation/avfaudio/avaudiosession/mode-swift.struct/voicechat , https://developer.apple.com/documentation/avfaudio/avaudioionode/setvoiceprocessingenabled(_:) , https://developer.apple.com/documentation/avfaudio/avaudiorecorder/averagepower(forchannel:) , https://developer.apple.com/documentation/avfaudio/avaudioplayernode/stop()
- Apple Security: https://developer.apple.com/documentation/foundation/performing-manual-server-trust-authentication and https://developer.apple.com/documentation/security/ksecattrsynchronizable

Before implementation, run the mock's `unittest` suite and the Swift parser/name tests on macOS/Xcode. This Linux research environment has no Xcode/Swift toolchain, so device-only AEC, HEIC orientation, Keychain accessibility, WebSocket TLS, and audio-route behavior remain explicit device-test items rather than claims of local verification.
