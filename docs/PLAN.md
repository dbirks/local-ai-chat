# Implementation Plan — Local AI Chat (Multi-Wave `pi-orch` Build)

Last updated: 2026-12-21 · Orchestrator: Antigravity · Worker Fleet: `pi-orch` (up to 6 Mistral 5, 2 Qwen 4, 1 Muse Glimmer)

## Worker Fleet & Token Discipline
- **Orchestrator** owns architecture, contracts, task briefs, code review, CI/screenshot visual inspection, git commits/pushes, and GitHub issue tracking. Keep orchestrator context light; delegate all substantial code, tests, and refactors to `pi` workers.
- **Worker Models:**
  - Up to **6 × Mistral 5** (`collective/david-birks/mistral-5-nano-95b-a7b:high`) — heavy Swift modules, SwiftUI screens, CloudKit/Networking/Audio implementations, XcodeGen/Fastlane configs.
  - Up to **2 × Qwen 4** (`collective/david-birks/qwen4-35b-a3b:high`) — focused modules, pure Swift state machines, unit tests, Python mock server, CI scripts (always remind Qwen 4 to write files in ≤ 200-line chunks to avoid output truncation).
  - Up to **1 × Muse Glimmer** (`collective/david-birks/muse-glimmer-1-5-30b:high`) — theme/tokens, copy/accessibility polish, SwiftUI motion/haptics/preview components (remind Muse Glimmer never to use `edit` tool or read `.png` files).
- **Disjoint Ownership Rule:** Every brief specifies exact files/directories owned. Workers never touch `git` state. Orchestrator reviews diff + runs CI (`gh run watch`), downloads Simulator screenshots (`gh run download`), inspects them, commits explicit paths, and pushes to `main`.

---

## Wave 0 — Project Scaffold, Contracts, Mock Server & Green CI (~1st milestone)
**Goal:** Establish the entire repo skeleton, `LACModels` contracts, Python mock OpenAI server, XcodeGen `project.yml`, Fastlane pipeline, and get a **green macOS GitHub Actions build + test run** on `main` before scaling parallel feature development.

| Slug | Model | Owns | Deliverable |
|---|---|---|---|
| `w0-models` | Mistral 5 | `Packages/LocalAIChatCore/Package.swift`, `Sources/LACModels/*`, `Tests/LACModelsTests/*` | Complete `Sendable+Codable` domain types, capability models, server/message/sync DTOs + unit tests |
| `w0-mock-server` | Qwen 4 | `tools/mock-server/*` | Zero-dep Python 3 mock OpenAI server (all 6 endpoints + `/model/info` + WebSocket `/v1/realtime` + fault flags + `unittest` suite) |
| `w0-ci-fastlane` | Mistral 5 | `project.yml`, `.gitignore`, `App/Info.plist`, `App/LocalAIChat.entitlements`, `App/PrivacyInfo.xcprivacy`, `fastlane/*`, `.github/workflows/ci.yml`, `.github/workflows/testflight.yml`, stub `App/LocalAIChatApp.swift` + stub `Tests/` | Clean XcodeGen + Fastlane Match (`master` branch) + CI workflow + TestFlight release workflow |

**Wave 0 Exit Gate:** Push to `main` → `ci.yml` runs on `ubuntu-24.04` (mock server tests + YAML lint) AND `macos-26` (Xcode 26.6 generates `LocalAIChat.xcodeproj`, compiles `LocalAIChatCore` + `LocalAIChat`, passes `LACModelsTests`!).

---

## Wave 1 — Core Engine Layer (`LANetworking`, `LAPersistence`, `LAAudio`, `LAFeatureState`)
**Goal:** Build and thoroughly unit-test every non-UI engine in parallel across all 8–9 worker slots.

