# 08 — Reference apps, protocol edge cases & submission pitfalls

Research for `dbirks/local-ai-chat` (SwiftUI iOS 26+ self-hosted OpenAI-compatible chat client).
Sources verified 2026-12-21 via GitHub API, raw repo files, Apple developer docs (JSON API + rendered pages), Tailscale/LiteLLM/vLLM/Ollama/nginx docs, and real shipped apps' repos. Every claim below carries a URL in [Sources](#sources).

**License rule for this project:** we study architecture, edge cases and protocol quirks only. OpenClient is **AGPL-3.0** — do **not** copy its code into this MIT/Apache-friendly tree. Enchanted is Apache-2.0 and Heat is MIT, but the handoff calls for a clean-room implementation anyway; treat all of them as read-only references.

---

## 1. TL;DR — the ten things most likely to bite us

1. **`/model/info` is optional and hostile.** LiteLLM answers it 200/401/403 depending on key type and `allowed_routes`; Ollama/LocalAI/vLLM/Speaches return 404. Never block "Connected" on it — fall back to ID-guessing + manual overrides (already in the handoff; this doc proves why and gives the exact error matrix).
2. **`NSAllowsLocalNetworking` does NOT cover Tailscale's `100.64.0.0/10`.** Two independent shipped apps say so explicitly (§4.3). On iOS 17+ ATS also blocks *all* raw IP addresses by default. Plan an ATS exception strategy + review-note justification before first TestFlight upload.
3. **Reasoning/thinking fields differ per backend** (`reasoning` vs `reasoning_content` vs `thinking` vs `<think>` tags) and vLLM *renamed* its field, silently emptying old clients (§3.3). Parse a priority list, never one field.
4. **Reverse proxies buffer SSE** unless `proxy_buffering off` / `X-Accel-Buffering: no` (§3.4). Users behind nginx/Caddy will see token dumps instead of streams; detect and explain.
5. **Internal TestFlight (≤100 team users) skips Beta App Review; external testers need it** plus test information, and the first external build of each group goes to review (§5.1). Builds expire after 90 days.
6. **App Review guideline 2.1(a): "Enable backend services so that they're live and accessible during review."** A self-hosted app with no reviewer backend is a rejection waiting to happen — run a throwaway LiteLLM behind Tailscale Funnel with a disposable key, and ship TREK-style review notes (§5.5).
7. **Ship `ITSAppUsesNonExemptEncryption = NO` and a privacy manifest with required-reason codes** (UserDefaults `CA92.1` etc.). Missing manifest reasons = upload rejection since May 1, 2024 (§5.2–5.3).
8. **iOS allows only one active packet-tunnel VPN.** Tailscale + corporate/other VPNs conflict; Tailscale actively re-asserts its Network Extension (§6.1). Our offline banner + queued-send UX (R4-offline) is the product answer.
9. **Activating the mic flips Bluetooth to HFP** (quality drop + click); iOS 26 adds `.bluetoothHighQualityRecording` for supported AirPods; route changes (case closed, auto-switch) must be observed or dictation dies mid-sentence (§6.2).
10. **Backgrounding mid-stream kills the SSE socket within seconds.** `beginBackgroundTask` buys a finite window (read `backgroundTimeRemaining`; the system kills unbalanced tasks) — drain or cancel + persist partial text, always end the task in the expiration handler (§6.3).

---

## 2. Reference apps — what to learn, what to avoid

### 2.1 OpenClient LLM (`ArtCC/openclient-llm`) — the closest analogue

The app the DESIGN_BRIEF points at. Facts verified from the repo (main branch, v1.8.10 at time of writing):

| Fact | Value |
|---|---|
| License | **AGPL-3.0** — study only, never copy code |
| Platforms | iOS 26.6+ / iPadOS 26.6+ / macOS 26.6+, Swift 6+, SwiftUI, Xcode 26+ |
| Distribution | App Store (`id6761379499`), TestFlight (`MDxfUnGc`), macOS `.dmg` (signed/notarized) |
| Backends | LiteLLM (recommended), Ollama direct, "other OpenAI-compatible servers" |
| Architecture | MVVM + UseCase + Repository + Manager; `Shared/` code across iOS/macOS targets; strict concurrency (`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`); `URLSession` + SSE; Keychain for server credentials |
| Capability detection | `/model/info` badges when present, **plus best-effort Ollama capability detection** |
| Extras | On-device MLX + Foundation Models, MCP tools, LiteLLM Skills Hub, widgets, Share Extension, iCloud sync of conversations |
| Contributions | **Not accepting external contributions** (issues/PRs reserved for maintainers) |

**Architecture lessons worth internalizing (concepts, not code):**

- **One APIClient, per-feature repositories.** `ChatRepositoryProtocol` has three implementations (server / Foundation Models / MLX) behind one use-case layer. Even if we ship server-only, the protocol seam keeps on-device inference a later addition without touching view models.
- **Model resolution order:** a conversation's *saved* model wins over the new-chat default, and is captured per turn — so switching models mid-chat never rewrites history. Our per-chat model state should behave identically.
- **Reserved-ID escaping:** on-device model IDs live in a reserved namespace (`openclient:device:`) and are escaped/restored at the wire boundary. If we ever add hidden/system models, namespace them the same way.
- **Background reality check (theirs, not ours):** "entering the background interrupts MLX generation because a standard background task cannot keep using Metal." Same principle applies to our SSE streams (§6.3).
- **Separate network clients for telemetry/config/download never inherit the server's credentials or custom headers.** With zero-telemetry as a hard rule, keep this discipline: *nothing* except user-initiated chat/audio/image requests may carry the API key or custom headers.
- **Third-party SDKs at launch are an App Review liability.** OpenClient's builds "contact RevenueCat at launch" (tip jar) and use Votice for in-app feedback. We must not link anything that phones home; every linked SDK needs a privacy-manifest + nutrition-label story.
- **Share Extension / widgets don't link the shared layer** — they exchange JSON + binaries via an App Group and deep links (`openclient://`). If we add widgets later, copy this isolation pattern.
- **Their real-world Info.plist strings** (App-Store-shipped, `en.lproj/InfoPlist.strings`) are a good tone reference — see §5.2 for our adapted versions.
- **Their privacy manifest** declares exactly three required-reason categories: DiskSpace `E174.1`, FileTimestamp `C617.1`, UserDefaults `CA92.1` (§5.3).

**Edge cases their docs reveal (LiteLLM specifics):**

- Base-URL handling: the app appends API paths to the user's base **without adding or removing `/v1`** — LiteLLM uses `/models` + `/chat/completions`, while *direct Ollama requires its `/v1` OpenAI-compatible base*. We need the same normalization rule (§3.2).
- Their LiteLLM guide documents the **virtual-key "Allowed Routes" 403 pattern**: "If chat works but the catalog returns `403`, check the virtual key's Allowed Routes." Exactly the failure mode our capability detection must survive (§3.1).
- Their docker guide recommends binding the gateway to `127.0.0.1:4000` and reaching it via a private network or HTTPS reverse proxy — i.e., the homelab audience we design for runs LiteLLM *unauthenticated on LAN* or *behind Tailscale*, which is precisely where 401/403/404 diversity comes from.

### 2.2 Enchanted (`gluonfield/enchanted`) — the veteran

