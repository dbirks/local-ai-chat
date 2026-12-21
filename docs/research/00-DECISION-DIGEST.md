# 00 — Orchestrator Decision Digest

Synthesized 2026-12-21 from reports `01`–`10` (02 still appending; its Executive recommendations + §1 Liquid Glass API tables were complete and are used). Every call cites its source. Names only — no secret values.

## 1. cawcaw CI/CD & TestFlight blueprint (report 01)

Do **not** copy `cawcaw` (React/Capacitor, iOS 15, CocoaPods, `macos-15` + Xcode 16.4 — cannot compile iOS 26 SwiftUI). Build the native pipeline:

- **`ci.yml`** (PR + `main`, zero Apple secrets, never deploys): `ubuntu-24.04` static job + `macos-26`
  job, Xcode pinned to **26.6** via `maxim-lobanov/setup-xcode@v1`; `actions/checkout@v7`; XcodeGen
  **2.49.1** via `mint install yonaskolb/XcodeGen@2.49.1`; `.xcodeproj` gitignored, regenerated every
  run (format `pbxproj`, not experimental `xcode27_0`); `project.yml` is the only authoring edit point.
- **`testflight.yml`** (gated release): triggers `v*` tags, `workflow_dispatch` (inputs `version`,
  `distribute_external`, `force_match_write`), `workflow_run` after CI succeeds on `main` (check out
  `workflow_run.head_sha`). `environment: testflight`; `concurrency: testflight-${{ github.repository }}`
  with `cancel-in-progress: false` (serializes releases, prevents build-number races). Runner **`xcode-27`**
  with pinned **Xcode 27.1** (verified fallback `macos-26`/26.6); image also holds 27.3 RC — never
  `latest`. Ruby 3.4 via `ruby/setup-ruby@v1` + `bundler-cache: true`; commit `Gemfile.lock`; no
  DerivedData cache (regenerate instead).
- **Secrets** (Environment `testflight`; values never in repo or issues): `ASC_KEY_ID`, `ASC_ISSUER_ID`,
  `ASC_PRIVATE_KEY` (raw PEM, `is_key_content_base64: false` — pick one encoding convention),
  `MATCH_PASSWORD`, `MATCH_DEPLOY_KEY`. **Variables**: `MATCH_GIT_URL`, `MATCH_GIT_BRANCH=master`,
  `APPLE_TEAM_ID`, `MARKETING_VERSION`, `TESTFLIGHT_GROUP`, approved `USES_NON_EXEMPT_ENCRYPTION`.
- **Match**: repo `dbirks/ios-certificates` (private, branch **`master`** — Match's `main` default is
  wrong); `type("appstore")`, `app_identifier(["com.davidbirks.localaichat"])`; CI read-only unless
  `MATCH_FORCE_WRITE=true`; repo holds only `app.cawcaw` + a tvOS profile → the new bundle ID needs one
  deliberate write bootstrap, then read-only forever.
- **Fastlane lanes**: recommended Fastfile = private `load_asc_api_key` + one `testflight` lane:
  `increment_version_number(MARKETING_VERSION)` → `latest_testflight_build_number(initial_build_number: 0)` + 1
  (numeric, version-train scoped) → `match` → `build_app(scheme: "LocalAIChat", export_method: "app-store",
  manual signing, profile "match AppStore com.davidbirks.localaichat")` → `upload_to_testflight` with
  `skip_submission: true` for routine main/tag builds; `distribute_external: true` +
  `groups: [TESTFLIGHT_GROUP]` only when `DISTRIBUTE_EXTERNAL=true`. cawcaw lanes for reference:
  `sync_certificates`, `build_release`, `upload_testflight`, `beta`.
- **Pins**: cawcaw pinned Fastlane 2.228.0; `match_version.txt` 2.232.2; latest 2.243.0 — pin ours in `Gemfile.lock`; pin action SHAs; API token `duration: 1200` (reload before long uploads); SSH host key pinned, never bare `ssh-keyscan`.
- **Simulator test/screenshot workflow**: two serial `xcodebuild test` phases on
  `'platform=iOS Simulator,name=iPhone 17,OS=26.5'` (repeat UI phase with an iPad destination) — unit
  `-only-testing:LocalAIChatTests`, UI `-only-testing:LocalAIChatUITests -disableConcurrentTesting`;
  XCUITest writes PNGs to temp `CI-Screenshots/` + `XCTAttachment`, recovered from the simulator
  device-data dir; upload `screenshots/**/*.png` + `*.xcresult` via `actions/upload-artifact@v7`,
  `if: always()`; orchestrator pulls with `gh run download` and diffs vs `design/handoff/screens/`.