| Slug | Model | Owns | Deliverable |
|---|---|---|---|
| `w1-net-discovery` | Mistral 5 | `LANetworking/URLNormalizer.swift`, `DiscoveryClient.swift`, `CapabilityDetector.swift`, `ModelNameTidier.swift`, `EndpointHealthMonitor.swift` + tests | `/v1/models`, optional `/model/info`, ID heuristics, name tidying, health probes |
| `w1-net-streaming` | Mistral 5 | `LANetworking/OpenAIClient.swift`, `SSEParser.swift`, `ReasoningParser.swift`, `ChatCompletionTypes.swift`, `MediaClients.swift` + tests | SSE byte streaming, multi-backend reasoning (`reasoning_content`/`reasoning`/`thinking`/`<think>`), STT multipart WAV, TTS mp3/wav, image gen (`b64_json` + auth URL) |
| `w1-net-tls-realtime` | Mistral 5 | `LANetworking/TLSPinStore.swift`, `ServerTrustDelegate.swift`, `ATSGuard.swift`, `RealtimeClient.swift`, `RealtimeMessages.swift` + tests | Exact host+port TOFU TLS pinning, private-IP HTTP guard, `/v1/realtime` GA+legacy WebSocket client |
| `w1-db-keychain` | Mistral 5 | `LAPersistence/DatabaseManager.swift`, `ChatRepository.swift`, `SyncOutbox.swift`, `AssetStore.swift`, `KeychainStore.swift` + tests | GRDB SQLite schema & migrations, transactional outbox, local image asset store, device-only Keychain wrapper |
| `w1-cloudkit-sync` | Mistral 5 | `LAPersistence/CloudKitSchema.swift`, `CloudKitSyncCoordinator.swift`, `MockCloudKitSyncEngine.swift`, `ShareManager.swift` + tests | Dual `CKSyncEngine` (`privateCloudDatabase` + `sharedCloudDatabase`), 250-record batching, terminal-write-only streaming guarantee, mock sync tests |
| `w1-audio-core` | Mistral 5 | `LAAudio/*`, `App/Services/Audio/*` + `LAAudioTests/*` | PCM16 ring buffer, metering, dictation WAV recorder, TTS player, `AVAudioEngine` `.voiceChat` AEC full-duplex realtime audio pipeline |
| `w1-state-composer` | Qwen 4 | `LAFeatureState/ComposerStateMachine.swift`, `ConnectionStateMachine.swift`, `OfflineQueueCoordinator.swift` + tests | Strict progressive-disclosure composer matrix, exponential retry backoff, partial-feature hiding, offline send queue |
| `w1-state-stores` | Qwen 4 | `LAFeatureState/AppCoordinator.swift`, `ChatSessionStore.swift`, `SidebarStore.swift`, `SetupStore.swift`, `ModelsSettingsStore.swift`, `FamilyStore.swift` + tests | `@MainActor @Observable` stores coordinating networking, persistence, streaming snapshots & scroll-pinning |
| `w1-theme-tokens` | Muse Glimmer | `App/Theme/*`, `App/Resources/Assets.xcassets/*` | `ThemeColors` (Quiet Glass dark + crisp light semantic mapping), Dynamic Type typography, `GlassTokens`, `ModelIconTile` + custom Robot vector glyph + placeholder Lantern icon |

**Wave 1 Exit Gate:** `ci.yml` green on `macos-26` with full `LocalAIChatCore` + `LocalAIChatTests` passing (including live integration tests against `tools/mock-server/`).

---

## Wave 2 — App Shell, Onboarding & Core Text/Vision Chat Experience
**Goal:** Wire up the real interactive SwiftUI app: First-Run Setup, Empty Home, Streaming Chat with `Textual` Markdown + Reasoning blocks, Adaptive Glass Composer, and Model Menu.