- Apache-2.0, ~6.0k stars, 425 forks, 113 open issues, App Store `id6474268307`; macOS/iOS/visionOS. Ollama-only ("essentially ChatGPT app UI that connects to your private models"). The author now points to a successor project ("Jaz").
- Lessons: (a) remote access in the pre-Tailscale-serve era meant **ngrok tunnels** (`ngrok http 11434 --host-header="localhost:11434"`) — users pasted `https://….ngrok-free.app` URLs; our setup screen should accept any HTTPS URL including such tunnels without special-casing. (b) 113 open issues on a 6k-star app shows how much surface area "connect to arbitrary servers" creates — our graceful-degradation design (R4-partial, R4-offline) is the mitigation. (c) Requires Ollama ≥ 0.1.14 — backend *version floors* matter; document the minimum LiteLLM/Ollama/vLLM versions we test against.

### 2.3 Others worth a skim

| App | Repo | Why it matters to us |
|---|---|---|
| Heat | `nathanborror/Heat` (MIT, ~320 stars) | "LLM agnostic desktop and mobile client" (OpenAI/Anthropic/Ollama/Perplexity…) — multi-provider normalization patterns |
| redde | `goosehouse-llc/redde` (SwiftUI) | On-device llama.cpp + server hybrid, voice assistant, CarPlay — prior art for modality switching |
| ETOS-LLM-Studio | `Eric-Terminal/ETOS-LLM-Studio` | llama.cpp/GGUF on iOS — relevant if we ever add on-device models |
| iChat / ayna / OpenCone | various MIT | Small SwiftUI OpenAI clients — composer/Markdown rendering variety |
| openwebui-ollama-proxy | `voluminor/openwebui-ollama-proxy` (Go) | Server-side Ollama↔OpenAI translation — shows how uneven the "OpenAI-compatible" surface really is |

**Server-side references (not apps, but shape our protocol handling):** LiteLLM (gateway), Ollama, LocalAI (`mudler/LocalAI`, MIT, ~51k stars), vLLM (OpenAI server), Speaches (`speaches-ai/speaches`, MIT, ~3.8k stars — OpenAI-compatible Whisper TTS + Kokoro/FastAPI-style TTS), Kokoro-FastAPI (`remsky/Kokoro-FastAPI`, Apache-2.0, ~5.8k stars — "Dockerized OpenAI-compatible wrapper for Kokoro-82M TTS"; multi-speaker, SSML, WebSockets). All of these implement *subsets* of `/v1`; the handoff's "only chat + model list are mandatory" contract is the right call.

---

## 3. Backend & protocol edge cases

### 3.1 `GET /model/info` — the auth/availability matrix

Verified against LiteLLM `main` (`litellm/proxy/proxy_server.py`, `litellm/proxy/auth/route_checks.py`, `litellm/proxy/auth/auth_utils.py`, `litellm/proxy/_types.py`) and OpenClient's shipped LiteLLM guide:

- `/model/info` and `/v1/model/info` are registered as **`RouteCategory.MANAGEMENT`** routes with `dependencies=[Depends(user_api_key_auth)]`, and are listed in `LiteLLMRoutes.info_routes` (alongside `/model_group/info`).
- Current LiteLLM **allows non-admin virtual keys** on info routes: `non_proxy_admin_allowed_routes_check()` contains the explicit branch `elif route == "/model/info": # /model/info just shows models user has access to → pass`. The response is filtered to what the key may use.
- **But** `general_settings.allowed_routes` / per-key **Allowed Routes** can exclude info routes: `require_proxy_allowed_route()` raises `403 "Access forbidden: Route /model/info not allowed"`. A key restricted to `llm_api_routes` (chat/models only) gets exactly this. OpenClient's guide documents the same pattern for Skills Hub routes ("a key restricted to `llm_api_routes` may also need `/skill-hub/skills`").
- Older LiteLLM releases treated `/model/info` as master-key/admin-only → virtual keys saw 403 there too. Homelab versions vary widely; assume both behaviors exist in the wild.

**What our client will actually observe:**

| Server / config | Status | Body |
|---|---|---|
| LiteLLM, master key | 200 | full catalog incl. `model_info` (mode, capabilities, pricing) |
| LiteLLM, virtual key, info routes allowed | 200 | **filtered** to the key's models |
| LiteLLM, virtual key, `allowed_routes: [llm_api_routes]` | 403 | `Access forbidden: Route /model/info not allowed` |
| LiteLLM, missing/bad key, auth enforced | 401 | auth error |
| LiteLLM, no auth configured (open homelab proxy) | 200 | full catalog, no key needed |
| Ollama / LocalAI / vLLM / Speaches / Kokoro-FastAPI | 404 | route doesn't exist (they don't implement it) |
| Any server behind a captive portal / wrong path | 404/HTML | e.g. `/model/info` requested against a root that isn't LiteLLM |

**Required client behavior (matches handoff capability-detection design):**

1. Fetch `/v1/models` first (this is the *required* endpoint). If it fails with 401 → key problem; 404 → wrong base URL or non-OpenAI server; timeout → offline banner (R4-offline).
2. Probe `/model/info` (and optionally `/model_group/info`, which carries `mode` + `supports_reasoning` per LiteLLM docs). Treat **any** of 401/403/404/405/HTML-body/parse-error as "no metadata" — *never* as a connection failure. Connection success is decided by `/v1/models` (or `/models` for LiteLLM-style bases) answering.
3. On "no metadata", classify by ID heuristics (`whisper*`→dictation, `kokoro*`/`tts*`/`speech*`→read-aloud, `flux*`/`sd*`/`dall*`/`image*`→images, `*embed*`→hidden) and let the user override in Settings › Models (R3-models / R3-model-edit: "Set by you" vs "Found on homelab").
4. Cache the metadata result per (base URL, key fingerprint) so we don't re-probe on every launch; re-probe on the Models-screen refresh button.
5. Also read LiteLLM's `model_info.supports_reasoning` / `reasoning_effort_levels` when present (LiteLLM ≥ v1.63.0 standardized this area) — it drives our reasoning-block UI and the `reasoning_effort` request param.

**Streaming-usage note:** LiteLLM only reports token usage in a stream when the request opts in (OpenAI-style `stream_options: {"include_usage": true}`); many servers ignore it. Treat usage metadata as optional garnish (OpenClient shows "token usage per message and estimated cost *when the backend returns* usage" — same stance).

### 3.2 Base-URL normalization

OpenClient's rule (from their README): the app appends endpoint paths to the user's base **without adding or removing `/v1`**. Consequences we must replicate:

- LiteLLM base `http://host:4000` → we call `/models`, `/chat/completions`, `/audio/transcriptions`, `/audio/speech`, `/images/generations` (LiteLLM serves both rooted and unrooted, but the documented OpenClient style is unrooted; `/v1/...` also works on LiteLLM).
- Direct Ollama base must be `http://host:11434/v1` — Ollama's own OpenAI-compat docs use exactly that base, and its OpenAI routes are `/v1/models`, `/v1/models/{model}`, `/v1/chat/completions`, `/v1/audio/speech`, `/v1/audio/transcriptions` (docs.ollama.com/api/openai-compatibility). Ollama **ignores the API key** (docs: "The client requires an API key value, but Ollama ignores it") — a missing key never 401s against Ollama, so connection testing works keyless; just don't *require* a key in our setup UI for Ollama-style bases.
- Tailscale Serve base `https://machine.tailnet.ts.net` (no port, no path) — must work with or without a trailing slash; strip/normalize trailing `/` and reject (or repair) embedded `/v1` duplication (`…/v1/v1/models`).
- **Detect-and-suggest:** if the user enters `http://host:11434` (Ollama) and `/models` 404s but `/v1/models` answers, silently retry with `/v1` appended and remember the working form per profile. Same for LiteLLM rooted/unrooted ambiguity. Log which form won in the setup "Connected · 38 ms" screen's diagnostics.

