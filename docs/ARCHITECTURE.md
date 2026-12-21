# Architecture Specification — Local AI Chat (iOS 26+ Native SwiftUI)

Last updated: 2026-12-21 · Owner: David (`dbirks`) · Status: Approved for implementation

> **Guiding Philosophy:** `design/handoff/` defines the product, information architecture, Quiet Glass dark aesthetic, progressive disclosure rules, and copy tone — **not** a pixel-by-pixel HTML clone mandate. Whenever native iOS 26/27 SwiftUI offers a calmer, cleaner, more idiomatic control (system `.glassEffect`, `Form`/`.insetGrouped`, `.searchable`, `.sheet` detents, native `PhotosPicker`, semantic colors, native gestures), prefer idiomatic SwiftUI.

---

## 1. Platform, Targets & Toolchain

- **Platform:** iOS & iPadOS, **deployment target iOS 26.0** (`iOS 27` features gated with `#available(iOS 27, *)`).
- **Swift:** Swift 6.0 language mode, `SWIFT_STRICT_CONCURRENCY = complete`.
- **Zero telemetry / zero middleman servers:** All network traffic goes solely to the user's configured OpenAI-compatible endpoint and Apple CloudKit.
- **Working Identifiers (single source of truth in `project.yml` + `fastlane/`):**
  - Display Name (working): `Local AI Chat` (swappable once Issue #3 decides final name)
  - Bundle ID: `com.davidbirks.localaichat`
  - CloudKit Container: `iCloud.com.davidbirks.localaichat`
- **Project Generation:** **XcodeGen 2.49.1** (`project.yml`). `LocalAIChat.xcodeproj` is gitignored and regenerated cleanly in CI; `project.yml` is the sole Xcode project definition.
- **Core v1 Scope = Single App Target:** Zero extra provisioning profiles for fast TestFlight bootstrap (App Intents + on-device `FoundationModels` run inside the main app target). WidgetKit `ControlWidgetButton` / Live Activities live in a planned **v1.1 Extension Pack**.

---

## 2. Repository & Module Layout

Structured explicitly for **parallel `pi-orch` worker ownership** with disjoint files and one-directional dependencies:

```
LACModels  <──  LANetworking   <──┐
           <──  LAPersistence  <──┼──  LAFeatureState  <──  App (SwiftUI)
           <──  LAAudio        <──┘
```

```text
local-ai-chat/
├── project.yml                         # XcodeGen 2.49.1 spec (App, Tests, UITests)
├── Package.swift / Packages/
│   └── LocalAIChatCore/                # Pure Swift 6, Linux-portable SPM package
│       ├── Package.swift
│       ├── Sources/
│       │   ├── LACModels/              # Sendable+Codable domain & DTO contracts
│       │   ├── LANetworking/           # OpenAI client, SSE, reasoning, TLS, realtime
│       │   ├── LAPersistence/          # GRDB SQLite store, outbox, CKSyncEngine, Keychain
│       │   ├── LAAudio/                # Pure DSP/ring-buffer/metering + audio FSMs
│       │   └── LAFeatureState/         # @Observable ViewModels & UI state machines
│       └── Tests/
│           ├── LACModelsTests/
│           ├── LANetworkingTests/
│           ├── LAPersistenceTests/
│           ├── LAAudioTests/
│           └── LAFeatureStateTests/
├── App/                                # Thin iOS 26+ SwiftUI app target
│   ├── LocalAIChatApp.swift            # Root App, AppDelegate/SceneDelegate (CKShare)
│   ├── Info.plist
│   ├── LocalAIChat.entitlements
│   ├── PrivacyInfo.xcprivacy
│   ├── Resources/Assets.xcassets/      # AppIcon placeholder + custom Robot glyph
│   ├── Theme/                          # ThemeColors, Typography, GlassTokens, ModelIconTile
│   ├── Services/                       # iOS AVFoundation audio, Keychain, Haptics, TitleGen
│   ├── Intents/                        # AppIntents + AppShortcutsProvider
│   └── Features/
│       ├── Setup/                      # First-run Connect + Found
│       ├── Chat/                       # Home, ChatView, MessageBody (Textual), Banners, MiniPlayer
│       ├── Composer/                   # Adaptive Glass Composer, ModelChip, ModelMenu, DictationBar
│       ├── LiveVoice/                  # Full-screen dark voice orb + captions + barge-in
│       ├── Sidebar/                    # iPhone slide-over drawer + iPad NavigationSplitView
│       ├── Settings/                   # Settings hub, Server, Models, ModelEditor, Appearance, Privacy
│       └── Family/                     # FamilyLibrary, UICloudSharingController bridge, Join flow
├── Tests/
│   ├── LocalAIChatTests/               # iOS-only unit & snapshot tests (swift-snapshot-testing)
│   └── LocalAIChatUITests/             # XCUITest + deterministic Simulator screenshot capture
├── tools/
│   └── mock-server/                    # Zero-dep Python 3 mock OpenAI server + fault injection + tests
├── fastlane/                           # Fastfile, Appfile, Matchfile, Gemfile, Gemfile.lock
├── .github/workflows/
│   ├── ci.yml                          # PR & main: Linux static + macos-26 (Xcode 26.6) tests + screenshots
│   └── testflight.yml                  # Release: xcode-27 (Xcode 27.1) + Match + TestFlight upload
└── docs/
    ├── ARCHITECTURE.md                 # This contract
    ├── PLAN.md                         # Wave-by-wave build & orchestration plan
    ├── DESIGN_BRIEF.md
    └── research/                       # Detailed research artifacts (00–10)
```

---

## 3. Core Subsystem Contracts

### 3.1 `LACModels` (Contract Layer — Lands First)
Pure `Sendable`, `Codable`, `Equatable`, `Identifiable` value types:
- `ServerProfile`: `id`, `name` (default `"homelab"`), `baseURL`, `allowPrivateChats: Bool` (default `true`), `updatedAt`. **Never holds API keys or custom header values.**
- `ServerSecrets` (device-local Keychain only): `apiKey: String?`, `customHeaders: [HTTPHeaderPair]`, `tlsPins: [String: TLSPinRecord]`.
- `ModelCapability`: `chat`, `vision`, `tools`, `reasoning`, `dictation`, `speech`, `imageGeneration`, `realtime`, `hidden`.
- `ModelDescriptor`: `id` (raw ID), `detectedCapabilities: Set<ModelCapability>`, `source: CapabilitySource` (`.serverInfo`, `.heuristic`, `.manual`).
- `ModelCustomization` (synced in Family Library): `rawModelID`, `displayName`, `icon: ModelIcon` (9 SF presets + custom `robot` + `.photo(assetID)`), `color: ModelTileColor` (gray, purple, blue, teal, green, orange), `capabilityOverrides: [ModelCapability: Bool]`, `hidden: Bool`, `updatedAt`.
- `ModalityDefaults` (per-user preferences): `chatModelID`, `dictationModelID`, `speechModelID`, `speechVoiceID`, `realtimeModelID`, `realtimeVoiceID`, `imageModelID`.
- `Conversation`: `id`, `title`, `isPrivate: Bool`, `createdByParticipantID`, `createdByName`, `createdByColorIndex`, `defaultModelID`, `createdAt`, `updatedAt`, `isDeleted: Bool`.
- `ChatMessage`: `id`, `conversationID`, `role` (`user`, `assistant`, `system`), `content`, `reasoningContent: String?`, `reasoningDurationSeconds: Double?`, `modelID: String?`, `authorParticipantID: String?`, `authorName: String?`, `status` (`queued`, `streaming`, `sent`, `failed`), `failureReason: String?`, `attachments: [MessageAttachment]`, `generatedImageAssetID: String?`, `createdAt`.
- `ServerCapabilitiesSnapshot`: computed availability of `chat`, `vision`, `dictation`, `speech`, `imageGeneration`, `realtime` combining configured/detected models + live endpoint health. Drives strict progressive disclosure.

### 3.2 `LANetworking` (OpenAI-Compatible Gateway + Audio + Realtime + TLS)
- **Single Entry Endpoint:** URL normalizer strips trailing slashes, preserves `/v1` without duplicating `/v1/v1`, auto-probes `/v1/models` if `/models` 404s.
- **Discovery:** `GET /v1/models` (mandatory) + optional `GET /model/info` (401/403/404/405/HTML treated gracefully as "no metadata", never a connection error).
- **Capability Detection & Name Tidying:** `/model/info` → ID heuristics (`whisper*`, `kokoro*`/`tts*`/`speech*`, `flux*`/`sd*`/`dall-e*`/`gpt-image*`, `*realtime*`/`*live*`, `*embed*`/`*rerank*`) → user overrides always win. `ModelNameTidier` strips quant/date suffixes (`qwen3-27b-instruct-2507-q4_k_m` → `Qwen3 27B`).
- **Chat & Vision Streaming (`POST /v1/chat/completions`):**
  - Off-MainActor SSE byte stream parser (`URLSession.bytes`), bounded 64 KiB error parsing (`{"error":{"message":...}}`, `{"error":"..."}`, FastAPI `{"detail":...}`).
  - Multi-backend `ReasoningParser` priority chain: `delta.reasoning_content` (LiteLLM) → `delta.reasoning` (vLLM) → `delta.thinking` (Ollama) → inline `<think>`/`<thinking>`/`<reasoning>` tag state machine, measuring wall-clock thinking duration.
  - Vision attachments resized/compressed to JPEG base64 data URLs; text/PDF attachments extracted cleanly.
- **Dictation (`POST /v1/audio/transcriptions`):** Temp-file multipart upload of **16 kHz mono WAV PCM** (`dictation.wav`, `audio/wav`) for max compatibility with Whisper/Speaches/LocalAI; tolerates JSON or plain text response.
- **Read Aloud (`POST /v1/audio/speech`):** Markdown/code/thinking stripped before request; `mp3` default with `wav` fallback; no blind auto-retry on timeout.
- **Live Voice (`/v1/realtime`):** `URLSessionWebSocketTask` (`wss://.../v1/realtime?model=...`), Bearer auth, GA protocol (`session.type`, nested `session.audio.output`) with legacy fallback negotiation from `session.created`, `pcm16` 24 kHz mono bidirectional, instant `response.cancel` + playback flush on barge-in.
- **Image Generation (`POST /v1/images/generations`):** Supports both `b64_json` and authenticated `url` fetch (using server headers + TLS delegate), caches to local asset store + CloudKit `CKAsset`.
- **Self-Signed TLS Pinning (TOFU):** Dedicated `URLSession` per origin; exact host+port match (`wss` maps to `https`); first encounter shows SHA-256 fingerprint and requires explicit user confirmation; changed pin requires explicit re-trust (never silent overwrite).
- **ATS & Tailscale (`100.64.0.0/10`):** `NSAllowsLocalNetworking` does **not** cover Tailscale CGNAT IPs. Ship `NSAllowsArbitraryLoads = YES` paired with an **app-level runtime guard** permitting plain HTTP *only* for private RFC1918, Tailscale CGNAT `100.64.0.0/10`, loopback, link-local, or `.local` hosts, enforcing HTTPS for all public hosts (documented clearly in App Review notes).

### 3.3 `LAPersistence` (GRDB SQLite + Dual `CKSyncEngine` + Keychain)
- **Why `CKSyncEngine` + GRDB (SQLite) over Core Data / SwiftData:**
  - SwiftData has no CloudKit multi-user sharing API.
  - `NSPersistentCloudKitContainer` struggles with clean cross-zone separation, read-only permissions, and Linux unit testing.
  - `CKSyncEngine` + GRDB gives deterministic transactional outbox sync, explicit 250-record batching, rock-solid testability via `MockCloudKitSyncEngine`, and exact control over streaming writes.
- **Zone Topology:**
  - `FamilyLibraryZone` in owner's `privateCloudDatabase`, shared via zone-wide `CKShare(recordZoneID:)` → participants sync via `sharedCloudDatabase`. Holds: `ServerProfile` (name + baseURL only), `ModelCustomization`, shared `Conversation`, shared `Message` (with `CKAsset` images), `Member`, `MemberStatus`.
  - `PrivateChatsZone` in each user's own `privateCloudDatabase` (never shared). Holds: private `Conversation`, private `Message`, `UserPreferences`.
  - **Two `CKSyncEngine` instances** (one for `privateCloudDatabase`, one for `sharedCloudDatabase`), each persisting its `CKSyncEngine.State.Serialization` atomically alongside fetched records.
- **Streaming Persistence Rule:** **Never write SSE token deltas to CloudKit.** Stream deltas in memory/local buffer; perform **exactly one terminal DB + CloudKit outbox write** when the message completes (`sent`) or stops/fails (`failed`). On cold relaunch, finalize any lingering local `streaming` row once.
- **Keychain Security:** `kSecClassGenericPassword`, `kSecAttrSynchronizable = false`, `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`. API keys, custom header values, and TLS pins NEVER leave the device and NEVER sync to iCloud.

### 3.4 `LAAudio` & iOS Audio Services
- Pure Swift `LAAudio`: PCM16 lock-free/actor ring buffer, dB RMS metering for dictation waveform & voice orb amplitude, dictation/TTS/realtime state machines.
- iOS `App/Services/Audio/`:
  - Dictation: `AVAudioRecorder` 16 kHz mono WAV PCM + 30 Hz meter polling.
  - Read Aloud: `AVAudioPlayer` (buffered) / `AVPlayer` (streamed), `.playback` audio session, interruption & route-change observers.
  - Live Voice: `AVAudioEngine` with `.playAndRecord` + `.voiceChat` mode + `inputNode.setVoiceProcessingEnabled(true)` (hardware AEC), `AVAudioConverter` 48 kHz ↔ 24 kHz PCM16, `AVAudioPlayerNode` low-latency buffer scheduling (`#available(iOS 27, *)` `playAudio()` where supported), `.bluetoothHighQualityRecording` on iOS 26+ AirPods.

### 3.5 SwiftUI UI, Liquid Glass, Markdown & iOS 26/27 Features
- **Markdown Rendering:** **`gonzalezreal/textual` (>= 0.5.0)** wrapped in our `StreamingMarkdownBuffer`: finalized blocks keep stable IDs and never re-parse; active tail throttled ~40 ms; unclosed code fences get synthetic closing ` ``` ` during streaming; reasoning stripped upstream into collapsible `"Thought for Ns"` disclosure.
- **Liquid Glass Discipline:**
  - Floating controls ONLY (top bar buttons, composer card/pill, model chip, image mode chip, offline/partial banners, read-aloud mini-player, jump-to-latest pill). NEVER on message bubbles or the scrolling conversation canvas.
  - Single persistent composer container + single persistent primary action button inside `GlassEffectContainer` with stable `glassEffectID("composer")` / `glassEffectID("composer-action")` so idle ↔ focused and Live Voice ↔ Send ↔ Stop morph seamlessly.
  - Hosted via iOS 26 `safeAreaBar(edge: .bottom)` with `.scrollDismissesKeyboard(.interactively)`.
  - Automatically adapts to iOS 27's system Liquid Glass clarity slider; custom animations (caret pulse, orb breathing) honor `accessibilityReduceMotion`.
- **Adaptive Composer Rules (Strict Progressive Disclosure):**
  - Never show disabled/dead controls for unconfigured features.
  - Idle row has at most 3 elements (`+` when vision/images enabled, capsule field with optional inline mic when dictation enabled, solid primary action when live voice enabled or text present).
  - Single chat model displays chip without menu chevron.
  - Offline mode hides mic, live voice, and image mode while keeping text entry active with `"Sends when <server> is back"` queue badge.
  - Partial feature failure (e.g. STT 503) hides only that control + shows a one-time dismissible notice + restores silently when background probe recovers.
- **Native iOS 26/27 Enhancements (Core v1, Single Target):**
  - **App Intents (`AppShortcutsProvider`):** `AskHomelabIntent`, `StartLiveVoiceIntent`, `StartDictationIntent`, `NewChatIntent` — works from Siri, Shortcuts, Spotlight, and iPhone Action Button.
  - **On-device `FoundationModels` Auto-Titler (iOS 26+):** Optional 100% private local 3–5 word chat title generation (`SystemLanguageModel.default.isAvailable`), with clean fallback to homelab title generation or first-line truncation. (`PrivateCloudComputeLanguageModel` explicitly excluded.)
  - **iOS 27 `#available(iOS 27, *)` enhancements:** Native swipe actions on scroll rows where helpful, auto-minimizing chrome while reading long responses, `AsyncImage` custom `URLSession` caching.

---

## 4. CI/CD, Testing & TestFlight Pipeline

- **Zero-Dependency Local Mock Server (`tools/mock-server/`):** Python 3 HTTP + WebSocket server implementing all 6 OpenAI endpoints + `/model/info` + controllable fault modes (`--fail-stt`, `--offline`, `--latency-ms`, `--self-signed-tls`). Powers local tests AND GitHub Actions UI/screenshot tests!
- **`ci.yml` (PRs & `main`, zero Apple secrets):**
  1. `ubuntu-24.04`: YAML lint, `project.yml` schema check, Python mock-server unit tests, SwiftPM Linux core test check (optional `swift:6` container).
  2. `macos-26` (Xcode pinned `26.6`, XcodeGen `2.49.1`): generate `LocalAIChat.xcodeproj`, run `LocalAIChatTests` (Swift Testing + `swift-snapshot-testing` 1.19.7), boot mock server, run serial `LocalAIChatUITests` on iPhone 17 + iPad Simulator, upload `screenshots/**/*.png` + `.xcresult` artifacts.
- **`testflight.yml` (Tags `v*` / manual `workflow_dispatch` / post-CI `main`):**
  - `environment: testflight`, non-cancelling concurrency group `testflight-${{ github.repository }}`.
  - Runner `xcode-27` (Xcode pinned `27.1`, fallback `macos-26` + `26.6`), Ruby 3.4, Fastlane pinned in `Gemfile.lock`.
  - Match repo `dbirks/ios-certificates` on branch **`master`** (read-only by default; one-time `force_match_write` bootstrap for `com.davidbirks.localaichat`).
  - `latest_testflight_build_number(initial_build_number: 0) + 1`, manual App Store signing, `upload_to_testflight` (`skip_submission: true` for routine builds; external group distribution gated behind explicit `distribute_external` input).
- **Compliance Baked In:** `PrivacyInfo.xcprivacy` (`CA92.1`, `C617.1`, `E174.1`), `ITSAppUsesNonExemptEncryption = NO`, `CKSharingSupported = YES`, `UIBackgroundModes = [remote-notification, audio]`, `NSMicrophoneUsageDescription`, `NSPhotoLibraryAddUsageDescription`, `NSLocalNetworkUsageDescription`, `NSCameraUsageDescription` (only if camera item is enabled).

---

## 5. Reference Research Docs

All deep-dive specs backing this contract live in `docs/research/`:
- `00-DECISION-DIGEST.md` — Executive summary
- `01-cawcaw-fastlane-ci.md` — `dbirks/cawcaw` audit, Match, GitHub Actions, XcodeGen
- `02-ios26-liquid-glass-swiftui.md` — iOS 26/27 Liquid Glass & SwiftUI APIs
- `03-design-spec-chat-composer.md` — Chat, composer, model menu, voice, dictation, images, iPad
- `04-design-spec-settings-setup-family.md` — Sidebar, setup, settings, models, family sharing, errors
- `05-openai-protocol-audio-tls.md` — OpenAI endpoints, audio pipelines, TLS pinning, mock server
- `06-cloudkit-family-sync.md` — `CKSyncEngine` + GRDB architecture & schema
- `07-swift-architecture-testing.md` — Swift 6 SPM architecture, `Textual`, CI verification pyramid
- `08-reference-apps-and-pitfalls.md` — OpenClient/TREK lessons & TestFlight compliance
- `09-ux-polish-motion-a11y.md` — Visual audit, light/dark tokens, motion/haptics, accessibility
- `10-ios27-native-enhancements.md` — App Intents, `FoundationModels`, iOS 27 idioms, v1.1 phasing