| Slug | Model | Owns | Deliverable |
|---|---|---|---|
| `w2-setup-flow` | Mistral 5 | `App/Features/Setup/*`, `App/Features/Settings/ServerSettingsView.swift` | Connect screen (name, URL, optional API key, custom headers, inline self-signed TLS TOFU trust) + Found screen (latency, detected features, suggested names, Start chatting) |
| `w2-chat-messages` | Mistral 5 | `App/Features/Chat/ChatView.swift`, `EmptyHomeView.swift`, `MessageRowView.swift`, `MessageBodyView.swift`, `StreamingMarkdownBuffer.swift`, `ReasoningBlockView.swift`, `CodeBlockView.swift`, `MessageContextMenu.swift` | Quiet Glass chat canvas, `Textual` streaming Markdown, collapsible `"Thought for Ns"`, code copy header, smart auto-scroll + floating Jump-to-latest glass pill, long-press context menu (Copy, Select, Read aloud, Share, Regenerate, Try another model, Branch, Delete) |
| `w2-composer-ui` | Mistral 5 | `App/Features/Composer/AdaptiveComposerView.swift`, `ModelChipView.swift`, `ModelMenuPopover.swift`, `AttachmentStripView.swift`, `ModalityModelsSheet.swift` | Single persistent `GlassEffectContainer` morphing idle pill ↔ focused card & Live Voice ↔ Send ↔ Stop, `safeAreaBar(edge: .bottom)`, custom glass model menu with colored icon tiles + mono raw IDs, `+` attachment menu (`PhotosPicker` + file importer) |
| `w2-banners-errors` | Qwen 4 | `App/Features/Chat/OfflineBannerView.swift`, `PartialFailureNoticeView.swift` | Glass offline retry banner (`Retrying in Ns` + Retry), queued message badge, dismissible partial-feature notice |
| `w2-uitests-core` | Qwen 4 | `Tests/LocalAIChatUITests/CoreFlowUITests.swift`, `ScreenshotHelper.swift` | Deterministic XCUITest suite launching against `tools/mock-server/` capturing iPhone PNGs of Setup, Found, Empty Home, Focused Composer, Model Menu, Streaming Chat, Offline Banner |

**Wave 2 Exit Gate:** Green CI + Orchestrator downloads Simulator screenshot artifacts via `gh run download`, visually inspects every screen, and fixes any visual/layout friction before Wave 3.

---

## Wave 3 — Navigation (iPhone Drawer + iPad Split View), Settings & Models Editor
**Goal:** Complete conversation navigation, search, filtering, iPad adaptive layout, Settings hub, and full Model customization.

| Slug | Model | Owns | Deliverable |
|---|---|---|---|
| `w3-sidebar-ipad` | Mistral 5 | `App/Features/Sidebar/*`, `App/RootContainerView.swift` | iPhone interactive edge-swipe slide-over drawer with dim backdrop + iPad `NavigationSplitView` (320pt sidebar, 680pt centered chat column, open composer card), `.searchable`, `Everyone / Mine / Images` filter, day grouping, starter avatars, private lock badge, homelab status footer |
| `w3-settings-models` | Mistral 5 | `App/Features/Settings/SettingsHomeView.swift`, `ModelsListView.swift`, `ModelEditorView.swift`, `AppearanceSettingsView.swift`, `PrivacySettingsView.swift` | Idiomatic `.insetGrouped` Settings, Models grouped (`Chat` / `Voice and images` / `Hidden`) + refresh, Model Editor (display name, copyable mono ID, 9 icons + `PhotosPicker` photo, 6 colors, Vision/Tools/Reasoning overrides with `"Found on homelab"`/`"Set by you"` provenance, Hide toggle), Appearance (`Match iPhone`/Dark/Light), Privacy |
| `w3-uitests-nav` | Qwen 4 | `Tests/LocalAIChatUITests/NavigationSettingsUITests.swift` | iPhone + iPad Simulator screenshot capture for Sidebar, iPad Landscape, Settings, Models List, Model Editor, Partial Failure |

**Wave 3 Exit Gate:** Green CI + visual inspection of iPhone & iPad Simulator screenshots.

---

## Wave 4 — Multimodal Features (Dictation, Read Aloud, Images, Live Voice) & iOS 26/27 Native Polish
**Goal:** Implement every optional multimodal capability with strict progressive disclosure, plus App Intents and on-device `FoundationModels` auto-titling.