## 2. Core tech stack & architecture calls (reports 05, 06, 07, 10)

- **Deployment target iOS 26.0**; iOS 27 features gated `#available(iOS 27, *)` (`AVAudioPlayerNode.playAudio()`, `SystemLanguageModel.Variant`/`LanguageModelSession.Usage`, glass-clarity readability pass).
- **Repo**: XcodeGen `project.yml` (app + `LocalAIChatTests` + `LocalAIChatUITests`) + local SwiftPM package `Packages/LocalAIChatCore` (`swift-tools-version: 6.0`, `SWIFT_STRICT_CONCURRENCY = complete`, Linux-portable — pure-logic tests run in a `swift:6` container; no local Swift toolchain needed).
- **Five package targets**, one-directional deps `LACModels ← {LANetworking, LAPersistence, LAAudio} ← LAFeatureState`:
  - **LACModels** — pure `Sendable`+`Codable` value types; the contract layer; lands first.
  - **LANetworking** — `OpenAIClient` (actor), `SSEParser`, `ReasoningParser`, `CapabilityDetector`,
    `ModelNameTidier`, `TLSPinStore`, `EndpointHealthMonitor`, `RealtimeSocket`.
  - **LAPersistence** — `ChatStore` protocol, `CKSyncEngineAdapter` behind `#if canImport(CloudKit)`,
    `MockCloudKitSyncEngine` (deterministic, Linux-testable), `KeychainStore`.
  - **LAAudio** — ring buffer, metering, dictation/playback FSMs, VAD, realtime pipeline.
  - **LAFeatureState** — composer FSM, ConnectionFSM, OfflineQueue, Backoff, ChatListStore.
  App target holds SwiftUI + `MessageBody` + Intents + UITests; platform services injected as protocols.
- **Markdown: `gonzalezreal/textual` from 0.5.0** (Swift 6, Foundation `AttributedString` parser, no cmark;
  deps: swift-concurrency-extras, swiftui-math, bundled Prism). **Not `swift-markdown-ui`** (maintenance
  mode since Oct 2024); `swiftlang/swift-markdown` 0.9.0 is the phase-2 option. `MessageBody` wraps a
  `StreamingMarkdownBuffer`: finalized blocks with stable IDs never re-render; active tail re-parses
  throttled ~40 ms (30–60 ms); unclosed ` ``` ` fences get a synthetic close in the parse copy;
  `ReasoningParser` strips `<think>`/`<thinking>`/`<reasoning>` before Markdown ("Thought for Ns"
  disclosure). Component goldens: `pointfreeco/swift-snapshot-testing` 1.19.7.
- **CloudKit: `CKSyncEngine` + SQLite/GRDB** — rejected `NSPersistentCloudKitContainer` (no cross-share
  relationships; share moves whole object graphs; untestable on Linux) and SwiftData auto-sync (no
  multi-user sharing API). Stable `FamilyLibraryZone` in owner's private DB shared zone-wide via
  `CKShare(recordZoneID:)` + never-shared `PrivateChatsZone` per user. **Two engines** (Configuration
  takes a database, not a zone), zone-scoped fetch/send options, `RecordZoneChangeBatch` ≤ **250
  records**, two persisted `CKSyncEngine.State.Serialization` values keyed by DB scope (committed
  atomically with fetched data), transactional outbox, share record via `CKRecordNameZoneWideShare`.
  **Never persist streaming deltas — exactly one terminal write per assistant message** (`sent`/`failed`;
  cancel → `failed` + `failureReason=cancelled`). Schema: `ServerProfile` (singleton, no secrets),
  `ModelCustomization` (`model-` + SHA-256 of rawModelID), `Conversation`, `Message` (same-zone
  `CKReference`, `.none` cascade), `Member` (keyed by `CKShare.Participant.participantID`), `MemberStatus`,
  `UserPreferences` (private zone, own devices only). Production schema additive only.
- **Keychain/TLS**: `kSecClassGenericPassword`, `kSecAttrSynchronizable = false` (never `Any`),
  `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`; keys/header values/pins never leave the device, never
  in CloudKit. Dedicated `URLSession` per origin; exact host+port match (`wss`→`https`, no wildcards);
  first-encounter **TOFU** with SPKI SHA-256 fingerprint confirmation; pin `leafDER` simplest, SPKI for
  renewal-resistance (never label `SecKeyCopyExternalRepresentation` output as SPKI); pin change =
  explicit re-trust UI, never silent. **ATS**: `NSAllowsArbitraryLoads = true` + runtime guard allowing
  plain HTTP only for private/CGNAT/loopback/link-local IP literals or `.local`; HTTPS enforced for public
  hosts (see §4.1).
- **Audio**: dictation STT = multipart **WAV PCM** (`dictation.wav`/`audio/wav`; no AAC/opus assumptions —
  Speaches rejects opus/aac), temp-file body via `URLSession.upload(for:fromFile:)`; TTS =
  `/v1/audio/speech` **mp3 default, wav fallback**, no auto-retry after timeout; `AVAudioPlayer`/`AVPlayer`
  + interruption/route-change handling. Live voice = `wss://HOST/v1/realtime?model=MODEL`, **GA protocol**
  (no `OpenAI-Beta: realtime=v1`; `session.type`, nested `session.audio.output`), `AVAudioEngine`
  `.voiceChat` + voice processing, `pcm16` both ways, wait `session.updated` before streaming;
  `input_audio_buffer.commit` only for manual turns.
