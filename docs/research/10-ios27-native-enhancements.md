# 10 — iOS 26/27 System Integrations & Idiomatic SwiftUI Enhancements

Research date: 2026-12-21. Owner: worker `research-ios27-native-enhancements`.
Inputs: `design/handoff/README.md` (design of record), `docs/research/07-swift-architecture-testing.md`
(module boundaries), `docs/research/01-cawcaw-fastlane-ci.md` (bundle ID / Match assumptions).

Goal: pick the **high-leverage native platform features** that make this self-hosted chat app feel
first-class on iOS 26/27 — without compromising the two hard product rules from the handoff:
**zero telemetry, ever** and **data goes only to the user's server and their iCloud**.

Deployment target stays **iOS 26.0**. Anything that needs iOS 27 is gated with
`#available(iOS 27, *)` (or `@available`) and listed separately. Everything that needs an *extra
target* (WidgetKit extension for Control Center controls / Live Activities) is split into a v1.1
"Extension Pack" so the Phase-1 TestFlight pipeline (single app target, Match-managed profiles)
stays as simple as possible.

---

## 0. TL;DR — the decisions

| # | Feature | Target | Needs extra provisioning? | Phase |
|---|---|---|---|---|
| 1 | `StartLiveVoiceIntent` — Action Button / Shortcuts / Spotlight straight into Live Voice | App target (App Intents) | **No** | Core v1 |
| 2 | `AskHomelabIntent` — prompt in, text answer out, inside Siri/Shortcuts without opening the app | App target (App Intents) | **No** | Core v1 |
| 3 | `NewChatIntent` / `StartDictationIntent` — deep-link into app states | App target (App Intents) | **No** | Core v1 |
| 4 | `AppShortcutsProvider` so the intents appear in the Shortcuts app with suggested phrases | App target | **No** | Core v1 |
| 5 | On-device `FoundationModels` title generator (3–5 word chat titles, works offline, never leaves device) with homelab → truncation fallback | App target | **No** | Core v1 |
| 6 | Idiomatic SwiftUI over HTML-canvas replication: native `Form`/`.insetGrouped`, `.searchable`, `.contextMenu`, `.sheet` + `.presentationDetents`, semantic Liquid Glass | App target | **No** | Core v1 |
| 7 | `ControlWidgetButton` / `ControlWidgetToggle` in Control Center / Lock Screen / Action Button ("Ask homelab…", "Dictation", "Live voice") | **Widget extension target** | **Yes** — 2nd App ID + Match profile + App Group | v1.1 |
| 8 | Live Activities (FLUX image-gen progress 20–40 s; optional Live Voice background status) | **Widget extension target** (ActivityKit) | **Yes** — same extension target as #7 | v1.1 (evaluate) |
| 9 | iOS 27-only touches (glass clarity-slider readability pass, `SystemLanguageModel.Variant`/`Usage` display, any new SDK idioms) | App target, `#available(iOS 27, *)` | No | Polish, post-v1 |