| Slug | Model | Owns | Deliverable |
|---|---|---|---|
| `w4-dictation` | Mistral 5 | `App/Features/Composer/DictationBarView.swift` | Glass dictation bar (`×` cancel, live waveform, timer, `✓` insert, `↑` send now), `"Listening · <Model>"` + `"Transcribing…"` states, graceful 5xx fallback |
| `w4-read-aloud` | Mistral 5 | `App/Features/Chat/ReadAloudMiniPlayerView.swift` | Quiet Glass dark floating mini-player above composer (play/pause, progress scrubber, dismiss, interruption/route handling) |
| `w4-image-gen` | Mistral 5 | `App/Features/Chat/GeneratedImageBubbleView.swift`, `ImageLightboxView.swift`, `App/Features/Composer/ImageModeChipView.swift` | `"Create image ×"` floating glass chip above composer, model chip switch to image model, loading skeleton, inline preview, full-screen zoomable lightbox, Save to Photos & `ShareLink` |
| `w4-live-voice` | Mistral 5 | `App/Features/LiveVoice/*` | Full-screen dark (`#050506`) breathing voice orb, `Listening / Thinking / Speaking` state text (Reduce Motion safe), live captions, `"Just start talking to interrupt"` barge-in, mute/end/pause controls, return to text transcript |
| `w4-intents-ios27` | Qwen 4 | `App/Intents/*`, `App/Services/LocalTitleGenerator.swift` | `AskHomelabIntent`, `StartLiveVoiceIntent`, `StartDictationIntent`, `NewChatIntent`, `AppShortcutsProvider`, optional on-device `FoundationModels` offline chat auto-titler, `#available(iOS 27, *)` polish |
| `w4-uitests-multi` | Qwen 4 | `Tests/LocalAIChatUITests/MultimodalUITests.swift` | Simulator tests & screenshots for Dictation, Read Aloud mini-player, Image Mode + inline image, Live Voice |
| `w4-motion-a11y` | Muse Glimmer | `App/Theme/MotionTokens.swift`, `App/Services/HapticsService.swift`, accessibility audit pass | Spring choreography, `.sensoryFeedback` haptics, VoiceOver labels/rotors, Reduce Motion & Reduce Transparency fallbacks |

**Wave 4 Exit Gate:** Green CI + visual inspection of all multimodal Simulator screenshots + full E2E mock-server verification.

---

## Wave 5 — Family Library CloudKit UI, Share Lifecycle & TestFlight Readiness
**Goal:** Wire up the complete iCloud Family Library UI, cold/warm `CKShare` acceptance, compliance verification, and first TestFlight release readiness.

| Slug | Model | Owns | Deliverable |
|---|---|---|---|
| `w5-family-ui` | Mistral 5 | `App/Features/Family/*`, `App/CloudKitSceneDelegate.swift` | Family Library management (member list, reachability status + `"Fix"` sheet, Chat vs Only Read permission, Allow private chats, Stop sharing), lazy `UICloudSharingController` bridge, Invitee 3-step Join flow (`Joined on iCloud ✓`, `Reach homelab [Test]`, `Connect`), cold + warm `CKShare` acceptance wiring |
| `w5-hardening` | Qwen 4 | `Tests/LocalAIChatTests/ComplianceAndContractTests.swift`, `Tests/LocalAIChatUITests/FamilyAndAccessibilityUITests.swift` | Verify Info.plist keys, PrivacyInfo.xcprivacy codes, ATS guard rules, Keychain non-sync guarantee, Dynamic Type AX3 survival, zero `"Tailscale"` leaks in non-setup UI |
| `w5-docs-release` | Muse Glimmer | `README.md`, `docs/TESTFLIGHT_RUNBOOK.md` | Crisp open-source README, homelab setup guide (LiteLLM/Ollama/Tailscale Serve), TestFlight release runbook & reviewer notes template |

**Wave 5 Exit Gate:**
- 100% green `ci.yml` (Linux static + macOS Xcode 26.6 unit tests + snapshot tests + iPhone & iPad XCUITest screenshots visually verified).
- `testflight.yml` verified structurally (`ruby -c fastlane/Fastfile`, `xcodegen dump`, YAML lint) and ready for David to trigger TestFlight bootstrap once Issues #1–#2 are complete.

---

## Human-in-the-Loop Prerequisites (GitHub Issues Assigned to `dbirks`)
1. **Apple Developer Portal & App Store Connect Setup** (App ID, CloudKit container, ASC record, CloudKit Production schema deploy)
2. **GitHub `testflight` Environment Secrets & One-Time Match Bootstrap** (`ASC_*`, `MATCH_*`, `master` branch on `dbirks/ios-certificates`)
3. **Final App Name, App Icon & Open Product Defaults** (non-blocking — sane working defaults wired from Day 1)
4. **Real-Device Homelab, iOS 27 Glass Clarity & Two-Apple-ID CloudKit QA** (TestFlight acceptance checklist)