- **Backend contract**: `/v1/models` (or `/models`) is the **only required endpoint**; `/model/info` probe
  optional (401/403/404/405/HTML = no metadata, never connection failure); capability fallback by ID
  heuristics (`whisper*`→dictation, `kokoro*`/`tts*`/`speech*`→TTS, `flux*`/`sd*`/`dall*`→images,
  `*embed*`→hidden), user overrides win; base-URL normalization with `/v1` detect-and-suggest (Ollama
  requires `/v1`, ignores API keys); SSE off main actor into bounded snapshots, stable row IDs; accept
  `{"error":{"message":…}}`/`{"error":"…"}`/`{"detail":…}`, bound error bodies 64 KiB; reasoning priority
  list `reasoning_content` (LiteLLM ≥ 1.63.0) → `reasoning` (vLLM) → `thinking` (Ollama) → `<think>` tags.

## 3. Idiomatic SwiftUI & iOS 26/27 design approach (reports 02, 09, 10)

- Native SwiftUI idioms over HTML-canvas pixel-cloning: system Liquid Glass, `Form`/`.insetGrouped`,
  `.searchable`, `.contextMenu`, `.sheet` + `.presentationDetents`, `PHPicker` (needs no permission key),
  semantic colors. Canvas boards are token/copy/VoiceOver references, not layout mandates.
- Glass scope: floating controls/navigation only (composer, chips, banners, menus, jump-to-latest pill) —
  never message bubbles or the scrolling content layer. `.regular` for text-heavy surfaces; `.clear` only
  over media with ~35% dark dimming; tint = meaning, not decoration.
- Composer: one persistent view + one persistent action button; `GlassEffectContainer` with stable
  `glassEffectID("composer"/"composer-action")` across idle/focused and voice/send states; animate frame,
  crossfade glyphs (`waveform` ↔ `arrow.up` ↔ `stop.fill`); never swap the glass view or its ID
  (`glassEffectUnion` merges shapes at rest — not for morphs). Standard buttons: `.buttonStyle(.glass)` /
  `.glassProminent` (no `.glassProminent(_:)` method exists). iOS 26 `safeAreaBar(edge: .bottom, …)` hosts
  the floating composer (extends scroll edge effects).
- iOS 27 clarity slider (Settings › Appearance, ultra clear ↔ fully tinted): adopted glass adapts
  automatically — no public API to read it; QA both extremes on device; app shows it read-only.
  `accessibilityReduceTransparency`/`accessibilityReduceMotion` verified; system glass adapts, but gate
  custom caret pulses/orb breathing and show Listening/Thinking/Speaking as text.
- State: `@Observable` for UI-facing state only — observation, not thread safety; networking/audio/
  persistence/CloudKit behind isolation boundaries. Streaming = coalesced-UI problem (bounded snapshots,
  stable row IDs, pause auto-follow only after a user-initiated scroll away).