### 3.3 Reasoning / thinking fields — four incompatible spellings

Verified per backend:

| Backend | Field(s) | Notes |
|---|---|---|
| **LiteLLM** (chat/completions) | `message.reasoning_content` (non-stream) and delta `reasoning_content` (stream); Anthropic adds `thinking_blocks[]` (with `signature`) | Standardized since **LiteLLM v1.63.0** across DeepSeek/Anthropic/Bedrock/OpenAI-Responses/Vertex/OpenRouter/xAI/Google/Perplexity/Mistral/Groq. `/model_group/info` exposes `supports_reasoning`. Anthropic extended-thinking + tool-calling is *not* OpenAI-compatible: clients that drop `thinking_blocks` get 400s unless the proxy sets `modify_params: true` |
| **vLLM** (OpenAI server) | delta `reasoning` | **Renamed from `reasoning_content`** — their docs warn: "your client code could silently read an empty `reasoning_content`, even when `reasoning` is populated." Enabled via `--reasoning-parser`; without a parser, `<think>` stays inline in `content` |
| **Ollama** (native API) | `message.thinking` + `think: true/false/null/"level"`; `/api/show` advertises `thinking.values` + default | Streaming interleaves thinking chunks before content chunks. The OpenAI-compat layer now documents **request-side** thinking control (`reasoning_effort` / `reasoning.effort`, with per-model compatibility aliases — e.g. GPT-OSS maps `minimal`→`low`, `xhigh`/`ultra`→`high`, `none`→`low`); the **response** field it uses over `/v1` is not spelled out in the docs — verify on the Ollama version we test. OpenClient compensates with "best-effort Ollama capability detection" |
| **OpenAI** (o-series via chat/completions) | usage `reasoning_tokens`; reasoning content itself is not returned (Responses API keeps it server-side / encrypted) | Nothing to render for plain OpenAI-compat; homelab servers rarely hit this |
| **Raw/self-hosted stragglers** (llama.cpp server, LocalAI, some vLLM configs) | `<think>…</think>` inline in `content` | Parse-and-extract as last resort; keep the raw text for regenerate |

**Client rule:** in every streaming chunk, check `delta.reasoning` → `delta.reasoning_content` → (fallback) inline `<think>` extraction from `delta.content`, in that order; accumulate separately; render the collapsible "Thought for 14s" block (handoff screen 6). Persist both streams so regenerate/branch keeps them. When sending history back, **do not** re-send reasoning as content; for LiteLLM+Anthropic tool-calling chains, expect 400s and surface them as "server rejected the follow-up" rather than a crash (the proxy's `modify_params` is the server admin's fix).

### 3.4 SSE streaming quirks

- **Frame grammar:** `data: {json}\n\n` frames, optional `:` comment keepalives (ignore any frame without `data:`), terminal `data: [DONE]`. Some servers (and some LiteLLM error paths) close the stream *without* `[DONE]` — treat EOF-without-DONE as "stream ended early", keep what arrived, offer Retry. Never crash on a malformed JSON frame; skip it and continue (partial-frame splits across TCP reads are normal — buffer until `\n\n`).
- **Chunked transfer-encoding** is what SSE rides on; `URLSession` handles it, but **reverse proxies buffer**: nginx defaults `proxy_buffering on`, which turns a stream into one lump at completion. Fix is server-side (`proxy_buffering off;` or the app sending `X-Accel-Buffering: no` — nginx honors that response header to disable buffering per-response, confirmed in nginx's proxy module docs). Caddy/Traefik/Tailscale Serve generally stream fine. **Symptom users will report: "no tokens until it's all done."** Detect (first byte delayed ≫ model TTFT, then everything at once) and show a hint pointing at the proxy config; document the nginx snippet in our own docs.
- **Keepalives:** idle upstreams (cold model load, reasoning models thinking silently) produce comment frames or nothing; our "Thinking…" state must be driven by *elapsed time + first-token watchdog*, not by frame presence. A 60–120 s no-byte watchdog on cold loads (vLLM loading a 70B) prevents false "server not answering" banners.
- **Error mid-stream:** LiteLLM may emit an error JSON in-band or just abort. Map aborts to R4-partial ("One feature down") when only one modality fails; chat-stream aborts keep the partial text with a Retry affordance.
- **Cancellation:** `URLSessionTask.cancel()` stops client consumption; the *server* may keep generating (and billing, for cloud-backed LiteLLM keys) — best-effort only; don't promise "stopped generating on the server" in UI copy; say "Stopped" (the handoff's Stop button copy is already correct).
- **Realtime (`/v1/realtime` WebSocket):** iOS suspends WebSocket tasks in background like any socket (§6.3); expect drops on app-switch/network-change (Wi-Fi↔cellular, Tailscale re-connect) — auto-reconnect with session resume if the server supports it, else end the voice session gracefully with the transcript saved (handoff screen 17 "Transcript" return path).

### 3.5 STT/TTS/image endpoint quirks per server (the audio formats will surprise you)

Verified from Ollama's OpenAI-compat docs and the servers' repos:

| Server | Endpoint | Quirks that break naive clients |
|---|---|---|
| **Ollama** (≥ v0.40.8) | `/v1/audio/speech` | Returns **wav or pcm only — no mp3/opus/aac/flac** (unsupported values → 400, not ignored); audio is 16-bit mono **24 kHz**; `speed` accepts `1` only; `input` ≤ 4,096 chars; `voice` = voices from `ollama show`; response **streams** audio while generated |
| **Ollama** | `/v1/audio/transcriptions` | **WAV input only** (≤ 384 kHz, ≤ 512 MB, ≤ 2 h); `json`/`text`/`verbose_json` (no `srt`/`vtt`); no `timestamp_granularities`; streaming uses SSE events `transcript.text.delta` / `transcript.text.done`; only audio-input models can transcribe |
| **Ollama** | `/v1/chat/completions` | Vision accepts **base64 image content only — no `image_url` fetching**; no logprobs; JSON mode supported |
| **LiteLLM** | all `/v1/*` | Normalizes across providers: the same request may yield different audio formats/fields depending on the backend model; `drop_params`/`modify_params` silently drop unsupported params (so a `speed: 1.25` may just… not happen); capabilities come from `/model/info` (§3.1) |
| **Speaches** (`speaches-ai/speaches`, MIT) | `/v1/audio/transcriptions` + `/v1/audio/speech` | Purpose-built OpenAI-compatible speech server (Whisper-family STT, Kokoro/FastAPI-style TTS); good homelab companion for the mic/listen buttons |
| **Kokoro-FastAPI** (`remsky/Kokoro-FastAPI`, Apache-2.0) | `/v1/audio/speech` | OpenAI-compatible Kokoro-82M TTS; multi-speaker, SSML, caption timestamps, WebSockets; CPU/GPU Docker images |
| **vLLM** | `/v1/chat/completions` (+ images on some builds) | Chat/vision/tools only — **no audio endpoints**; pair with Speaches/Kokoro-FastAPI behind the same LiteLLM gateway |
| **LocalAI** (`mudler/LocalAI`, MIT) | broad `/v1/*` | Many backends (whisper, TTS, images) but the OpenAI surface is backend-dependent; test the exact backend you document |