Key verified facts (all pulled live from Apple's docs JSON API on 2026-12-21, §1):

- App Intents (`AppIntent`, `AppShortcut`, `AppShortcutsProvider`, `OpenIntent`) are **iOS 16+** —
  they work on the whole iOS 26 deployment target with **no new target, no new provisioning profile**.
- Control Center / Lock Screen / Action Button *controls* (`ControlWidgetButton`, `ControlWidgetToggle`,
  `AppIntentControlConfiguration`, `AppIntentControlValueProvider`, `ControlCenter`) are
  **iOS 18.0+** but live in a **WidgetKit extension** → second bundle ID → second Match profile.
  Note: the legacy `ControlWidget` type no longer resolves in the current docs (404); the current
  templates are `ControlWidgetButton` / `ControlWidgetToggle`.
- `FoundationModels` (`SystemLanguageModel`, `LanguageModelSession`, guided generation via
  `respond(generating:)`, `Generable`) is **iOS 26.0+** — in-target, zero-network, zero-entitlement.
  `SystemLanguageModel.Variant` and `LanguageModelSession.Usage` are **iOS 27.0+** (verified platform
  metadata) — gate them.
- `PrivateCloudComputeLanguageModel` exists but requires the
  `com.apple.developer.private-cloud-compute` entitlement and sends prompts to Apple's servers —
  **excluded by design** (violates "data goes only to the user's server and their iCloud").
- SwiftUI `Glass` (with `.tint(_:)`, `.interactive(_:)`, `clear`/`regular`) is **iOS 26.0+**;
  `glassEffect(_:in:)`, `GlassEffectContainer`, `glassEffectUnion(id:namespace:)`, `GlassButtonStyle`,
  `GlassProminentButtonStyle`, `glassEffectTransition(_:)` all confirmed present in the SDK docs.
- ActivityKit (`Activity.request(attributes:content:pushType:style:alertConfiguration:start:)`,
  `ActivityContent(state:staleDate:relevanceScore:)`) is **iOS 16.2+**, but a Live Activity is
  rendered by a Widget extension → same v1.1 provisioning cost as controls.

---

## 1. Method & verified sources

Web search providers were rate-limited/unavailable during this task, so every API claim below was
verified by fetching Apple's documentation JSON API directly
(`https://developer.apple.com/tutorials/data/documentation/<path>.json`) and reading symbol
abstracts, member lists, and platform metadata. Pages confirmed to exist and inspected:

| Topic | URL (docs site) | Verified |
|---|---|---|
| `AppIntent` protocol | developer.apple.com/documentation/appintents/appintent | members: `title`, `description`, `isDiscoverable`, `perform()`, `requestConfirmation(…)`, `continueInForeground(_:alwaysConfirm:)`, `supportedModes`, `donate()`, `IntentExecutionTargets` |
| `OpenIntent` | developer.apple.com/documentation/appintents/openintent | iOS 16.0+; "opens and displays a specific item in your app's interface"; has `target` |
| `AppShortcut` / `AppShortcutsProvider` | developer.apple.com/documentation/appintents/appshortcut | iOS 16.0+; `init(intent:phrases:shortTitle:systemImageName:)` |
| Controls collection | developer.apple.com/documentation/widgetkit/controls-collection | "Offer controls that people place in Control Center, on the Lock Screen, and on the Action button…" |
| `ControlWidgetButton` / `ControlWidgetToggle` | developer.apple.com/documentation/widgetkit/controlwidgetbutton | iOS 18.0+ |
| `AppIntentControlConfiguration` | developer.apple.com/documentation/widgetkit/appintentcontrolconfiguration | iOS 18.0+; `init(kind:intent:content:)`, `init(kind:provider:content:)` |
| `AppIntentControlValueProvider` | developer.apple.com/documentation/widgetkit/appintentcontrolvalueprovider | iOS 18.0+; `currentValue(configuration:)`, `previewValue(configuration:)` |
| `ControlCenter` | developer.apple.com/documentation/widgetkit/controlcenter | iOS 18.0+; reload controls from the app |
| `SystemLanguageModel` | developer.apple.com/documentation/foundationmodels/systemlanguagemodel | iOS 26.0+; `default`, `isAvailable`, `availability`, `contextSize`, `supportedLanguages`, `tokenCount(for:)` |
| AFM availability article | developer.apple.com/documentation/foundationmodels/detecting-available-apple-foundation-models | `Availability.available` / `.unavailable(UnavailableReason)`; reasons `appleIntelligenceNotEnabled`, `deviceNotEligible`, `modelNotReady`; PCC entitlement name |
| `LanguageModelSession` | developer.apple.com/documentation/foundationmodels/languagemodelsession | iOS 26.0+; `respond(to:)`, `respond(generating:…)`, `streamResponse(to:)`, `prewarm(promptPrefix:)`, `isResponding` |
| `LanguageModelSession.Usage` | (same tree) | **iOS 27.0+**; `input`/`output`/`totalTokenCount` |
| `SystemLanguageModel.Variant` | (same tree) | **iOS 27.0+**; cases `core3`, `coreAdvanced3`, `displayName` |
| `Generable` | developer.apple.com/documentation/foundationmodels/generable | iOS 26.0+; guided generation |
| `Glass` | developer.apple.com/documentation/swiftui/glass | iOS 26.0+; `tint(_:)`, `interactive(_:)`, `clear`, `regular`, `identity` |
| Liquid Glass adoption | developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views + TechnologyOverviews/adopting-liquid-glass | `glassEffect(_:in:)`, `GlassEffectContainer`, `glassEffectID`, `glassEffectUnion`, `GlassButtonStyle`, `GlassProminentButtonStyle`, `PrimitiveButtonStyle.glass` |
| `Activity` / `ActivityContent` | developer.apple.com/documentation/activitykit/activity | `request(attributes:content:pushType:style:alertConfiguration:start:)`, `update`, `end`, `pushToken`, `contentUpdates` |

Caveat: `web_search` was unavailable (Exa 429, no Brave key, DuckDuckGo parse failure), so
"what's new in iOS 27" narrative pages could not be read. The iOS 27 items in §5 are therefore
stated conservatively: only the two APIs whose platform metadata literally says `iOS 27.0`
(`Variant`, `Usage`) are asserted as fact; everything else is marked *verify against the iOS 27 SDK
at build time* and must be gated with `#available(iOS 27, *)` regardless.

---

## 2. App Intents, Shortcuts, Action Button & Control Center

### 2.1 Why this is the single highest-leverage integration

The handoff's composer is built around one gesture: tap the solid button and talk. The system
offers three places to shortcut straight into that:

1. **Siri / Shortcuts / Spotlight** — "Hey Siri, ask my homelab …" answered *without opening the
   app* (App Intents returning text).
2. **The Action Button** (iPhone 15 Pro and later) — one press → Live Voice or Dictation. The
   Action Button runs a Shortcut; any App Shortcut is automatically a Shortcut action, so binding
   it is a user-side 10-second job once our intents are registered.
3. **Control Center / Lock Screen controls gallery** (iOS 18+, and the Controls collection page
   explicitly covers "Control Center, on the Lock Screen, and … the Action button") — requires the
   Widget extension (§2.6, v1.1).

All of §2.1–2.5 live **in the single app target**. App Intents are iOS 16+ APIs; the deployment
target is iOS 26.0, so no `#available` gating and **no new provisioning profiles** are needed.

### 2.2 The intents to build

All live in a new folder `App/Sources/Intents/` (app target). Each intent is a plain `struct`
conforming to `AppIntent` (verified: protocol provides `title`, `description`, `perform()`,
`isDiscoverable`, `requestConfirmation(…)`, `continueInForeground(_:alwaysConfirm:)`,
`supportedModes`, `donate()`).

**a) `StartLiveVoiceIntent`** — open the app straight into the Live Voice screen (handoff screen
17, `R4-voice`).