- Theming (report 09): one `ThemeColors` token layer from `colorScheme`; `preferredColorScheme` only at
  app root (`Match iPhone` passes `nil`); light mode is a hex mapping, never a redesign; no raw hex in
  views; tertiary text fails 4.5:1 on cards → secondary on cards; glass labels `textPrimary`, glass glyphs
  `#C7C8CD`/`#3A3C42`; live voice stays dark `#050506` in both modes.
- Phasing: **Core v1 = single app target, zero extra provisioning** — App Intents (iOS 16+):
  `StartLiveVoiceIntent`, `AskHomelabIntent` (+ `HomelabQuery` facade), `NewChatIntent`,
  `StartDictationIntent` via `AppShortcutsProvider`; on-device `FoundationModels` title generator
  (iOS 26+, `Generable`/guided generation, offline) with homelab → truncation fallback;
  `PrivateCloudComputeLanguageModel` excluded (needs `com.apple.developer.private-cloud-compute`, sends
  prompts to Apple). **v1.1 Extension Pack**: one Widget extension (`com.davidbirks.localaichat.Widget`,
  App Group `group.com.davidbirks.localaichat`, second Match profile) for `ControlWidgetButton`/
  `ControlWidgetToggle` (legacy `ControlWidget` name 404s — naming trap) + optional Live Activities
  (image-gen progress). Post-v1: iOS 27 SDK symbol audit on the CI runner.

## 4. Gotchas & compliance traps — top 8 (reports 08, 01, 06, 05)

1. **ATS vs Tailscale**: `NSAllowsLocalNetworking` does **not** cover `100.64.0.0/10` (confirmed by omi,
   liketrek/TREK review notes, romm-ios-app); iOS 17+ ATS also blocks all raw IPs. Blocked calls surface
   as CFNetwork `-1022`/timeouts users read as "server down". Ship `NSAllowsArbitraryLoads=true` + runtime
   private-range guard (TREK-style review notes); CIDR `NSExceptionDomains` is the cleaner alternative — field-test on iOS 26/27. Ship `NSLocalNetworkUsageDescription`; denial hangs until timeout, no second prompt (recovery via Settings › Privacy).
2. **Reasoning field chaos**: vLLM **renamed** `reasoning_content` → `reasoning` (silently empties old
   clients); Ollama uses `thinking` + `think`/`reasoning_effort` (per-model aliases); LiteLLM standardized
   `reasoning_content` since v1.63.0 (+ Anthropic `thinking_blocks[]`, non-OpenAI-compat); OpenAI returns
   only `reasoning_tokens`. Parse the priority list, never one field.
3. **`/model/info` is optional and hostile**: LiteLLM 200/401/403 by key type and `allowed_routes`
   (`llm_api_routes` keys get 403); Ollama/LocalAI/vLLM/Speaches 404. Never block "Connected" on it;
   `/v1/models` decides connection.
4. **TestFlight review mechanics**: internal (≤100 ASC users) skips Beta App Review; external (≤10,000)
   needs it — first build of each group goes to review (1–3 days) + required Beta App Description and
   Feedback Email; builds expire after **90 days**. Guideline 2.1(a) demands a live backend: throwaway
   LiteLLM behind **Tailscale Funnel** + disposable virtual key, live during review, rotate after. Uploads
   need Xcode 26+/iOS 26 SDK since Apr 28 2026; new age-rating questionnaire (Jan 31 2026); EU DSA trader
   status or restrict EU storefronts.
5. **CloudKit production traps**: deploy dev schema to **Production** in CloudKit Console before TestFlight
   (additive-only); `CKSharingSupported = YES` required for invite links to launch the app; cold-launch
   acceptance arrives via `UIScene.ConnectionOptions.cloudKitShareMetadata`, warm via
   `windowScene(_:userDidAcceptCloudKitShareWith:)` — implement and test both;
   `UICloudSharingController.init(preparationHandler:)` deprecated (iOS 17) → lazy `NSItemProvider.registerCKShare`/`prepareShare`; `UIBackgroundModes: remote-notification` required; owner `nameComponents` can be empty on iOS 26 → app-owned names + initials/color fallbacks; do **not** request `com.apple.developer.icloud-extended-share-access` by default.
6. **Zone-wide share permissions are all-or-nothing**: `.readWrite` participants can write **every record**
   in `FamilyLibraryZone` (owner-only model editing is app policy, not a security boundary); `.readOnly`
   participants cannot write `MemberStatus` (owner-visible reachability needs a separate status channel,
   else show "Not reported"); CloudKit is not real-time (notifications are hints).