**Client rules:** (1) always branch on the response `Content-Type` for audio — `wav`, `mpeg`, and raw `pcm` all occur; `AVAudioPlayer`/`AVAudioFile` handle wav/mp3, raw PCM needs manual framing (sample rate + 16-bit LE); (2) record dictation audio as **WAV/PCM** client-side so Ollama-style WAV-only STT works without server conversion; (3) send vision attachments as **base64 data**, never file URLs (homelab backends can't fetch device URLs, and Ollama refuses them); (4) for TTS, request an explicit `response_format` we can play and treat anything else as a server misconfiguration shown in R4-partial, not a crash.

---

## 4. iOS networking: ATS, Tailscale, self-signed certs, local-network permission

### 4.1 ATS fundamentals (verified against Apple's current docs)

- ATS applies to apps linked against iOS 9+ SDKs; it requires HTTPS and enforces extended TLS checks (forward secrecy, TLS 1.2+, certificate validity).
- **Version behavior that matters for us** (from the `NSAllowsLocalNetworking` doc page): iOS 10–16 allowed unqualified domains, `.local` domains, and IP addresses by default; **since iOS 17 / macOS 14, ATS no longer allows connections to IP addresses by default** — you must add individual IPs and **CIDR ranges** in `NSExceptionDomains`. Our floor is iOS 26, so the iOS 17+ rule is the one we live under.
- Global exception keys: `NSAllowsArbitraryLoads` (disables ATS everywhere — App Review scrutinizes it; you must justify), `NSAllowsArbitraryLoadsForMedia`, `NSAllowsArbitraryLoadsInWebContent`, `NSAllowsLocalNetworking` (covers unqualified/.local/IP-hosts that would otherwise be restricted; the doc describes it as the targeted companion to arbitrary-loads for older OSes).
- `NSExceptionDomains` keys may name **specific domains, IP addresses, or IP address ranges (CIDR)**; per-domain keys include `NSExceptionAllowInsecureHTTPLoads`, `NSIncludesSubdomains`, `NSExceptionMinimumTLSVersion`, `NSExceptionRequiresForwardSecrecy`.
- Self-signed **HTTPS** is a different problem from plain HTTP: TLS still runs, but server-trust evaluation fails. The supported escape hatch is a `URLSessionDelegate` `didReceive challenge` that calls `completionHandler(.useCredential, URLCredential(trust:))` **for the specific host the user explicitly trusted** (§4.4). This is standard practice for self-hosted clients (the romm-ios-app project ships exactly this) and does not require disabling ATS.

### 4.2 Tailscale Serve HTTPS — the happy path (recommend as default UX)

From Tailscale's "Enabling HTTPS" doc (validated Dec 2025):

- With MagicDNS + the admin-console **HTTPS Certificates** toggle enabled, `tailscale cert` (or Tailscale Serve / the Caddy integration) obtains a **Let's Encrypt** certificate for `machine.tailnet-name.ts.net` via DNS-01 challenge. These are **publicly trusted certificates** — an iOS app hitting `https://machine.ts.net` passes ATS with **zero exceptions**. This is why the setup screen should *suggest* the Serve URL and treat `*.ts.net` HTTPS as the gold path.
- Caveats to surface in our docs (not the UI — the handoff bans the word "Tailscale" there):
  - Certificate names land in the public **Certificate Transparency** ledger — machine names become public. Users with sensitive hostnames should rename before enabling.
  - Let's Encrypt certs expire every 90 days; `tailscale cert` file-based certs are the user's renewal responsibility (Serve/Caddy auto-renew). An expired cert shows up in our app as a trust failure — the "Trust a self-signed certificate" toggle must **not** be the only recovery; show the actual TLS error (expired vs unknown-issuer vs self-signed) distinctly.
  - Tailscale has rate limits on cert issuance (34-hour lockouts) — irrelevant to the app, relevant to our troubleshooting docs.

### 4.3 Plain HTTP to LAN / Tailscale IPs — the `100.64.0.0/10` gap

Three independent, real-world confirmations that `NSAllowsLocalNetworking` is **not enough** for Tailscale addresses:

1. **BasedHardware/omi** (`app/scripts/generate_ios_dev_info_plist.sh`, with regression references to omi issues #11730/#11652/#11782): *"NSAllowsArbitraryLoads, not NSAllowsLocalNetworking: the latter covers only .local/unqualified/link-local hosts, never a Tailscale CGNAT address (100.64.0.0/10), which is what the documented local-dev device setup uses."*
2. **liketrek/TREK** (shipped self-hosted iOS client; `fastlane/metadata/review_information/notes.txt`, written for App Review): *"NSAllowsArbitraryLoads is set because the user types in their own server address, which the app cannot know at build time: often a home server reached as http://192.168.x.x or over a VPN such as Tailscale (100.64.0.0/10, not covered by NSAllowsLocalNetworking). HTTPS remains the documented recommendation for servers outside a local network."*
3. **ilyas-hallak/romm-ios-app** (`docs/TAILSCALE_HTTP_SOLUTION.md`): ATS blocks HTTP to both `100.x.x.x` and `192.168.x.x` "even with `NSAllowsLocalNetworking=true`"; their fix is a custom `URLSessionDelegate` that accepts HTTP/self-signed **only for private ranges** (100.64/10, 10/8, 172.16/12, 192.168/16, 127/8, ::1, fe80::/10, fc00::/7) while keeping strict HTTPS for public hosts — explicitly to stay "App Store Review compliant" without a global bypass.

**What `http://100.x.y.z:4000` or `http://192.168.x.y:11434` actually does on iOS 26 with no exception:** the connection is blocked by ATS before it leaves the device; `URLSession` fails with a transport error (CFNetwork error -1022 "App Transport Security settings prohibit this connection" or similar) — *not* a timeout, *not* a refusal. Users will read that as "server down."

**Recommended configuration for our app** (user types an arbitrary base URL at build-unknown time, so per-domain exceptions can't cover it):

- **Primary:** `NSAllowsArbitraryLoads = true` **plus** a runtime guard that is the real security control: allow plain HTTP *only* for hosts that are IP-literals in private/CGNAT/loopback/link-local ranges or `.local`; for anything else (public domains, public IPs), require valid HTTPS and refuse to downgrade. Document the rationale in review notes exactly like TREK did (§5.5). This mirrors omi/TREK/romm precedent and has survived review.
- **Cleaner alternative (test on device before shipping):** `NSExceptionDomains` with CIDR keys — `100.64.0.0/10`, `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `169.254.0.0/16`, `::1/128`, `fe80::/10`, `fc00::/7` — each with `NSExceptionAllowInsecureHTTPLoads`. Apple's doc says range keys are supported, but field-test on iOS 26/27 before trusting it; if any range misbehaves, fall back to the primary option.
- Do **not** use `NSAllowsArbitraryLoadsInWebContent` (we have no web content) and do not scatter per-host exceptions for user-entered servers (impossible — hosts are unknown at build time).
- Regardless of ATS config, keep the **per-address "Trust a self-signed certificate"** flow (§4.4) for HTTPS-on-LAN users whose reverse proxy uses a homemade CA.

### 4.4 Self-signed certificates: per-address trust done safely

Pattern (romm-ios-app + Enchanted-style; clean-room sketch):

```swift
// Only for the exact (host, port) the user explicitly trusted in Setup › "Trust a self-signed certificate".
func urlSession(_ session: URLSession,
                didReceive challenge: URLAuthenticationChallenge,
                completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
          let trust = challenge.protectionSpace.serverTrust else {
        completionHandler(.performDefaultHandling, nil); return
    }
    if TrustStore.shared.isTrusted(host: challenge.protectionSpace.host,
                                   port: challenge.protectionSpace.port) {
        completionHandler(.useCredential, URLCredential(trust: trust))   // user-trusted homelab host
    } else {
        completionHandler(.performDefaultHandling, nil)                   // normal ATS/TLS evaluation
    }
}
```

- **First-contact flow:** when a self-signed/unknown-issuer error hits a host the user is connecting to for the first time, offer "This server uses a private certificate. Trust it?" showing the certificate fingerprint (SHA-256 of the SPKI, grouped). Store the decision in Keychain keyed by host+port **and the fingerprint**; on later connections, verify the fingerprint still matches — if it changed (MITM or renewed cert), fail and tell the user instead of silently re-trusting.
- Never trust by default, never trust wildcards, never apply trust to a *different* port/host than the one trusted. Scope the `URLSession` instance per profile so custom headers/keys don't leak across servers (OpenClient's "separate network clients" discipline, §2.1).
- A user-trusted self-signed cert is still **standard TLS** for export-compliance purposes (§4.6).

### 4.5 `NSLocalNetworkUsageDescription` and the local-network prompt

- Doc requirement: "Any app that uses the local network, directly or indirectly, should include this description" — covers Bonjour/mDNS and direct unicast/multicast to local hosts. We must ship it because LAN-IP servers (`http://192.168.x.y:11434`) are a first-class use case.
- **Prompt behavior:** iOS shows the "Allow … to find and connect to devices on your local network?" alert on the *first* connection attempt to a local address. If the user denies: connections to local hosts don't get a clean refusal — **they hang until the client timeout and fail as opaque transport errors** (corroborated by `mikirejf/t3code` issue #4: "LAN pairing shows a bare 'Transport error' when Local Network access is off", and `danielnoon/hoard` issue #14: "A blocked connection is not refused; it fails when the client's connect timeout runs out… check whether the permission is held, so the app can say which of the two happened"). There is **no second prompt** — recovery is Settings › Privacy & Security › Local Network. Our offline banner (R4-offline) should therefore distinguish "timed out" from "auth failed" and, on repeated LAN timeouts, suggest checking that permission.
- **Tailscale (100.x via the utun tunnel):** tunnel traffic does not traverse the local network interfaces, so it generally does *not* trigger the system local-network prompt (the Android-side observation in hoard #14 matches: Tailscale-range use "needed no permission"). But users frequently mix: a profile might point at a LAN IP today and a `ts.net` name tomorrow, and any mDNS discovery we add would prompt. **Ship the key regardless**; verify both paths on a real device during development (allow/deny matrix).
- If we ever add mDNS/Bonjour discovery of servers: also add `NSBonjourServices` entries (e.g. `_http._tcp`) — Bonjour without the service list fails even with permission.
- `NSSpeechRecognitionUsageDescription` is only needed if we use Apple's `SFSpeechRecognizer` directly. OpenClient ships one ("Apple may process the audio on its servers") because it offers Apple speech recognition; our dictation is server-side Whisper, and the *system* keyboard dictation needs no key. Omit unless we add an Apple-speech fallback.

### 4.6 Export compliance: `ITSAppUsesNonExemptEncryption`

- Apple's security doc ("Complying with Encryption Export Regulations"): *"the use of encryption that's built into the operating system — for example, when your app makes HTTPS connections using TLS — is exempt from export documentation upload requirements, whereas the use of proprietary encryption is not."*
- Our app: TLS to the user's server (including user-trusted self-signed certs — still system TLS evaluation via `URLCredential(trust:)`), Keychain, iCloud/CloudKit (system). **No proprietary crypto → `ITSAppUsesNonExemptEncryption = NO` is correct.** Self-signed cert handling does *not* change this; what would change it is us implementing our own cipher/AES data-at-rest encryption outside system frameworks — don't, unless we want the documentation/upload path (and even then, as an open-source app we could self-classify via published source).
- Practical bonus (from the `ITSAppUsesNonExemptEncryption` doc page): **if the key is absent, App Store Connect walks you through the export-compliance questionnaire on every upload.** Shipping `NO` in the plist makes every TestFlight/App Store upload (and every `xcodebuild`/fastlane lane) skip it. Put it in the generated Info.plist, not just the UI.

---

## 5. TestFlight & App Store submission checklist (iOS 26/27 era)

### 5.1 Internal vs External TestFlight — the review mechanics

Verified from App Store Connect Help ("TestFlight Overview", "Add internal testers", "Provide test information"):

| | **Internal** | **External** |
|---|---|---|
| Who | Up to **100 App Store Connect users** with access to your content | Up to **10,000** testers (email invite or public link) |
| Beta App Review | **Not required** (Apple's review flow is only described for external groups) — builds go live to internal groups immediately | **Required**: "When you add the first build of your app to a group, the build gets sent to App Review… A review is required only for the first build. Subsequent builds may not require a full review." |
| Required metadata | none beyond the build | **Beta App Description** (required) + **Feedback Email** (required); can differ from the final App Store listing |
| Build distribution | automatic or manual; **Xcode Cloud builds must be added to groups manually**; "Internal Only" uploads are marked as such | manual per group |
| Build lifetime | **90 days** from upload, then unavailable to testers (even after App Store launch, unless you expire it early) | same 90 days |

**Recommended flow for David:** iterate on **Internal TestFlight** (no review latency, family/team of ≤100 ASC users covers the homelab crowd). Move to **External** only when the beta is stable — budget 1–3 days for the first external build's Beta App Review, and fill in Test Information *before* inviting (it's editable anytime; updates show in the TestFlight app). Also note: builds must include the app's application identifier in the provisioning profile to be TestFlight-eligible (standard, but fastlane lanes with mismatched profile types fail here confusingly).

### 5.2 Required Info.plist keys — exact keys and suggested copy

Copy below is written in our app's voice (calm, no brand names, no "Tailscale" in user-facing strings per handoff R4). OpenClient's shipped strings (§2.1) are the tone precedent.

| Key | Value / copy | Why we need it |
|---|---|---|
| `ITSAppUsesNonExemptEncryption` | `NO` (bool) | Standard TLS only → export-compliance exempt; skips the per-upload questionnaire (§4.6) |
| `NSMicrophoneUsageDescription` | "Records audio so you can dictate messages and talk with live voice." | Dictation (STT) + Live Voice; prompt appears on first mic use |
| `NSCameraUsageDescription` | "Uses the camera to add a photo to your chat." | Only if the `+` menu offers Camera (handoff screen 2 menu: Create image / Photo / File — Photo uses PHPicker, which needs *no* permission; add this key only for a camera item) |
| `NSPhotoLibraryAddUsageDescription` | "Saves images you generate to your photo library." | Saving generated images (screen 5 Save). Write-only → no full-library prompt |
| `NSPhotoLibraryUsageDescription` | "Lets you choose a photo to attach or use as a model icon." | **Only needed if we use the legacy `PHAsset`/`UIImagePickerController` path.** With `PhotosUI`'s `PHPicker` (recommended for "Choose a photo") **no permission or key is required at all** — prefer PHPicker and skip this key; fewer prompts = better review story |
| `NSLocalNetworkUsageDescription` | "Connects to your self-hosted AI server on your local network." | LAN-IP servers (§4.5); add `NSBonjourServices` only if we add mDNS discovery |
| `NSAppTransportSecurity` | See §4.3: `NSAllowsArbitraryLoads=true` + runtime private-range guard (or tested CIDR `NSExceptionDomains`) | Plain-HTTP homelab servers over LAN/Tailscale |
| `CKSharingSupported` | `YES` (bool) | Family library: "If your app supports CloudKit Sharing, add this key… value of YES. This tells the system to launch your app when the user taps a share's URL" (invitee join flow, screen 13). Also requires the CloudKit container + sharing entitlements in the App ID; CloudKit verifies the participant's iCloud account before launching us |
| `UIBackgroundModes` | `remote-notification` (CloudKit sync wakes); add `audio` **only if** read-aloud/live-voice must continue with the screen locked | `playAndRecord` playback in background requires the `audio` mode (Apple's category doc says so explicitly). Decision for David: handoff's mini-player implies screen-locked playback is *not* required → ship `remote-notification` only; adding `audio` later is trivial. `fetch`/`processing` are wrong tools for live streams (§6.3) |
| `NSSpeechRecognitionUsageDescription` | — (omit) | Only if we add an Apple `SFSpeechRecognizer` fallback; server Whisper needs nothing |

Also required (not permission keys, but upload gates): **privacy manifest** (§5.3), **App Privacy nutrition labels** (§5.4), **age rating questionnaire** (§5.6), and a **privacy policy URL** in App Store Connect (required even for "Data Not Collected" apps; our policy can be one static page — no telemetry means it's short and true).

### 5.3 Privacy manifest & Required Reason APIs (upload blocker since May 1, 2024)

"Starting May 1, 2024, apps that don't describe their use of required reason API in their privacy manifest file aren't accepted by App Store Connect" (Apple doc, quoted from the Upcoming Requirements page). Ship `PrivacyInfo.xcprivacy` with `NSPrivacyAccessedAPITypes`. Categories we will trip (OpenClient's shipped manifest is the reference):

| Category | Reason code | Where we hit it |
|---|---|---|
| `NSPrivacyAccessedAPICategoryUserDefaults` | `CA92.1` | Settings, profile storage — certainly |
| `NSPrivacyAccessedAPICategoryFileTimestamp` | `C617.1` | Cache/attachment management reading file dates — likely |
| `NSPrivacyAccessedAPICategoryDiskSpace` | `E174.1` | Free-space checks before saving images/attachments — include if we check |
| (others: SystemBootTime, ActiveKeyboard, etc.) | per Apple's list | Declare only what Xcode's build-time warning flags |

Rule: Xcode warns at build time about undeclared required-reason APIs — treat every warning as a fix, and remember **third-party SDKs must declare their own** (linking an SDK that uses these APIs without its own manifest also blocks us). Zero-telemetry means our manifest stays tiny; keep it that way.

### 5.4 App Privacy nutrition labels

Our story: **no data collection by us.** Chat content flows only user→user's-server; the family library flows user→user's-iCloud. In App Store Connect's privacy questionnaire, this normally maps to "Data Not Collected" (verify the exact wording for iCloud/CloudKit user-to-user sharing when filling it in — Apple's questionnaire distinguishes "collect" from "user-directed sharing"; we collect nothing, transmit nothing to ourselves). OpenClient, by contrast, must disclose RevenueCat/Votice contacts — one more reason we link nothing that phones home (§2.1).

### 5.5 Getting a self-hosted app past review — reviewer access strategy

App Review Guidelines **2.1(a)** (verbatim): submissions should be final, tested, *"include demo account info (and turn on your back-end service!) if your app includes a login"*, and the checklist adds *"Provide App Review with full access to your app… plus any other hardware or resources that might be needed"* and *"Enable backend services so that they're live and accessible during review."* Guideline **4.2** (Minimum Functionality) is satisfied by our native SwiftUI craft — but a reviewer who can't reach a server will bounce us under 2.1 regardless.

**Our app has no accounts — the "login" is the user's own server.** Reviewers can't have one, so we must provide one. Two viable options:

1. **Live review backend (recommended — TREK precedent).** Run a throwaway LiteLLM (a couple of cheap/free models: one chat, one whisper, one tts, one image if supported), expose it publicly over **Tailscale Funnel** (HTTPS, public `https://….ts.net`), create a **disposable virtual key**, and put URL + key + step-by-step script in both the TestFlight Test Information and the App Review notes. Keep it live for the whole review window; rotate the key after. Cost: near-zero (local models) or a few cents (cloud models). Tear down or keep behind a rate-limited key afterwards.
2. **Built-in demo mode.** Guideline 2.1(a) allows "a built-in demo mode in lieu of a demo account **with prior approval by Apple**" — that prior-approval requirement plus the extra build surface makes this the fallback, not the plan. (A mock-server demo also can't exercise real SSE/TLS paths, so reviewers would test a fiction.)

**Draft review notes (adapt TREK's `notes.txt` structure — proven format):**

```
HOW TO REVIEW
1. Open the app. On the connect screen enter: https://<review-host>.ts.net
2. API key: <disposable-key>  (tap "Add a header" is NOT needed; the key field suffices)
3. Tap Connect. The "found" screen lists the models on the review server.
4. Chat: send "Hello" — streaming reply with a collapsible thinking block.
5. Mic button: dictate a sentence → transcribed by the review server's Whisper model.
6. Long-press a reply → Read aloud (TTS model on the review server).
7. "+" → Create image → prompt "a red fox in the snow" (image model on review server).
8. Settings › Family library: leave sharing off for review (needs two iCloud accounts).

APP TRANSPORT SECURITY
The review server uses a valid HTTPS certificate (Let's Encrypt via Tailscale).
The app also supports user-entered plain-HTTP addresses on private networks
(http://192.168.x.x, Tailscale 100.64.0.0/10), which the app cannot know at
build time; NSAllowsArbitraryLoads is set for that reason, with a runtime rule
that plain HTTP is only permitted for private/CGNAT/loopback address ranges.
HTTPS is enforced for all public hosts.

PRIVACY
No analytics, no telemetry, no accounts. All data flows only between the user's
device and the user's own server / iCloud. Data Not Collected.
```

External-TestFlight "Test Information" (beta description + feedback email) is separate from App Review notes but should carry the same server credentials. **Both** must be updated whenever the review backend changes.

### 5.6 Other current submission requirements (Upcoming Requirements page, verified)

- **Since Apr 28, 2026:** uploads must be built with **Xcode 26+ / iOS 26 SDK** (we target iOS 26+ anyway — aligned).
- **Since Sep 9, 2026:** apps must target **iOS 13+** minimum (irrelevant; we're 26+).
- **Since Jan 31, 2026:** new **age rating** system — answer the updated questionnaire in App Information; an unfiltered self-hosted-model client may be rated higher than 4+ depending on answers; OpenClient (App Store `id6761379499`) is precedent that this category ships, but expect the questionnaire to take real answers, not defaults.
- **Since Feb 17, 2025 (EU):** **DSA trader status** — apps distributed in the EU without verified trader status are removed from EU storefronts. If David wants EU availability, complete trader status in App Store Connect (Compliance Information) *before* launch; otherwise restrict storefronts.
- **Since Dec 8, 2020:** App Privacy questionnaire (see §5.4). **Guideline 5.1.1(v) account deletion (June 2022):** N/A — we create no accounts (family library uses iCloud identities, not our backend).
- **Since Apr 26, 2021:** AppTrackingTransparency — N/A (no tracking, no IDFA).

---

## 6. Real-device pitfalls checklist

### 6.1 VPN exclusivity (Tailscale vs everything else)

- iOS permits **one active packet-tunnel VPN at a time**. A second VPN app (corporate AnyConnect/ZScaler, Mullvad, WireGuard, DNS filters like 1.1.1.1-with-WARP, personal VPNs) either fails to activate or **disconnects the first**. Tailscale's own tracker documents the aggressive side: issue #21371 — *"macOS/iOS: Tailscale repeatedly reasserts its Network Extension and displaces another Packet Tunnel VPN (Shadowrocket)"* — i.e., Tailscale will fight back when something else grabs the tunnel.
- Consequences for us: the user's Tailscale session can vanish mid-chat (corporate VPN profile pushed by IT, user toggles a consumer VPN, tunnel crash). **Never assume reachability.** This is exactly what the handoff's R4-offline banner + "Sends when homelab is back" queued-message UX is for; make the retry loop patient (exponential backoff with jitter, e.g. 8 s → 15 s → 30 s → 60 s cap, matching the "Retrying in 8 s" copy) and re-probe silently.
- Related network gremlins seen in the wild: **iCloud Private Relay / "Limit IP Address Tracking"** intermittently breaking MagicDNS HTTPS to `ts.net` hosts (tailscale#21677) — if a user reports flaky `*.ts.net` connections, the fix may be disabling Limited IP Tracking for the tailnet domain, not our code; Wi-Fi↔cellular handoff drops TCP streams (mitigate: resume/retry logic, never lose the drafted message); server asleep (no WoL from iPhone) → honest "isn't answering" state, not "error".
- Detection hooks: `NWPathMonitor` for connectivity class changes; treat "path satisfied but server unreachable" as the normal Tailscale-off state (DNS still resolves, TCP times out) — distinguish from DNS failure (Tailscale DNS off) in the banner copy if we can do it cheaply.

### 6.2 Audio routes (Bluetooth HFP vs A2DP, interruptions, route changes)

- **Dictation/Live Voice use `AVAudioSession.Category.playAndRecord`** (Apple's doc: appropriate for simultaneous or alternating record+play; implies **nonmixable** by default — activating it interrupts other audio; requires mic permission; needs `UIBackgroundModes: audio` to survive screen lock).
- **The HFP cliff:** activating the mic with Bluetooth headphones engaged drops the link from **A2DP** (stereo, high quality, output-only) to **HFP/HSP** (narrowband, bidirectional) — AirPods output quality audibly degrades and there's a characteristic click on both transitions. When recording ends and the session deactivates (or switches to `playback`), it flips back to A2DP. Apple's `allowBluetoothA2DP` option doc: A2DP is auto-routed for `playback`/`playAndRecord`-class categories, and **since iOS 10 `playAndRecord` sessions may keep A2DP output by passing `.allowBluetoothA2DP`** (note: `playback`/`ambient` categories implicitly clear the option).
- **iOS 26 addition:** `.bluetoothHighQualityRecording` (introduced iOS 26.0) "enables full-bandwidth audio when the Bluetooth route supports it, such as on certain AirPods models"; combinable with `.allowBluetoothHFP` as fallback; only requestable under `.default` or `.dualRoute` session mode. Use it for dictation/live-voice recording on iOS 26+; check the route's capability before asserting it.
- **TTS read-aloud** should use `.playback` (+ `.mixWithOthers` if product wants music to keep playing under narration — David's call; handoff doesn't specify) so AirPods stay on A2DP and no mic permission is involved.
- **Route changes happen mid-stream and must be observed:** `AVAudioSession.routeChangeNotification` fires for headphone unplug, AirPods-in-case, **automatic device switching** (AirPods jump between the user's iPhone/iPad/Mac), and HFP↔A2DP transitions. On recording: pause gracefully, keep the buffer, and either resume on a viable route or commit what was captured — never let a route change crash the session or silently discard audio. On playback: pause + show the mini-player paused state.
- **Interruptions:** calls, Siri, alarms, FaceTime → `AVAudioSession.interruptionNotification`; live voice should end/pause the session and return to the transcript (handoff screen 17), dictation should keep the recorded buffer and show "interrupted — tap ✓ to send".
- Speakerphone/`defaultToSpeaker`: for `playAndRecord` on iPhone (no headphones), decide whether dictation records via the bottom mic (default) — fine — but TTS shouldn't use `playAndRecord` at all (§ above).

### 6.3 App suspension mid-stream (SSE, transcription, live voice)

- What happens: user switches apps (or locks) mid-reply → the app gets ~seconds of grace, then **suspension**: sockets freeze, timers stop, and if a `beginBackgroundTask` is outstanding and unbalanced, **the system kills the app** (Apple's `beginBackgroundTask(expirationHandler:)` doc: "Apps running background tasks have a finite amount of time… If you don't call [end] for each task before time expires, the system kills the app"; the expiration handler is called *before* expiry as a last chance; read the budget via `backgroundTimeRemaining`). In practice the window is on the order of **~10 seconds** (device/state dependent — never hardcode it; branch on `backgroundTimeRemaining`).
- OpenClient's architecture doc confirms the platform truth from the other side: on-device generation is *impossible* in background ("a standard background task cannot keep using Metal") — the same holds for network streams at the OS level once suspended.
- **Strategy (matches handoff copy "Sends when homelab is back"):**
  1. On `scenePhase → .background` (or `applicationDidEnterBackground`): **begin** a background task *before* anything else; simultaneously snapshot the in-flight message (partial text, model, conversation ID) to disk.
  2. Try to **drain** the SSE stream to `[DONE]` within the window (short replies often finish); on expiration handler: **cancel** the task, persist the partial with a "stopped" marker, `endBackgroundTask` (always — in both paths).
  3. On foreground: reconcile — if the server kept generating (it may have; cancel is client-side only), re-fetch isn't possible over plain SSE, so present the partial + Regenerate; queued *outgoing* messages send when reachable.
  4. Realtime WebSocket: same treatment — expect the socket to die; save transcript, show "Voice ended — reconnect?" rather than a frozen orb.
  5. Don't reach for `UIBackgroundModes: fetch`/`processing` to keep streams alive — they schedule *app launches*, not continuous sockets; `remote-notification` exists for CloudKit wakeups, and `audio` only for genuine audio continuation (§5.2).
- Low-power/thermal states shorten these windows further; treat every background second as borrowed.

### 6.4 Low Power Mode

- LPM throttles CPU/GPU and suspends most background activity (background fetch, mail, some timers drift). For our server-backed app the UX impact is small, but: retry/backoff timers and the "Retrying in 8 s" countdown should be **tolerant of drift** (recompute from a deadline, not a ticking timer); don't run heavy Markdown/image post-processing eagerly under LPM; if on-device models ever arrive, LPM will halve their throughput (OpenClient's MLX path is where this bites).
- Test the whole first-run + streaming flow with LPM on — it's free to test and catches timer-assumption bugs.

### 6.5 Dynamic Type XXXL / accessibility sizes

- The handoff fixes chip truncation at ~190 pt and uses two-line model rows; at AX sizes (Accessibility › Display Zoom & Size › Largest, and per-app font scaling up to XXXL/accessibility5) fixed-height rows clip. Rules: intrinsic sizing everywhere (no hardcoded row heights), `.minimumScaleFactor(0.8)` only as a last resort on the model chip, test the composer card + "Thought for 14s" block + voice status labels at the largest sizes, and honor VoiceOver labels from the canvas (screen boards carry them). Liquid Glass readability at iOS 27's glass-clarity slider extremes is a separate handoff note — check text contrast at both slider ends.

### 6.6 iPad: Stage Manager, Split View, resizing

- Scenes resize live (Split View drag, Stage Manager window, external-display windowing). The R4-ipad layout (always-open 320 pt sidebar, centred 680 pt column, always-open composer card) must survive **narrow** variants: drive layout from `horizontalSizeClass` + actual width, not device idiom alone; a 320 pt sidebar + chat can't coexist below ~700 pt — collapse the sidebar to a button (the R2 sidebar drawer pattern) at narrow widths.
- Resizing *mid-stream* must not break scroll anchoring (pin-to-bottom while user is at bottom; re-pin after resize) or the keyboard/composer card state. Test: stream a long reply while dragging the Split View divider.
- Stage Manager + hardware keyboard: menu shortcuts, focus routing between sidebar and composer; drag-and-drop of text/images into the chat is expected behavior on iPad (OpenClient supports drag/drop from any app — good parity bar).

### 6.7 Misc device gremlins worth a test-matrix row

- **Keyboard:** model-menu opening dismisses the keyboard (handoff R3-modelmenu); hardware keyboards + full-size keyboard on iPad; keyboard height changes during dictation→composer insertion.
- **Screen lock during TTS:** if we ship without `audio` background mode, locking pauses read-aloud — make the mini-player state honest about it (§5.2 decision).
- **AirPlay/CarPlay:** TTS mini-player should offer AirPlay routing for free via `.playback`; CarPlay is out of scope but don't block it architecturally.
- **First-launch permission storm ordering:** mic prompt only on first dictation tap (not launch); local-network prompt only on first LAN connection attempt; photo-picker needs nothing (PHPicker). Stagger prompts by use, never batch at onboarding — better review story and better conversion.
- **Timezone/clock:** server reachability checks shouldn't depend on device clock sanity (TLS cert expiry checks do — use the device clock but don't cache "cert valid" beyond session).

---

## 7. Verification matrix (run before first TestFlight upload)

| # | Check | How |
|---|---|---|
| 1 | LiteLLM w/ master key → `/model/info` 200, capabilities render | review server |
| 2 | LiteLLM w/ virtual key (`llm_api_routes` only) → `/model/info` 403 → app still "Connected", ID-guessing active | review server, second key |
| 3 | LiteLLM w/ no key configured → 200 without auth | fresh container |
| 4 | Ollama direct (`:11434/v1`) → `/model/info` 404 → graceful | docker |
| 5 | vLLM reasoning model → `delta.reasoning` renders in thinking block | any GPU box |
| 6 | LiteLLM+DeepSeek → `delta.reasoning_content` renders | review server |
| 7 | nginx in front of LiteLLM with default buffering → buffering detected & hint shown | test box |
| 8 | `http://100.x.y.z:4000` (Tailscale) connects; `https://public.example.com` with bad cert refused | two profiles |
| 9 | Self-signed HTTPS LAN server → trust flow w/ fingerprint, revocation on cert change | test box |
| 10 | Local Network permission **denied** → LAN timeout path shows actionable banner, not generic error | real device, Settings toggle |
| 11 | Background mid-stream → partial persisted, no kill, reconcile on return | real device |
| 12 | AirPods: dictation (HFP/high-quality-recording), TTS (A2DP), route-change during both | real device + AirPods |
| 13 | Dynamic Type XXXL + iPad Split View drag during streaming | simulator + device |
| 14 | `plutil -lint` on Info.plist/PrivacyInfo; Xcode privacy-manifest warnings = 0 | CI |
| 15 | Export-compliance questionnaire skipped on upload (key present, `NO`) | ASC upload log |

## Sources

- OpenClient LLM: https://github.com/ArtCC/openclient-llm (README.md, ARCHITECTURE.md, LiteLLM.md, TestFlight/WhatToTest.en-US.txt, openclient-llm/Shared/Resources/en.lproj/InfoPlist.strings, PrivacyInfo.xcprivacy); App Store id6761379499; TestFlight MDxfUnGc
- Enchanted: https://github.com/gluonfield/enchanted (README; Apache-2.0; App Store id6474268307); successor "Jaz"
- Heat: https://github.com/nathanborror/Heat (MIT) · LocalAI: https://github.com/mudler/LocalAI (MIT) · Speaches: https://github.com/speaches-ai/speaches (MIT) · Kokoro-FastAPI: https://github.com/remsky/Kokoro-FastAPI (Apache-2.0) · openwebui-ollama-proxy: https://github.com/voluminor/openwebui-ollama-proxy
- LiteLLM source (main @ 2026-12-21): `litellm/proxy/proxy_server.py` (`/model/info`, `/v1/model/info` route defs), `litellm/proxy/auth/route_checks.py` (`non_proxy_admin_allowed_routes_check`, info-route branch), `litellm/proxy/auth/auth_utils.py` (`require_proxy_allowed_route` 403), `litellm/proxy/_types.py` (`LiteLLMRoutes.info_routes`); docs: https://docs.litellm.ai/docs/reasoning_content (reasoning_content standardization v1.63.0, `supports_reasoning`, `reasoning_effort_levels`, thinking_blocks/tool-calling warning), https://docs.litellm.ai/llms.txt
- vLLM reasoning outputs (field rename warning): https://docs.vllm.ai/en/latest/features/reasoning_outputs.html
- Ollama: https://docs.ollama.com/capabilities/thinking (native thinking API) · https://docs.ollama.com/api/openai-compatibility (OpenAI-compat endpoint matrix, audio quirks, reasoning_effort aliases)
- Tailscale "Enabling HTTPS" (Let's Encrypt, *.ts.net, CT ledger, 90-day expiry; validated Dec 2025): https://tailscale.com/kb/1153 → https://tailscale.com/docs/how-to/set-up-https-certificates ; issues: https://github.com/tailscale/tailscale/issues/21371 (NE displacement), /21677 (Private Relay), /20791 (local network access toggle)
- ATS: https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity (+ subpages `nsallowslocalnetworking`, `nsexceptiondomains`, `nsallowsarbitraryloads`) — iOS 17+ IP-address rule; CIDR keys
- omi ATS script (100.64/10 not covered by NSAllowsLocalNetworking): https://github.com/BasedHardware/omi/blob/main/app/scripts/generate_ios_dev_info_plist.sh (issues #11730/#11652/#11782)
- TREK review notes (self-hosted app, App Review precedent): https://github.com/liketrek/TREK/blob/main/client/fastlane/metadata/review_information/notes.txt
- romm-ios-app Tailscale/HTTP solution (private-range URLSessionDelegate): https://github.com/ilyas-hallak/romm-ios-app/blob/main/docs/TAILSCALE_HTTP_SOLUTION.md
- Local-network denial = opaque timeout: https://github.com/mikirejf/t3code/issues/4 ; https://github.com/danielnoon/hoard/issues/14
- NSLocalNetworkUsageDescription: https://developer.apple.com/documentation/bundleresources/information-property-list/nslocalnetworkusagedescription
- Export compliance: https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations ; https://developer.apple.com/documentation/bundleresources/information-property-list/itsappusesnonexemptencryption ; https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/
- TestFlight: https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview (90 days, 100 internal / 10,000 external, first-build review) ; /add-internal-testers ; /provide-test-information
- App Review Guidelines 2.1(a), 4.2: https://developer.apple.com/app-store/review/guidelines/
- Required Reason APIs (May 1, 2024 enforcement): https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api ; https://developer.apple.com/support/upcoming-requirements/ (Xcode 26/iOS 26 SDK Apr 2026; iOS 13 min Sep 2026; age rating Jan 2026; DSA EU Feb 2025)
- beginBackgroundTask: https://developer.apple.com/documentation/uikit/uiapplication/beginbackgroundtask(expirationhandler:)
- AVAudioSession: /category-swift.struct/playandrecord ; /categoryoptions-swift.struct/allowbluetootha2dp ; /categoryoptions-swift.struct/bluetoothhighqualityrecording (iOS 26.0+)
- CKSharingSupported: https://developer.apple.com/documentation/bundleresources/information-property-list/cksharingsupported
- UIBackgroundModes: https://developer.apple.com/documentation/bundleresources/information-property-list/uibackgroundmodes
- nginx X-Accel-Buffering / proxy_buffering: http://nginx.org/en/docs/http/ngx_http_proxy_module.html