```swift
import AppIntents

struct StartLiveVoiceIntent: AppIntent {
    static var title: LocalizedStringResource = "Start live voice"
    static var description = IntentDescription("Open a live voice conversation with your homelab.")

    // Only offer this when the server actually has a realtime model
    // (handoff rule: "never show disabled or dead buttons").
    static var isDiscoverable: Bool { false }   // deep-link intent; surfaced via
                                                // Action Button/Shortcut binding, not search

    @MainActor
    func perform() async throws -> some IntentResult {
        guard RealtimeCapability.isConfigured else {   // LAFeatureState check, injected
            throw IntentError.featureUnavailable("No voice model on your homelab.")
        }
        DeepLinkRouter.shared.route(.liveVoice)        // opens the voice screen, starts session
        return .result()
    }
}
```

Notes:
- `perform()` runs even when the app is not running (system launches it); the route call must go
  through the app's existing deep-link/notification plumbing so a cold launch still lands on the
  voice screen. Keep a `DeepLinkRouter` in `LAFeatureState` so the intent target and the UI share
  one source of truth (doc 07 ownership rules: intents code lives in the app target, logic stays
  in the package).
- If Live Voice needs the app foregrounded while the intent runs, the protocol offers
  `continueInForeground(_:alwaysConfirm:)` — but for *opening a screen* the simple launch-and-route
  pattern above is what Apple's own `OpenIntent` ("opens and displays a specific item in your
  app's interface", iOS 16+) does. Consider subclassing/composing `OpenIntent` if we later add
  `AppEntity` targets per chat.

**b) `AskHomelabIntent`** — the showstopper: prompt in, answer out, **inside Siri/Shortcuts,
without opening the app**. This is the feature that most distinguishes the app from a web-wrapper
clone, and it is fully compatible with the zero-telemetry rule: the request goes only to the
user's own server.

```swift
struct AskHomelabIntent: AppIntent {
    static var title: LocalizedStringResource = "Ask homelab"
    static var description = IntentDescription(
        "Send a prompt to your self-hosted AI and get the answer spoken or shown in Siri.")

    @Parameter(title: "Prompt", requestValueDialog: IntentDialog("What should I ask your homelab?"))
    var prompt: String

    @Parameter(title: "Model", options: [ModelOption.self], optionsProvider: ModelOptionsProvider.self,
               default: \.preferredChat)
    var model: ModelOption?          // nil = server default

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let answer = try await HomelabQuery.run(          // actor in LANetworking
            prompt: prompt,
            modelID: model?.rawID,
            stream: false)                                // non-streaming completion
        // .result(dialog:) is spoken by Siri; .value() is what Shortcuts shows/returns.
        return .result(value: answer, dialog: IntentDialog(stringLiteral: answer))
    }
}
```

Design details that matter:

- **API key & Keychain:** the intent process runs in the app's container, so the existing
  `KeychainStore` (doc 07, `LAPersistence`) works unchanged — the key never leaves the device and
  never touches any file we own. No new entitlements. If the key is missing, throw a typed error
  whose dialog says "Set up your homelab in Local AI Chat first" (don't silently fail).
- **Result type:** `some IntentResult & ReturnsValue<String> & ProvidesDialog` — verified protocol
  surface (`perform()` + `IntentDialog` are iOS 16+). Siri speaks the dialog; the Shortcuts app
  exposes the returned string as the action's output, so users can chain it ("Ask homelab …" →
  "Show result", "Speak text", write to Notes…).
- **Non-streaming:** use `stream: false` on `/v1/chat/completions` and a hard client timeout
  (~30 s) — Siri has its own patience budget. Reuse `OpenAIClient` from `LANetworking`; add a
  `complete(prompt:modelID:)` convenience next to the streaming `ChatCompletionsStream`.
- **Confirmation policy:** for a read-only Q&A, no confirmation needed. Leave
  `requestConfirmation()` unused here; use it (verified API) on any *mutating* intent later
  (e.g. "Delete chat").
- **`isDiscoverable`:** keep `true` for this one so "Ask homelab" appears in Spotlight/Siri search
  and the Shortcuts gallery.

**c) `NewChatIntent`** — optional parameter `prompt`; creates a chat (via `ChatStore`), optionally
prefills and sends the first message, opens the app on it. Same deep-link pattern as (a).

**d) `StartDictationIntent`** — like (a) but routes to the Dictation screen (handoff screen 16,
`R4-dictation`). Gate on `EndpointHealthMonitor` reporting a dictation model (whisper-class), per
the "never show dead buttons" rule.

### 2.3 Registering them: `AppShortcutsProvider` (iOS 16+, verified)

```swift
struct HomelabShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskHomelabIntent(),
            phrases: [
                "Ask \(.applicationName) about \(@HKToken PersonName)",
                "Ask my homelab \(@HKToken PersonName)",
                "\(.applicationName) \(@HKToken PersonName)"
            ],
            shortTitle: "Ask homelab",
            systemImageName: "house.fill")
        AppShortcut(
            intent: StartLiveVoiceIntent(),
            phrases: ["Start live voice with \(.applicationName)"],
            shortTitle: "Live voice",
            systemImageName: "waveform")
        AppShortcut(
            intent: StartDictationIntent(),
            phrases: ["Dictate to \(.applicationName)"],
            shortTitle: "Dictation",
            systemImageName: "mic.fill")
        // NewChatIntent …
    }
}
```

