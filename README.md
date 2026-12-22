# Local AI Chat

A native iOS 26+ SwiftUI client for private, self-hosted, OpenAI-compatible AI
stacks. Point it at your own server — LiteLLM, Ollama, LocalAI, Speaches,
Kokoro, vLLM, or anything that speaks the OpenAI API — and chat, dictate, listen,
generate images, and talk hands-free, without a middleman.

**Zero telemetry. Zero analytics. Zero cloud servers of ours.** Every request
goes only to the endpoint you configure and, if you turn it on, your own iCloud.

> Status: pre-1.0, under active development. The working name is "Local AI Chat";
> the final name and icon are still open (see Issue #4).

## Why

Self-hosted web UIs feel like PWAs: sluggish scroll, cramped composers, no
native gestures. Local AI Chat is built for the homelab audience instead:

- **Strict progressive disclosure** — controls appear only when the connected
  server actually offers that capability. No dead buttons, no clutter.
- **One endpoint, independent model pickers** — a single server profile, with a
  separate default model for chat, dictation, read-aloud, live voice, and image
  generation.
- **Streaming everything** — Markdown with stable, incrementally-rendered blocks,
  collapsible reasoning ("Thought for Ns") across LiteLLM, vLLM, and Ollama
  backends, and a composer that morphs between idle, focused, and voice modes.
- **Private by construction** — API keys, custom headers, and TLS pins live only
  in the device-local Keychain (`kSecAttrSynchronizable = false`). They never
  enter iCloud, logs, or sync. Shared chats sync through iCloud Family Library;
  private chats stay in your own private CloudKit database.

## Features

| Area | What you get |
|---|---|
| Chat | Streaming Markdown, code blocks with copy, vision attachments, regenerate / branch / try-another-model, offline queueing with "Sends when \<server\> is back" |
| Reasoning | Multi-backend parsing: `reasoning_content` (LiteLLM), `reasoning` (vLLM), `thinking` (Ollama), and inline `<think>` tags, with thinking duration |
| Dictation | 16 kHz mono WAV upload to `/v1/audio/transcriptions` (Whisper, Speaches, LocalAI), live waveform, insert-or-send |
| Read Aloud | `/v1/audio/speech` (Kokoro and friends) in a floating mini-player; Markdown and thinking stripped before synthesis |
| Image Generation | `/v1/images/generations` (`b64_json` or authenticated URL), inline preview, full-screen lightbox, save to Photos |
| Live Voice | `/v1/realtime` WebSocket with hardware echo cancellation (`.voiceChat` + AEC), barge-in, live captions, transcript return |
| Family Library | iCloud zone-wide sharing of server profiles (name + URL only), model customizations, and shared chats — secrets never sync |
| Native iOS | App Intents and Action Button (`AskHomelab`, `StartLiveVoice`, `StartDictation`, `NewChat`), on-device `FoundationModels` auto-titling (offline, private), Liquid Glass floating controls, iOS 27 enhancements gated with `#available(iOS 27, *)` |
| Networking | Self-signed TLS pinning (TOFU, explicit re-trust on change), an app-level ATS guard that allows plain HTTP only on private / Tailscale CGNAT / loopback / `.local` hosts and enforces HTTPS for public hosts |

## Quickstart

You need an OpenAI-compatible server reachable from your iPhone. The app
normalizes the base URL (trailing slashes stripped, `/v1` never duplicated) and
probes `/v1/models` on connect.

### 1. Expose your server

**Tailscale Serve (recommended — real HTTPS, no ATS exceptions):**

```bash
tailscale serve --bg --https=443 http://127.0.0.1:4000   # LiteLLM example
```

Then use `https://<machine>.<tailnet>.ts.net` in the app — no port, no path.

**LAN (same Wi-Fi):** use the server's address directly, e.g.
`http://192.168.1.10:11434` for Ollama or `http://192.168.1.10:4000` for
LiteLLM. Plain HTTP is allowed only for private, Tailscale CGNAT
(`100.64.0.0/10`), loopback, and `.local` hosts.

### 2. Connect in the app

1. Open **Connect**, enter a name (e.g. `homelab`) and the base URL above.
2. Add an API key only if your server requires one (LiteLLM master/virtual key).
   Custom HTTP headers are supported for gateways that need them.
3. Tap **Connect**. The app discovers models via `GET /v1/models` (and optional
   `/model/info`), detects capabilities, and shows the **Found** screen.
4. Pick defaults per modality (chat, dictation, speech, realtime, image) and
   start chatting. If a feature isn't detected, its control simply doesn't
   appear — add it later in **Settings › Models**.

### 3. Example backends

| Backend | Typical base URL | Notes |
|---|---|---|
| LiteLLM | `http://<host>:4000` or `https://<host>.ts.net` | Best fit: `/model/info` capability metadata, reasoning passthrough |
| Ollama | `http://<host>:11434` | Chat + vision; capability detection falls back to model-ID heuristics |
| LocalAI | `http://<host>:8080` | Chat, STT, TTS, images |
| Speaches | `http://<host>:8000` | Whisper-compatible speech-to-text |
| Kokoro | via LiteLLM / LocalAI gateway | Text-to-speech model for Read Aloud |

Self-signed HTTPS? The app shows the SHA-256 fingerprint on first encounter and
asks you to trust it explicitly; a changed fingerprint requires re-trust.

## Local development

Requirements: macOS with Xcode 26+, [XcodeGen](https://github.com/yonaskolb/XcodeGen)
2.49.1, Python 3 (for the mock server). The Xcode project is generated, never
committed — `LocalAIChat.xcodeproj` is gitignored.

```bash
xcodegen generate                                   # regenerate LocalAIChat.xcodeproj
swift test --package-path Packages/LocalAIChatCore  # pure-Swift core tests
python3 tools/mock-server/server.py --port 8089     # zero-dependency mock OpenAI server
python3 -m unittest discover -s tools/mock-server   # mock-server tests
```

Then open `LocalAIChat.xcodeproj` and run the `LocalAIChat` scheme on an
iPhone 17 / iPad simulator. The mock server implements all six OpenAI endpoints
plus `/model/info` and WebSocket `/v1/realtime`, with fault injection
(`--fail-stt`, `--offline`, `--latency-ms`, `--self-signed-tls`) for testing
offline and partial-failure states.

### Layout

```text
project.yml                    # XcodeGen spec — the only project definition
Packages/LocalAIChatCore/      # Pure Swift 6, Linux-portable SPM package
  Sources/LACModels/           # Sendable + Codable domain contracts
  Sources/LANetworking/        # OpenAI client, SSE, reasoning, TLS, realtime
  Sources/LAPersistence/       # GRDB SQLite, outbox, CKSyncEngine, Keychain
  Sources/LAAudio/             # Pure DSP / ring buffers / state machines
  Sources/LAFeatureState/      # @Observable view models & UI state machines
App/                           # Thin iOS 26+ SwiftUI app target
Tests/                         # LocalAIChatTests + LocalAIChatUITests
tools/mock-server/             # Python 3 mock server + tests
fastlane/                      # Fastfile, Appfile, Matchfile (Match, App Store)
.github/workflows/             # ci.yml, testflight.yml
docs/                          # ARCHITECTURE.md, PLAN.md, research/, TESTFLIGHT_RUNBOOK.md
```

## CI

- **`ci.yml`** (PRs and `main`, no Apple secrets): YAML/plist validation and
  mock-server tests on `ubuntu-24.04`; XcodeGen + `LocalAIChatCore` tests,
  `LocalAIChatTests`, and serial `LocalAIChatUITests` against the mock server
  on `macos-26` (Xcode 26), uploading screenshots and `.xcresult` artifacts.
- **`testflight.yml`** (tags `v*` or manual dispatch): Xcode 27.1 on
  `xcode-27`, Fastlane + Match, TestFlight upload. See
  [`docs/TESTFLIGHT_RUNBOOK.md`](docs/TESTFLIGHT_RUNBOOK.md) for the release
  checklist, including the one-time Match bootstrap and external-review notes.

## Privacy

No accounts, no analytics, no third-party SDKs that phone home. The app's
privacy manifest declares **Data Not Collected**. API keys and TLS pins never
leave the device. See `App/PrivacyInfo.xcprivacy` and
`docs/research/08-reference-apps-and-pitfalls.md`.

## Contributing

Issues and pull requests are welcome. Read `docs/ARCHITECTURE.md` and
`docs/PLAN.md` first — they define the module contracts and wave plan. Keep
changes inside the module you own, add Swift Testing tests, and never commit
secrets or the generated `.xcodeproj`.

## Acknowledgements

Design and research notes live in `docs/research/` (00–10), including the
`dbirks/cawcaw` Fastlane/CI audit and lessons from shipped self-hosted clients
such as OpenClient and TREK.