7. **Upload gates**: privacy manifest `PrivacyInfo.xcprivacy` required-reason codes (`CA92.1` UserDefaults,
   `C617.1` FileTimestamp, `E174.1` DiskSpace) block uploads since May 1 2024; ship
   `ITSAppUsesNonExemptEncryption = NO` (system TLS only — user-trusted self-signed still exempt);
   "Data Not Collected" privacy story + policy URL; PHPicker avoids photo-library keys; omit
   `NSSpeechRecognitionUsageDescription` (server Whisper).
8. **Device/runtime gremlins**: backgrounding kills SSE within seconds — `beginBackgroundTask` is finite
   (drain/persist partial text, always end the task); mic flips Bluetooth to HFP (iOS 26
   `.bluetoothHighQualityRecording` for supported AirPods; observe route changes); one packet-tunnel VPN
   at a time (Tailscale exclusivity → offline banner + queued send); proxies buffer SSE unless
   `proxy_buffering off` / `X-Accel-Buffering: no`; Match branch `master` not `main`; Xcode 16.4 cannot
   compile iOS 26 APIs; pin `xcode-27` to 27.1, never the 27.3 RC.

## 5. Action items requiring David (`dbirks`) → GitHub issues

File one issue per item; no secret values in any issue:

1. **Confirm app identity** — final bundle ID (working assumption `com.davidbirks.localaichat`) + display name (research default **"Homestead"** / subtitle "Private AI from your homelab"; "Local AI Chat" = repo working name only; "Hearth" taken). A bundle-ID change ripples through `project.yml`, `Appfile`, `Matchfile`, Fastfile mapping, and the CloudKit container — decide before Match bootstrap.
2. **Apple Developer Program** — confirm membership/2FA/team; App Store Connect role **App Manager** (least privilege); create explicit App ID with **iCloud/CloudKit** enabled; associate container `iCloud.com.davidbirks.localaichat` (Push is added automatically with CloudKit); no App Groups/Keychain Sharing unless actually required.
3. **App Store Connect app record** — bundle ID, unique SKU, primary language; privacy questionnaire ("Data Not Collected" — verify wording for user-to-user iCloud sharing), export compliance (`NO`), new age-rating questionnaire (Jan 31 2026), EU DSA trader-status decision.
4. **App Store Connect API key** — App Manager access; store `.p8` content as secrets `ASC_KEY_ID`/`ASC_ISSUER_ID`/`ASC_PRIVATE_KEY`; choose raw PEM vs base64 once and set `is_key_content_base64` to match.
5. **`dbirks/ios-certificates`** — keep private; confirm `master` branch; add deploy key (read for CI, write for bootstrap only); set `MATCH_PASSWORD` secret; **bootstrap Match once** for the new App Store bundle ID and verify the profile contains the CloudKit entitlement; CI stays read-only after. Do not reuse `app.cawcaw`/tvOS profiles.
6. **GitHub repo configuration** — Environment `testflight` (+ approver, or separate approval env for manual/external releases); variables `MATCH_GIT_URL`, `MATCH_GIT_BRANCH=master`, `APPLE_TEAM_ID`, `MARKETING_VERSION`, `TESTFLIGHT_GROUP`, approved `USES_NON_EXEMPT_ENCRYPTION`; branch protection requiring `ci.yml`; pin action SHAs.
7. **CloudKit Console** (`icloud.developer.apple.com`) — create/verify all 7 record types + fields in the development schema (deterministic IDs, avoid unique constraints); **Deploy Schema Changes to Production** before the first TestFlight build; container identifier immutable once production data exists.
8. **App icon** — pick direction (default: **Lantern** dithered light/dark + **One-bit** tinted, Glass as dark variant; `icons/dither/make.py` regenerates candidates); one icon source only — Icon Composer `.icon` bundle or 1024 px assets, never a competing `AppIcon.appiconset`.
9. **Confirm product defaults (09 §5.6)** — private chats default **ON**; model name/icon editing **owner-only**; voice preference **per-person (per-device)**; appearance **Match iPhone**; live voice always dark. Each has a one-line flip point; build with defaults unless David says otherwise.
10. **Open CloudKit product questions (06 §11.1)** — is owner-visible reachability for read-only participants mandatory (separate status zone vs honest "Not reported")? Reconcile canvas footer "server settings never leave your devices" with the shared server name/address copy (design-owner sign-off).
11. **External TestFlight when beta is stable** — create external group + testers; Beta App Description + feedback email; first build needs Apple review (1–3 days); keep routine main/tag builds upload-only (`skip_submission: true`).
12. **App Review readiness** — stand up throwaway LiteLLM behind **Tailscale Funnel** with a disposable virtual key (one chat + whisper + tts + image model); live during the review window, rotate key after; TREK-style review notes drafted in report 08 §5.5.
13. **Real-device validation pass** — two physical devices (iOS 26 + 27), two Apple IDs: invite cold/warm launch, permission changes, stop/leave sharing, Keychain behavior, remote notifications, Tailscale/LAN/self-signed trust paths. Simulators cannot prove these.
14. **v1.1 go/no-go (10 §8)** — Widget extension App ID `com.davidbirks.localaichat.Widget` (+ Match bootstrap, App Group) for Control Center/Action Button controls; whether Live Activities (image-gen progress) earn the slot; `AskHomelabIntent` result UX (suggested: full text as `.value`, first ~200 chars spoken); screen 18 `.contextMenu` vs custom popover after a device prototype.