(`AppShortcut.init(intent:phrases:shortTitle:systemImageName:)` verified; phrase tokens use
`AppEntityQuery`/`ParameterAttributeName` — the exact token syntax for `@HKToken PersonName`
should be checked against the iOS 26 SDK headers at build time; `AppShortcutsProvider` also
exposes `updateAppShortcutParameters()` and `negativePhrases` if we need them.)

Once registered, the intents automatically appear in:
- **Shortcuts app** (user can build automations, e.g. NFC tag → dictation),
- **Siri** (voice + text),
- **Action Button** assignment list (Settings → Action Button → Shortcut → "Local AI Chat"),
- **Spotlight** suggestions for discoverable intents.

**Zero extra provisioning.** This is all app-target code.

### 2.4 Control Center / Lock Screen / Action Button *controls* (v1.1 — Widget extension)

The Controls collection (verified abstract): *"Offer controls that people place in Control Center,
on the Lock Screen, and on the Action button to quickly perform an action from your app."*
Controls are provided from a **WidgetKit extension** using the current templates (verified,
iOS 18.0+):

- `ControlWidgetButton(action:label:)` — e.g. "Ask homelab" button that runs `AskHomelabIntent`
  or deep-links into voice;
- `ControlWidgetToggle(isOn:action:label:)` — e.g. a "Family library sharing" or "Read aloud"
  toggle;
- `AppIntentControlConfiguration(kind:intent:content:)` — user-configurable controls (choose
  *which* model/chat a control targets), with `AppIntentControlValueProvider`
  (`currentValue(configuration:)` / `previewValue(configuration:)`) for live values;
- `ControlCenter` (iOS 18+) — reload control state from the main app after a change.

⚠️ Naming trap found during verification: the older `ControlWidget` type **no longer resolves** in
the current Apple docs (HTTP 404 on `widgetkit/controlwidget`); the current API surface is
`ControlWidgetButton` / `ControlWidgetToggle` + `AppIntentControlConfiguration`. Any tutorial or
AI-generated snippet using bare `ControlWidget` is stale — code against the templates above and
re-verify in the iOS 26/27 SDK.