## 6. Parallel build wave map — 9-worker `pi-orch` fleet (6× Mistral 5, 2× Qwen 4, 1× Muse Glimmer)

Contract-first rule (report 07 §1.6): **LACModels lands in Wave 1 before dependent work**; each worker owns exactly one folder; orchestrator stages per folder; new shared types go through an orchestrator-mediated contract request, never opportunistic edits.

**Wave 1 — contracts & scaffolding (5 workers, fully parallel):**

- Qwen 4 → `Packages/LocalAIChatCore/Sources/LACModels/` + `Tests/LACModelsTests/` — value types + LAFeatureState protocol signatures (the contract layer).
- Mistral 5 → `project.yml`, `App/Sources/LocalAIChatApp.swift`, `RootView.swift`, `Theme/` — app shell, DI wiring, token layer from report 09 §2.
- Mistral 5 → `tools/mock-server/` — Python OpenAI mock: SSE streaming, `/v1/models`, audio/image routes, fault-injection flags + pytest (report 05 §8).
- Mistral 5 → `tools/checks/`, `.github/workflows/ci.yml`, `Makefile` — Linux static checks + fast CI (report 07 §3.1).
- Mistral 5 → `fastlane/`, `.github/workflows/testflight.yml`, `Gemfile` — Fastfile/Matchfile/Appfile + gated release workflow (report 01 §5.2/§9).

**Wave 2 — core targets (4 workers, after LACModels lands; Wave-1 slots free up):**

- Qwen 4 → `Sources/LAPersistence/` + tests — `CKSyncEngineAdapter`, GRDB store + outbox, `MockCloudKitSyncEngine`, `KeychainStore` (heaviest reasoning → second Qwen; report 06 §1.4/§4).
- Mistral 5 → `Sources/LANetworking/` + tests — `OpenAIClient`, `SSEParser`, `ReasoningParser`, `CapabilityDetector`, `TLSPinStore` (report 05 §1–2/§7).
- Mistral 5 → `Sources/LAAudio/` + tests — ring buffer, metering, dictation/playback FSMs, VAD, realtime pipeline (report 05 §3/§5).
- Mistral 5 → `Sources/LAFeatureState/` + tests — composer/connection FSMs, OfflineQueue, Backoff, ChatListStore (suites in report 07 §3.2).

**Wave 3 — UI fan-out (reuse freed slots as Wave 2 finishes; one folder per worker; packages read-only):**

- `App/Sources/Markdown/` (MessageBody + StreamingMarkdownBuffer on Textual 0.5.0) and `App/Sources/Intents/` (4 intents + `AppShortcutsProvider` + `LocalTitleGenerator`).
- `App/Sources/Screens/{Home,Chat,Sidebar,Settings,Family,Setup,Voice,ModelMenu,ImageMode,MessageMenu}/` — one worker per folder; briefs = reports 03/04 screen specs + 09 motion/haptics/a11y tables.
- Muse Glimmer → `App/UITests/` + `App/Tests/` — screenshot suite against the mock server with deterministic fixtures (capture pattern: report 01 §11.2; pyramid: 07 §3.4).
- Guardrails: no two workers in one folder; `project.yml`/workflows/`Makefile` single-owner; cross-cutting changes proposed in finish reports; never `git add -A`. Model assignment is swappable only if wave order and disjoint ownership hold.