Controls also get **privacy refinements for free** (verified article "Creating controls to perform
actions across the system"): require device authentication before a control acts, redact control
text when the device is locked, and the system loads control bodies from *our widget extension* —
so the intent code must be shared between app and extension (put intent structs + a thin
`HomelabQuery` facade in a small `LAIntents` framework or duplicate-minimize via the existing
SwiftPM package; per doc 07, `LANetworking` is pure Swift and extension-safe).

### 2.5 Provisioning cost of the extension (why it's v1.1)

A Widget extension target needs:
1. **Its own App ID / bundle ID** — e.g. `com.davidbirks.localaichat.Widget` (working bundle-ID
   family from doc 01: `com.davidbirks.localaichat`).
2. **A Match profile for it** — `match AppStore com.davidbirks.localaichat.Widget` +
   `match Development …`; the private `ios-certificates` repo must hold it. This is a portal +
   Match bootstrap step, exactly the kind of thing that makes "Phase 1 TestFlight ultra-clean"
   risky mid-sprint.
3. **An App Group** (e.g. `group.com.davidbirks.localaichat`) shared with the main app for
   control state + capability cache, and **Keychain sharing** if the extension reads the API key
   directly (Keychain access group must be added to both targets' entitlements; Match handles it
   once the App ID exists).
4. A second target in `project.yml` (XcodeGen `type: application`→ actually `app-extension` /
   `widget` target type) and a second `xcodebuild` destination in Fastlane — doc 01's pipeline is
   written for one app identifier today.

**Recommendation:** ship Core v1 with §2.1–2.3 only (intents + Shortcuts + Action Button via user
binding). Add the extension target in v1.1 as a single "Extension Pack" (controls + any Live
Activities, §6) so we pay the portal/Match/App-Group cost **once**.

---

## 3. On-device `FoundationModels` — the zero-network title helper (iOS 26+, app target)

### 3.1 The idea

Every chat needs a title. Today's plan (doc 03/04) is "ask the homelab for a 3–5 word title,
fallback to first-message truncation". `FoundationModels` adds a **third source that is strictly
better for the common case**: the on-device Apple Foundation Model (AFM). It is:

- **100% private** — the prompt never leaves the device (no network call at all, unlike the
  homelab fallback which at least stays on the user's LAN);
- **offline-capable** — titles generate even while the homelab is unreachable (handoff screen 19
  "Server not answering" — queued messages still get titles);
- **instant** — no round trip, so the sidebar row can rename itself the moment the first message
  streams in;
- **free** — no tokens billed to the user's GPU budget.

Verified surface (iOS 26.0+ unless noted):

```swift
import FoundationModels

// Model + availability (verified members: default, isAvailable, availability,
// contextSize, supportedLanguages, supportsLocale(_:), tokenCount(for:))
let model = SystemLanguageModel.default
await model.isAvailable                       // Bool quick check
// or, to explain *why* (verified enum):
switch model.availability {
case .available:                    break
case .unavailable(let reason):      // UnavailableReason:
                                    //   .appleIntelligenceNotEnabled
                                    //   .deviceNotEligible
                                    //   .modelNotReady
}

// Session (verified: init(model:tools:instructions:), respond(to:),
// respond(generating:…), streamResponse(to:), prewarm(promptPrefix:), isResponding)
let session = LanguageModelSession(model: model,
    instructions: "You generate chat titles. Reply with 3 to 5 words only, no quotes, no punctuation.")
```

### 3.2 Guided generation for a clean title

Verified: `LanguageModelSession.respond(generating:includeSchemaInPrompt:options:prompt:)` is
iOS 26.0+ and the `Generable` protocol (iOS 26.0+) drives structured output. This guarantees a
parseable title instead of regex-hoping:

```swift
struct ChatTitle: Generable {
    var title: String      // model fills this; schema is injected into the prompt
}

func localTitle(for firstMessage: String) async -> String? {
    let model = SystemLanguageModel.default
    guard await model.isAvailable else { return nil }        // caller falls back
    do {
        let session = LanguageModelSession(model: model)
        let response = try await session.respond(
            generating: ChatTitle.self,
            options: GenerationOptions(temperature: 0.3),
            prompt: "Title this chat from its first message:\n\(firstMessage.prefix(600))")
        let trimmed = response.content.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    } catch {
        return nil    // guardrails / context errors → fall back, never surface to the user
    }
}
```

### 3.3 The fallback chain (product rule: never show a broken state)

```
first message sent
   └─► LocalTitleGenerator (FoundationModels, on-device)     ← iOS 26+, free, offline
         └─ unavailable / error / empty ─► HomelabTitleGenerator (chat-completions,
         │                                 stream:false, 1-shot "title this: …")
         │        └─ homelab down / no model ─► FirstMessageTidier
         │                                     (ModelNameTidier-style truncation,
         │                                      already specified in doc 07 LANetworking)
         └─ when the real title later arrives (homelab or user edit) it wins;
            local titles are provisional and stored with a `titleSource` flag
            (`.onDevice | .homelab | .truncated | .user`) in LACModels.
```

Where this lives (doc 07 boundaries): the *policy* (which source, when to re-title, provisional
flag) is `LAFeatureState`; the *FoundationModels call* is a tiny adapter in the app target or in
`LANetworking` behind `#if canImport(FoundationModels)` — keep the protocol
(`TitleGenerating { func title(for:) async -> String? }`) in `LACModels` so tests use a mock and
the Linux build stays clean.

### 3.4 What we deliberately do NOT use

- **`PrivateCloudComputeLanguageModel`** (verified to exist; requires the
  `com.apple.developer.private-cloud-compute` entitlement, checks authentication + PCC usage
  quota, and sends prompts to Apple's Private Cloud Compute servers). Even though PCC is
  privacy-respecting, the handoff rule is *"No servers of ours in the middle: data goes only to
  the user's server and their iCloud"* — Apple's cloud is a third party. Skip it; the on-device
  model is plenty for 3–5-word titles.
- **Long conversations / summarization on-device**: out of scope for v1; the on-device model's
  context window (verified `contextSize`, varies 4–8K tokens by variant) and capability list
  (verified article: good at summarize/extract/refine, *avoid* math/code/reasoning) make it a
  titler, not a chat model.

### 3.5 iOS 27 extras (gated)

Verified iOS 27.0+ members of the same framework:

- `SystemLanguageModel.Variant` — cases `core3`, `coreAdvanced3`, plus `displayName`. Useful to
  show "On-device model: AFM Core" in Settings › Privacy, or to decide whether guided generation
  is snappy enough. Gate:

  ```swift
  #if canImport(FoundationModels)
  if #available(iOS 27.0, *) {
      let variantName = SystemLanguageModel.default.variant?.displayName ?? "On-device"
  }
  #endif
  ```

- `LanguageModelSession.Usage` (`input`, `output`, `totalTokenCount`, iOS 27.0+) — could power a
  quiet "X tokens on-device this month" line in Settings › Privacy. Optional; skip in v1.

Because the deployment target is iOS 26.0, **every** FoundationModels call site still needs the
framework import guard (`#if canImport(FoundationModels)` is enough on iOS 26+, but the *member*
gates above are the iOS 27 ones).

---

## 4. Idiomatic SwiftUI vs. HTML-canvas replication (iOS 26 baseline)

The handoff canvas (`design/handoff/canvas/*.dc.html`) is a **reference for tokens, layout intent,
and copy — not a spec to pixel-clone** (README: "reference only; don't import it"). The verified
platform story makes the case stronger: standard SwiftUI components *automatically* adopt Liquid
Glass on iOS 26 (verified "Adopting Liquid Glass" overview: *"if your app uses standard components
from SwiftUI… your interface picks up the latest look and feel"* and *"reduce your use of custom
backgrounds… prefer to remove custom effects and let the system determine the background
appearance"*). Cloning HTML chrome would actively fight the system.

### 4.1 Liquid Glass: use the system material, per the handoff rule

Handoff rule: *"Liquid Glass only on floating controls (top buttons, composer, chips, banners,
menus), never on the conversation itself. Use the system glass (`.glassEffect`,
`GlassEffectContainer`) and don't draw your own blur."*

Verified API surface (all iOS 26.0+):

- `View.glassEffect(_:in:)` — default variant is `Glass.regular` within a shape behind content;
- `Glass` struct with `Glass.tint(_:)`, `Glass.interactive(_:)` (touch/pointer reactions like a
  system button), statics `Glass.clear`, `Glass.regular`;
- `GlassEffectContainer(spacing:content:)` — group sibling glass views so they blend/morph and
  render efficiently (use it for the composer card + chips + model chip cluster);
- `glassEffectUnion(id:namespace:)` — merge shapes of morphing controls (e.g. the solid button
  morphing Live voice → Send, handoff composer table);
- `GlassButtonStyle` / `GlassProminentButtonStyle` / `PrimitiveButtonStyle.glass` — the send/mic/
  stop buttons should be **button styles**, not custom-drawn circles;
- `glassEffectID(_:in:)` + `glassEffectTransition(_:)` (`matchedGeometry`, `materialize`) for
  morph animations between screens.

Concrete mapping:

| Handoff element | Native implementation |
|---|---|
| Composer card + chips + model chip | one `GlassEffectContainer`, `.glassEffect(.regular.tint(...), in: .rect(cornerRadius:))` per element; `glassEffectUnion` for the button morph |
| Top-bar buttons (sidebar, new chat) | `.glassEffect()` on plain `Button`s inside a toolbar |
| Offline banner (screen 19) | glass banner via `glassEffect`, system `.regular` tint |
| Conversation content | **no glass** — plain text on the page background (handoff rule) |
| Custom blur anywhere | forbidden; if a custom background is unavoidable (e.g. image mode overlay), test against Reduce Transparency |

### 4.2 Where to prefer native SwiftUI over the canvas

| Canvas screen | Canvas approach | Native idiom (recommendation) | Why |
|---|---|---|---|
| 9–13 Settings / Models / Model-edit / Family / Join | hand-built grouped rows | `Form` + `.formStyle(.insetGrouped)` sections, `LabeledContent`, `Toggle`, `TextField`, `NavigationLink` | Free Dynamic Type, layout direction, keyboard handling, VoiceOver grouping, iPad form width; matches screens 9–13's list semantics exactly |
| 8 Sidebar search | custom search field | `.searchable(text:, placement: .sidebar)` on the `NavigationSplitView` sidebar | System search UI, scopes for "Everyone / Mine / Images" filter via `.searchScopes` |
| 3 Model menu | custom popover | keep custom **only if** the icon-tile row design demands it; otherwise `Menu`/`Picker` with `.menuStyle(.borderlessButton)` | Native gets haptics, keyboard nav, iPad pointer hover free |
| 16/17 Dictation & Live voice | full-screen custom | custom views are correct here (waveform, orb) — they're content, not chrome | Keep; they're the app's signature screens |
| 18 Long-press message menu | custom popover | `.contextMenu` on message rows (see §4.3) | Accessibility + system consistency |
| Sheets (model menu footer → "Voice, dictation and images", screen 4) | custom overlay | `.sheet` + `.presentationDetents([.medium, .large])` + `.presentationBackground(.clear)` + `.presentationCornerRadius` | System drag/ dismiss/ detents/ keyboard avoidance; on iOS 26 the sheet chrome picks up glass automatically |
| 21 iPad | custom split | `NavigationSplitView` (sidebar 320 pt, detail 680 pt column via `.frame` + `.containerRelativeFrame`) | System column management, stage-manager friendly |

### 4.3 `.contextMenu` vs custom popover for message actions (screen 18)

Handoff screen 18 (`R4-msgmenu`) lists: Copy, Select text, Read aloud, Share · Regenerate, Try
another model ›, Branch into new chat · Delete.

**Native `.contextMenu` — pros:**
- Free long-press gesture, haptics, VoiceOver (`AXCustomContent`-free standard menu semantics),
  iPad pointer/keyboard support, and automatic adaptation to iOS 26/27 menu glass;
- `.contextMenu` supports nested submenus ("Try another model ›" maps naturally to a nested
  menu — verify `Menu` inside `contextMenu` renders as submenu in the SDK);
- Destructive "Delete" gets the system red treatment for free.

**Cons / why we might still customize:**
- The design shows a *compact horizontal chip row* with separators (·) — a visual the native menu
  doesn't reproduce;
- Capability-conditional rows ("Read aloud" only when a TTS model exists) are fine natively
  (`if` inside the menu builder) but the design's grouping needs care;
- Preview/peek actions ("Select text") interact with `TextSelection` (iOS 17.4+) — native
  `.textSelection(.enabled)` on `MessageBody` may replace "Select text" entirely (recommended:
  enable text selection and drop that menu row).

**Recommendation:** build the message actions as a native `.contextMenu` first (one sprint),
compare against `R4-msgmenu` on device, and only fall back to a custom glass popover if the design
owner insists on the exact chip-row look. The menu builder is small; both versions can share one
`MessageActions` enum in `LAFeatureState` so the UI choice stays reversible.

### 4.4 `AsyncImage` + custom `URLSession` for self-signed/authenticated image URLs

Generated images (handoff screen 5) and vision inputs come from the user's homelab, possibly with
a **self-signed certificate** (per-address trust setting) and an **Authorization header**.
`AsyncImage(url:)` uses `URLSession.shared` and **cannot be given a custom session or
headers** — so plain `AsyncImage` will fail for exactly our users. Plan:

1. Add `AuthenticatedImageLoader` in `LANetworking`: an actor wrapping the app's pinned/
   trust-self-signed `URLSession` (the same one `TLSPinStore` configures), with in-memory
   `NSCache<NSURL, UIImage>` + disk `URLCache` for retry storms.
2. Small SwiftUI view `HomelabImage` (placeholder → progress → image, `.transition(.opacity)`)
   used in place of `AsyncImage` everywhere. Keep `AsyncImage` only for fully-public URLs if any
   exist (none in the backend contract).
3. iOS 27 note: re-check whether the SDK adds session-configurable image loading before
   maintaining the custom view long-term (verify at build time; gated, non-blocking).

### 4.5 Small native wins worth taking in v1

- `.scrollPosition(id:)` / `ScrollPosition` (verified iOS 18+) for "jump to latest" + keeping the
  streaming tail pinned;
- `SensoryFeedback` / haptics on send/stop (system-standard, no custom `UIImpactFeedbackGenerator`);
- `.keyboardType`/`.textInputAutocapitalization` on the composer; `SubmitLabel`("Send") for the
  return key;
- `ContentUnavailableView` for empty chat/empty search states (iOS 17+, system-idiomatic);
- `.presentationDetents` + `.presentationContentInteraction(.scrolls)` on the model sheet so the
  keyboard doesn't fight it;
- Dynamic Type: never hard-code the canvas pt sizes on conversation text — use text styles
  (`.body`, `.callout`) and keep canvas sizes as *relative* guidance.

---

## 5. iOS 27 gating policy

Deployment target stays 26.0. Rules:

1. **Only two iOS 27 APIs are confirmed by platform metadata today** (verified §1):
   `SystemLanguageModel.Variant` and `LanguageModelSession.Usage`. Both are optional garnish;
   gate with `if #available(iOS 27.0, *)`.
2. Everything else iOS 27 claims from the task brief — the **Settings › Appearance glass clarity
   slider** (the handoff README already documents it: *"iOS 27 lets people set how clear or tinted
   the glass is with a slider… check that text on glass stays readable at both ends"*), swipe
   actions outside `List`, auto-minimizing navigation chrome while reading long responses — could
   **not** be verified against SDK docs in this environment (search providers were down). Treat
   them as:
   - *User-facing behavior*: automatic — semantic glass + standard components adapt for free; our
     job is a **readability QA pass** at both slider extremes + Reduce Transparency, on iOS 27
     devices/simulator, before polish sign-off.
   - *API-level features*: verify symbol existence in the iOS 27 SDK at build time, then gate:

   ```swift
   if #available(iOS 27.0, *) {
       // new idiom here
   } else {
       // iOS 26 fallback (must remain the tested default)
   }
   ```

3. **Never** make an iOS 26 user's core flow depend on an iOS 27 branch. CI (doc 07) builds
   against the current SDK; the screenshot suite runs on the iOS 26/27 simulator matrix already —
   add the iOS 27 leg when the SDK ships.
4. `#available` checks belong in view/model code, not in `LACModels` value types (keep the
   package iOS-version-agnostic where possible; platform branches live in app-target adapters).

---

## 6. Live Activity / Dynamic Island — evaluate, don't build in v1

Verified ActivityKit surface (iOS 16.2+): `Activity.request(attributes:content:pushType:style:
alertConfiguration:start:)`, `Activity.update(_:alertConfiguration:timestamp:)`,
`Activity.end(_:dismissalPolicy:timestamp:)`, `ActivityContent(state:staleDate:relevanceScore:)`,
`contentUpdates`, `pushToken`/`pushToStartToken` streams, `Activity.ContentState` (`.active`/
`.ended`). A Live Activity **must** be rendered by a Widget extension → same second-App-ID/Match
cost as §2.4 controls, and it shares that target, so the marginal cost *after* v1.1 is low.

### Candidate use cases, honestly scored

| Use case | Verdict | Reasoning |
|---|---|---|
| **FLUX / SD image generation (20–40 s on a home GPU)** | **Best candidate for v1.1** | Long, progress-able, background-able work. Dynamic Island shows "Generating image…" + elapsed/progress; Lock Screen shows the same; user can leave the app. Update via `Activity.update` from the existing SSE/poll loop; end with the finished image count. No push needed (local updates only) → simpler than push-enabled activities. |
| **Live Voice background status** | **Skip** | Live Voice is a foreground full-screen experience (handoff screen 17) with its own captions/orb. Background audio sessions already get the system orange pill + Now Playing controls — a custom Live Activity adds provisioning cost for near-zero value. Revisit only if we ever add true background voice (needs `voip`/audio background modes anyway — bigger conversation). |
| **Offline queue "sends when homelab is back"** | Skip for now | The in-app glass banner (screen 19) covers it; a Live Activity for a queued message is over- notification. |
| **Family-library sync progress** | Skip | CloudKit sync is fast and quiet; system handles it. |

If v1.1 proceeds: one `ActivityAttributes` struct (e.g. `ImageGenAttributes(chatTitle,
modelDisplay, startedAt)`), `ActivityKit` calls in the image-generation feature of `LAFeatureState`,
UI in the shared extension target. `staleDate` + `relevanceScore` (verified members) keep the
system from showing dead activities.

---

## 7. Recommended phasing

### Core v1 — single app target, zero extra provisioning profiles

Everything below is app-target code on the iOS 26.0 deployment target; the Phase-1 TestFlight
pipeline (doc 01: one `app_identifier`, Match-managed) is untouched:

1. `App/Sources/Intents/` — `StartLiveVoiceIntent`, `AskHomelabIntent` (+ `HomelabQuery` facade
   over `LANetworking.complete(prompt:modelID:)`), `NewChatIntent`, `StartDictationIntent`,
   `HomelabShortcuts` (`AppShortcutsProvider`).
2. `LocalTitleGenerator` (FoundationModels) + fallback chain + `titleSource` in `LACModels`.
3. Native-idiom pass per §4 (Form/settings, `.searchable`, sheets+detents, contextMenu messages,
   `HomelabImage` loader, glass on floating controls only).
4. Docs/labels: Shortcuts help page in Settings › Privacy ("Siri & Shortcuts talk only to your
   server; titles can be generated on-device").

**Acceptance for v1:** intents visible in Shortcuts app; Action Button binding works;
"Ask homelab" answers in Siri without opening the app; titles generate offline on an
Apple-Intelligence device and fall back cleanly on a non-AI device; no new bundle IDs, no new
Match profiles, no new entitlements.

### v1.1 — Extension Pack (pay the provisioning cost once)

One new Widget extension target covering **both** controls and Live Activities:

```yaml
# project.yml sketch (XcodeGen) — verify exact target keys against XcodeGen 2.49 docs at build time
WidgetExtension:
  type: app-extension
  platform: iOS
  deploymentTarget: "26.0"
  dependencies:
    - target: LocalAIChatCore        # shared intent structs + HomelabQuery facade
  settings:
    base:
      PRODUCT_BUNDLE_IDENTIFIER: com.davidbirks.localaichat.Widget
      INFOPLIST_FILE: WidgetExtension/Info.plist
  entitlements:
    WidgetExtension.entitlements:
      com.apple.security.application-groups:
        - group.com.davidbirks.localaichat
      keychain-access-groups:
        - "$(AppIdentifierPrefix)com.davidbirks.localaichat"
```

Portal/Match checklist (doc 01 follow-ups):
- [ ] Register App ID `com.davidbirks.localaichat.Widget` (no special capabilities needed for
      controls; App Group + Keychain sharing as above).
- [ ] `fastlane match appstore/development com.davidbirks.localaichat.Widget` bootstrap in
      `dbirks/ios-certificates`.
- [ ] Fastfile: build/sign the extension alongside the app (same scheme if it's a target
      dependency; otherwise two `increment_build_number`/`gym` calls).
- [ ] App Group shared container for control state + capability cache.
- [ ] Controls: `ControlWidgetButton` ("Ask homelab", "Live voice"), optional
      `ControlWidgetToggle` (family-library sharing); `AppIntentControlConfiguration` only if we
      ship a configurable control (e.g. pick model).
- [ ] Live Activity for image generation (§6) in the same target.
- [ ] Re-verify `ControlWidgetButton`/`ControlWidgetToggle` API names in the shipping SDK (the
      legacy `ControlWidget` 404s — §2.4 naming trap).

### Post-v1 polish
- iOS 27 leg of the simulator matrix + glass-clarity-slider readability QA (§5).
- `Variant`/`Usage` display in Settings › Privacy (gated, §3.5).

---

## 8. Verification checklist & open questions

Done in this doc:
- [x] App Intents / Shortcuts / controls API names + minimum OS verified against live Apple docs
      JSON (§1 table); `ControlWidget` stale-name trap documented.
- [x] FoundationModels availability enum + reasons + guided generation + iOS 27-only members
      verified; PCC excluded with entitlement evidence (`com.apple.developer.private-cloud-compute`).
- [x] `Glass` iOS 26.0 platform metadata verified; glass API list pulled from the SDK docs index.
- [x] ActivityKit request/update/end signatures verified; Live Activity = extension-target cost.
- [x] Phasing split: single-target v1 vs extension-pack v1.1, with project.yml + Match checklist.

Open questions for the orchestrator / David:
1. **Intent result UX for `AskHomelabIntent`**: return the full answer as the Siri dialog, or a
   1–2 sentence summary + "open in app" affordance? (Long answers are awkward spoken; Shortcuts
   users may want the full text as output.) Suggested: full text as `.value`, spoken dialog =
   first ~200 chars.
2. **Widget extension bundle-ID suffix**: `.Widget` assumed above; confirm against the final
   bundle-ID decision (doc 01 open question #1) before creating the portal App ID.
3. **iOS 27 SDK access**: the environment could not confirm iOS 27-only SwiftUI additions
   (clarity-slider APIs, swipe actions outside `List`, minimizing chrome). Whoever builds on the
   macOS CI runner should run a quick symbol audit (`xcodebuild -showSDKVersions`, header grep)
   when the iOS 27 SDK is installed, and update §5.
4. **`.contextMenu` vs chip-row popover** (screen 18): needs a design-owner call after a device
   prototype (§4.3).
5. **Live Activity scope**: confirm image-gen progress is worth the v1.1 slot vs shipping
   controls alone.

---

*End of document 10. Sources: Apple Developer documentation JSON API, fetched 2026-12-21
(paths listed in §1); `design/handoff/README.md`; `docs/research/01`, `07`.*
