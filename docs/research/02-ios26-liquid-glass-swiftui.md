# iOS 26 / iOS 27 SwiftUI & Liquid Glass engineering research

Research date: **2026-12-21**. Target: native Swift 6, SwiftUI, iOS 26+; iOS 27 is current.
Sources are Apple Developer documentation, WWDC25/26 sessions, Apple HIG, and (only for the
XcodeGen project format) the XcodeGen project specification. Apple's documentation Markdown was
used to verify declarations and availability; links below use the normal documentation URLs.
Swift snippets are structural patterns; `Message`, `ModelDescriptor`, `StreamEvent`, and other
app-specific view/model names are placeholders.

## Executive recommendations for this app

- Use **system Liquid Glass**, not a hand-drawn blur. Apply it to floating controls/navigation:
  top buttons, composer, chips, banners, menus, and the jump-to-latest pill. Do **not** put glass
  on message bubbles or on the scrolling conversation itself. This is both the project rule and
  consistent with Apple's “controls and navigation” / “don't use it in the content layer” guidance
  ([Materials](https://developer.apple.com/design/human-interface-guidelines/materials)).
- Prefer `.regular` glass for the composer, model menu, banners, and other text-heavy surfaces.
  Reserve `.clear` for components over media-rich backgrounds with a deliberate dimming treatment.
  Use tint for emphasis/a meaning, not for every control
  ([WWDC25, Meet Liquid Glass](https://developer.apple.com/videos/play/wwdc2025/219/)).
- Keep one persistent composer view and one persistent action button. Animate their geometry and
  crossfade their contents; do not replace the glass view or its shape between idle and focused
  states. Use `GlassEffectContainer` plus stable `glassEffectID` values for morphs.
- Use iOS 26 `safeAreaBar(edge: .bottom, ...)` for the floating bottom composer. It insets the
  safe area **and extends scroll edge effects**, unlike a plain toolbar or an opaque backing view
  ([safeAreaBar](https://developer.apple.com/documentation/swiftui/view/safeareabar(edge:alignment:spacing:content:)-9hwgb)).
- Treat streaming as a coalesced UI problem, not a “scroll to bottom on every token” problem.
  Parse SSE off the main actor, publish bounded snapshots, keep stable row identities, and pause
  following only after a user-initiated scroll away from the bottom.
- Use `@Observable` for UI-facing state, but keep networking, audio, Core Data, and CloudKit state
  behind explicit isolation boundaries. `@Observable` is observation, **not** thread safety.
- Use an Icon Composer `.icon` bundle for the primary iOS 26+ icon. Let Xcode 26+ generate the
  required variants/fallbacks; XcodeGen only generates the project, it does not render the icon.

## 1. Liquid Glass APIs (verified)

### Declaration and availability cheat sheet

All of these are iOS 26+ unless noted. The signatures below were checked against Apple's current
DocC JSON/Markdown, not remembered from a blog.

| API | Verified signature / meaning | Source |
|---|---|---|
| `glassEffect(_:in:)` | `nonisolated func glassEffect(_ glass: Glass = .regular, in shape: some Shape = DefaultGlassEffectShape()) -> some View` | [View.glassEffect](https://developer.apple.com/documentation/swiftui/view/glasseffect(_:in:)) |
| `Glass` | `struct Glass`; variants `.regular`, `.clear`, `.identity`; `tint(_ color: Color?) -> Glass`; `interactive(_ isEnabled: Bool = true) -> Glass` | [Glass](https://developer.apple.com/documentation/swiftui/glass), [interactive](https://developer.apple.com/documentation/swiftui/glass/interactive(_:)), [tint](https://developer.apple.com/documentation/swiftui/glass/tint(_:)) |
| `GlassEffectContainer` | `@MainActor @preconcurrency init(spacing: CGFloat? = nil, @ContentBuilder content: () -> Content)` | [container init](https://developer.apple.com/documentation/swiftui/glasseffectcontainer/init(spacing:content:)) |
| `glassEffectID(_:in:)` | `nonisolated func glassEffectID(_ id: (some Hashable & Sendable)?, in namespace: Namespace.ID) -> some View` | [glassEffectID](https://developer.apple.com/documentation/swiftui/view/glasseffectid(_:in:)) |
| `glassEffectUnion(id:namespace:)` | `@MainActor @preconcurrency func glassEffectUnion(id: (some Hashable & Sendable)?, namespace: Namespace.ID) -> some View`; combines matching shape/variant/ID geometry into one shape | [glassEffectUnion](https://developer.apple.com/documentation/swiftui/view/glasseffectunion(id:namespace:)) |
| `glassEffectTransition(_:)` | `func glassEffectTransition(_ transition: GlassEffectTransition) -> some View`; `.matchedGeometry` and `.materialize` are the system transition choices | [glassEffectTransition](https://developer.apple.com/documentation/swiftui/view/glasseffecttransition(_:)) |
| `.buttonStyle(.glass)` | `static var glass: GlassButtonStyle`; standard context-aware glass button style | [PrimitiveButtonStyle.glass](https://developer.apple.com/documentation/swiftui/primitivebuttonstyle/glass) |
| `.buttonStyle(.glassProminent)` | `static var glassProminent: GlassProminentButtonStyle`; prominent standard style | [PrimitiveButtonStyle.glassProminent](https://developer.apple.com/documentation/swiftui/primitivebuttonstyle/glassprominent) |
| `.glass(_:)` (used as `.buttonStyle(.glass(.clear))`) | `static func glass(_ glass: Glass) -> Self`; customize variant/tint | [PrimitiveButtonStyle.glass(_:)](https://developer.apple.com/documentation/swiftui/primitivebuttonstyle/glass(_:)) |

**Important distinction:** `glassEffectID` coordinates morphing during view-hierarchy transitions or
animations. `glassEffectUnion` is for making multiple geometries contribute to one glass shape at
rest. Do not use a union merely to make the voice/send button morph; use a container and a stable
ID. Apple's full guide also says to apply `glassEffect` after modifiers that affect the view's
appearance, limit the number of containers/effects onscreen, and avoid too many separate containers
([Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)).
WWDC25 also explains that glass cannot sample other glass: nearby effects in separate containers
can produce inconsistent sampling, so group related controls in one container
([Build a SwiftUI app with the new design](https://developer.apple.com/videos/play/wwdc2025/323/)).
For added/removed effects, `.matchedGeometry` is the default within the container's spacing;
`.materialize` is the simpler choice for effects farther away
([Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)).

### Composer: one shape, two layouts

A 52 pt-high rounded rectangle with a 26 pt radius is already a capsule. Keeping the **same
`RoundedRectangle` shape** avoids a capsule-to-rounded-rectangle identity change while the card
expands. The following is the structural pattern; `ComposerField` and `ActionButton` are your
content views:

```swift
struct ComposerGlass: View {
    @Namespace private var glassNamespace

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                ComposerField()
                    .frame(minHeight: 52)
                    .glassEffect(
                        .regular.interactive(),
                        in: .rect(cornerRadius: 26)
                    )
                    .glassEffectID("composer", in: glassNamespace)

                ActionButton()
                    .frame(width: 52, height: 52)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .glassEffectID("composer-action", in: glassNamespace)
            }
        }
    }
}
```

- Keep `glassEffectID("composer", ...)` and `glassEffectID("composer-action", ...)` stable across
  idle/focused and voice/send states. A new ID is for a genuinely new effect, not a new glyph.
  Keep container spacing no larger than the interior layout spacing when separate shapes are desired;
  Apple notes that a larger container spacing makes nearby glass blend at rest.
- Animate the frame/height and crossfade the contents with `withAnimation` or `.animation(...,
  value: focused)`. Do not conditionally remove and recreate the outer glass view.
- Use `.regular.interactive()` for custom controls or containers containing interactive elements.
  Static banners do not need interactive shimmer; fewer effects means better rendering behavior.
- For a simple standard button, prefer `.buttonStyle(.glass)` or `.buttonStyle(.glassProminent)`.
  There is **no** `.glassProminent(_:)` method in the verified API; use `.glass(_:)` when a custom
  `Glass` value is needed. Do not stack a custom `.glassEffect` and a glass button style on the same
  control unless you have a specific reason and have tested the result.

### Live Voice ↔ Send: preserve identity, change only content

```swift
Button(action: primaryAction) {
    ZStack {
        if hasText || isStreaming {
            Image(systemName: isStreaming ? "stop.fill" : "arrow.up")
                .transition(.opacity)
        } else {
            Image(systemName: "waveform")
                .transition(.opacity)
        }
    }
    .frame(width: 52, height: 52)
    .glassEffect(.regular.interactive(), in: .circle)
    .glassEffectID("composer-action", in: glassNamespace)
    .accessibilityLabel(isStreaming ? "Stop" : hasText ? "Send" : "Live voice")
}
```

Keep the button in the same `GlassEffectContainer` and keep its ID unchanged. Change the glyph,
action, and accessibility label, not the glass identity. If the approved design requires an opaque
white primary action rather than glass, implement that treatment consistently in both states; do
not switch between an opaque custom fill and a different glass material mid-morph.

### iOS 27 clear/tinted slider and accessibility

WWDC26 explicitly says the new **Settings › Appearance Liquid Glass slider** ranges from ultra clear
to fully tinted and that already-adopted Liquid Glass responds automatically without developer code
changes ([WWDC26 Keynote](https://developer.apple.com/videos/play/wwdc2026/101), [WWDC26 SwiftUI](https://developer.apple.com/videos/play/wwdc2026/269)).
There is no need—and no verified public API—to read that slider or manually reproduce its value.

Practical legibility rules:

1. Use `.regular` for text and icons on glass. Apple says regular glass blurs/adjusts luminosity to
   maintain foreground legibility; HIG specifically recommends it for alerts, sidebars, and popovers
   ([Materials](https://developer.apple.com/design/human-interface-guidelines/materials)).
2. Keep busy conversation text out from under the glass in the resting layout. Let scroll edge
   effects separate scrolling content from floating controls. `safeAreaBar` extends that effect;
   if a custom overlay needs it, prefer the automatic style and test `.soft` rather than adding a
   hard opaque band ([Scroll views](https://developer.apple.com/design/human-interface-guidelines/scroll-views)).
3. Use system vibrant/semantic foreground colors. Do not force white text on glass in light mode or
   over a light slider setting. Tint only a primary action/status; the system maps tinted glass to
   the brightness underneath.
4. `.clear` is permanently more transparent. Apple requires a dimming layer or other treatment for
   legibility; HIG suggests approximately 35% dark dimming over bright content. For this app, avoid
   `.clear` on the composer/menu unless the background is intentionally media-rich
   ([Glass.clear](https://developer.apple.com/documentation/swiftui/glass/clear)).
5. Test the slider at both extremes over dark, light, and colorful content, in Light/Dark/System and
   increased contrast. A fixed hex foreground/background does not adapt like a system color.

`accessibilityReduceTransparency` and `accessibilityReduceMotion` are verified environment values:

```swift
@Environment(\.accessibilityReduceTransparency) private var reduceTransparency
@Environment(\.accessibilityReduceMotion) private var reduceMotion
```

- Reduce Transparency makes system Liquid Glass frostier and obscures more of the background;
  Apple's environment documentation says UI backgrounds should not be semi-transparent when it is
  on ([accessibilityReduceTransparency](https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityreducetransparency)).
  Let the system adapt the material; remove any custom opaque backing that defeats that behavior.
- Reduce Motion makes the system reduce some glass effects and disable elastic properties. WWDC25
  confirms these accessibility behaviors are automatic for system glass ([Meet Liquid Glass](https://developer.apple.com/videos/play/wwdc2025/219/)).
  For custom caret pulses, voice-orb breathing, and morphs, also gate your own animation with
  `reduceMotion`; show Listening/Thinking/Speaking as text rather than relying on motion alone.
  `accessibilityReduceMotion` itself asks UI to avoid large animations, especially simulated 3D
  ([environment value](https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityreducemotion)).

## 2. Chat UI ergonomics

### Keyboard-attached floating composer

Use the iOS 26 vertical `safeAreaBar` on the **chat column**, not on the whole split view:

```swift
struct ChatScreen: View {
    @State private var draft = ""
    @FocusState private var composerFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            conversationScrollView
        }
        .safeAreaBar(edge: .bottom, alignment: .center, spacing: 0) {
            ComposerCard(draft: $draft, focused: $composerFocused)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
        }
    }

    private var conversationScrollView: some View {
        ScrollView {
            LazyVStack {
                ForEach(messages) { message in
                    MessageRow(viewModel: message.viewModel)
                        .id(message.id)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }
}
```

The vertical signature is:

```swift
nonisolated func safeAreaBar(
    edge: VerticalEdge,
    alignment: HorizontalAlignment = .center,
    spacing: CGFloat? = nil,
    @ContentBuilder content: () -> some View
) -> some View
```

It makes space by vertically insetting the modified view, adjusts the safe area, and extends the
edge effect of affected scroll views. That is the best match for a floating composer: the system
can separate the conversation from the control without an opaque custom bar. The older
`.safeAreaInset(edge: .bottom, ...)` remains available and is a reasonable fallback, but it only
insets the safe area; it does not explicitly extend the scroll edge effect. `.toolbar` is for
navigation bars/actions, not a free-form floating text composer, and is more likely to introduce
an unwanted bar/backing treatment.

Keep the composer in one safe-area slot. Do not add a second `VStack` with `.background(.regularMaterial)`
or another blur behind it. If a custom overlay is unavoidable, use one scroll view behind the
floating element and the automatic/soft scroll edge effect; do not stack multiple edge effects.

### Stable expansion and keyboard behavior

Use one vertical `TextField`, rather than replacing a one-line field with a different editor:

```swift
TextField("Ask anything", text: $draft, axis: .vertical)
    .lineLimit(1...6)
    .focused($composerFocused)
```

`TextField(init(_:text:axis:))` and `lineLimit(_:)` are available since iOS 16. The field can grow
to six lines and then scroll internally. Keep the same field identity and `@FocusState`; replacing
the editor can lose first responder status and cause keyboard/layout jumps.

Implementation rules for zero jitter:

- Keep the outer glass shape and its `glassEffectID` constant. A 52 pt idle height with radius 26
  and an expanded card with radius 26 can share `.rect(cornerRadius: 26)`.
- Animate only the composer's height and the appearance of its bottom row. Do not animate the
  safe-area inset, the `ScrollView` frame, and the composer simultaneously.
- Reserve a stable 44–52 pt action slot. If a feature is unavailable, omit its control as required
  by the design, but animate the resulting layout change rather than repeatedly inserting/removing
  the whole composer.
- Apply `.scrollDismissesKeyboard(.interactively)` to the conversation scroll view. `.interactively`
  tracks the keyboard with the drag gesture and allows reversing the dismissal; `.immediately`
  would dismiss as soon as a drag begins ([ScrollDismissesKeyboardMode.interactively](https://developer.apple.com/documentation/swiftui/scrolldismisseskeyboardmode/interactively)).
- Test keyboard up/down, focusing another field, rotation, and composer expansion on a physical
  device. Safe-area behavior is exactly where simulator previews can hide jitter.

### Rock-solid streaming scroll behavior

The important API correction is that **`scrollPosition` takes a `Binding<ScrollPosition>`**, not a
bare ID or a bare `ScrollPosition` value:

```swift
nonisolated func scrollPosition(
    _ position: Binding<ScrollPosition>,
    anchor: UnitPoint? = nil
) -> some View
```

`ScrollPosition` can be initialized with `idType:` and `edge: .bottom`, and mutated with
`scrollTo(edge:)` or `isPositionedByUser`. `defaultScrollAnchor(_:for:)` has roles
`.initialOffset`, `.sizeChanges`, and `.alignment`; use them deliberately rather than letting a
blanket `.bottom` anchor fight a reader who has scrolled up
([ScrollPosition](https://developer.apple.com/documentation/swiftui/scrollposition), [defaultScrollAnchor](https://developer.apple.com/documentation/swiftui/view/defaultscrollanchor(_:for:)), [ScrollAnchorRole](https://developer.apple.com/documentation/swiftui/scrollanchorrole)).

```swift
struct ConversationScroll: View {
    let messages: [Message]
    let revision: Int // incremented by the coalesced UI publisher

    @State private var position = ScrollPosition(
        idType: Message.ID.self,
        edge: .bottom
    )
    @State private var followLatest = true
    @State private var userScrollSession = false
    @State private var showJumpToLatest = false

    var body: some View {
        ScrollView {
            LazyVStack {
                ForEach(messages) { message in
                    MessageRow(viewModel: message.viewModel)
                        .id(message.id)
                }
            }
            .scrollTargetLayout() // needed for ID-based scroll targets
        }
        .scrollPosition($position, anchor: .bottom)
        .onChange(of: revision) {
            contentDidChange()
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.topLeading, for: .sizeChanges)
        .scrollDismissesKeyboard(.interactively)
        .onScrollPhaseChange { _, newPhase, context in
            if newPhase == .interacting {
                userScrollSession = true
            }
            if newPhase == .decelerating || newPhase == .idle {
                updateFollow(context.geometry, userInitiated: userScrollSession)
                userScrollSession = false
            }
        }
        .onScrollGeometryChange(for: Bool.self, of: isNearBottom) { _, newValue in
            if userScrollSession && !newValue {
                pauseFollowing()
            } else if newValue && !userScrollSession {
                resumeFollowing()
            }
        }
        .overlay(alignment: .bottom) {
            if showJumpToLatest {
                Button("Jump to latest") {
                    jumpToLatest()
                }
                .buttonStyle(.glass)
                .accessibilityLabel("Jump to latest message")
            }
        }
    }

    // Starting predicate; calibrate it with the app's contentInsets on device.
    private func isNearBottom(_ geometry: ScrollGeometry) -> Bool {
        geometry.visibleRect.maxY >= geometry.contentSize.height - 48
    }

    private func updateFollow(
        _ geometry: ScrollGeometry,
        userInitiated: Bool
    ) {
        if isNearBottom(geometry) {
            resumeFollowing()
        } else if userInitiated {
            pauseFollowing()
        }
    }

    private func pauseFollowing() {
        guard followLatest else { return }
        followLatest = false
        showJumpToLatest = true
        // Setting this clears a non-nil edge/point and lets the user own the offset.
        if position.edge != nil || position.point != nil {
            position.isPositionedByUser = true
        }
    }

    private func resumeFollowing() {
        guard !followLatest || showJumpToLatest else { return }
        followLatest = true
        showJumpToLatest = false
        position.scrollTo(edge: .bottom)
    }

    private func jumpToLatest() {
        followLatest = true
        showJumpToLatest = false
        position.scrollTo(edge: .bottom)
    }

    // Call once per coalesced UI revision, never once per raw SSE token.
    private func contentDidChange() {
        guard followLatest else { return }
        position.scrollTo(edge: .bottom)
    }
}
```

The `revision` hook uses the current `.onChange(of:initial:_:)` API; the older
`.onChange(of:perform:)` form is deprecated ([onChange](https://developer.apple.com/documentation/swiftui/view/onchange(of:initial:_:))).

Why the pieces matter:

- `.initialOffset = .bottom` gives the initial newest-message position. `.sizeChanges = .topLeading`
  avoids a blanket bottom re-anchor on content growth; the explicit follow state controls whether
  the reader is pulled down. When following, `contentDidChange` requests the bottom after each
  coalesced revision.
- `.interacting` marks a user scroll session; `.animating` is reserved for programmatic scrolling.
  The geometry callback only pauses following during a user session, so streaming-induced geometry
  changes do not accidentally disable auto-follow.
- `position.isPositionedByUser = true` is intentional: Apple documents that setting it clears a
  non-nil edge/point. It prevents the bottom edge binding from pulling the reader back while they
  are reading history. Returning to the bottom or tapping **Jump to latest** resumes following.
- `onScrollGeometryChange(for:of:action:)` transforms geometry to an `Equatable` value so the action
  runs only when that value changes. Apple explicitly warns that geometry changes frequently and
  large parts of the app should not be updated for each one
  ([onScrollGeometryChange](https://developer.apple.com/documentation/swiftui/view/onscrollgeometrychange(for:of:action:))).
  The three-argument `onScrollPhaseChange` overload also supplies `ScrollPhaseChangeContext.geometry`
  ([onScrollPhaseChange](https://developer.apple.com/documentation/swiftui/view/onscrollphasechange(_:)-1k12m)).
- Both modifiers act on the **first scroll view in the hierarchy**. Keep one vertical conversation
  `ScrollView`; do not nest another vertical scroll view. Horizontal code-block scrolling is fine.
- `LazyVStack` creates rows only as needed, but it does not make expensive row bodies free. Use
  stable message IDs and per-row view models; do not recreate all rows or reparse the whole
  conversation on every token.

### Streaming performance: bound work, not tokens

Use `URLSession.AsyncBytes` for incremental response processing; it is an `AsyncSequence` and also
offers character/Unicode-scalar/line adaptations. Parse SSE event boundaries in the networking
actor—an arbitrary network chunk is not necessarily one SSE event
([URLSession.bytes(for:delegate:)](https://developer.apple.com/documentation/foundation/urlsession/bytes(for:delegate:)), [URLSession.AsyncBytes](https://developer.apple.com/documentation/foundation/urlsession/asyncbytes)).

A practical pipeline is:

1. **Networking actor:** owns `URLSession`, request cancellation, byte buffering, and SSE parsing.
   Emit `Sendable` event values or immutable message snapshots; never mutate the SwiftUI model from
   a URL callback.
2. **Coalescer:** accumulate deltas and publish at most one snapshot per main run-loop/display
   frame (optionally a profiled 16–33 ms cadence). The raw SSE stream must remain lossless. If a
   snapshot stream can discard older
   snapshots, `AsyncThrowingStream.Continuation.BufferingPolicy.bufferingNewest(1)` is an available
   policy, but do **not** use it to drop raw tokens
   ([BufferingPolicy](https://developer.apple.com/documentation/swift/asyncthrowingstream/continuation/bufferingpolicy/bufferingnewest(_:))).
3. **Main-actor UI model:** apply the snapshot, increment a `revision`, and call `contentDidChange`.
   Incrementing a revision gives the scroll view a single, explicit place to react.
4. **Rows:** keep a stable `Message.ID` and a per-row observable view model. WWDC25's performance
   session demonstrates that reading a whole favorites array from every row makes every row update;
   a small per-row observable model reduced updates to the rows that changed
   ([Optimize SwiftUI performance with Instruments](https://developer.apple.com/videos/play/wwdc2025/306/)).
   Apply the same idea to streaming text and Markdown: cache attributed content and reparse only
   the active message when possible.

Do not create a new `Task` per token, do not update the entire conversation on each delta, and do
not assume 60/120 fps is automatic. Profile with Instruments' SwiftUI template plus Time Profiler
and Hangs/Hitches on a physical device. Apple's render-loop guidance measures hitches against the
device's 60 Hz or 120 Hz deadlines and identifies layout/commit work as common bottlenecks
([Explore UI animation hitches and the render loop](https://developer.apple.com/videos/play/tech-talks/10855/)).

### iPhone drawer vs iPad `NavigationSplitView`

Read `@Environment(\.horizontalSizeClass)` and handle changes while the app is running; orientation,
Slide Over, and Split View can change it at runtime
([horizontalSizeClass](https://developer.apple.com/documentation/swiftui/environmentvalues/horizontalsizeclass)).
Keep the chat/model state in an app-level model so changing size classes does not reset it.

```swift
struct AppShell: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var drawerOpen = false

    var body: some View {
        if sizeClass == .regular {
            NavigationSplitView(columnVisibility: $columnVisibility) {
                Sidebar()
                    .navigationSplitViewColumnWidth(
                        min: 280, ideal: 320, max: 360
                    )
            } detail: {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    ChatColumn()
                        .frame(maxWidth: 680)
                    Spacer(minLength: 0)
                }
            }
        } else {
            CompactChatWithDrawer(drawerOpen: $drawerOpen)
        }
    }
}
```

`NavigationSplitView` collapses into a stack at narrow sizes and ignores its visibility control in
that collapsed state. For the approved iPhone ChatGPT-style drawer, use the compact branch instead
of relying on that stock collapse:

- A 44 pt sidebar button opens the drawer.
- A leading-edge-only `DragGesture` (roughly 20–24 pt hit area, minimum distance about 12 pt) opens
  it on a rightward swipe. Do not attach a full-screen drag gesture that competes with conversation
  scrolling.
- A plain dim backdrop (not another glass material) dismisses on tap. Use `.transition(.move(edge: .leading))`
  and an animation only when Reduce Motion is not enabled.
- Keep the drawer width at most about 320 pt (or a sensible fraction of a narrow screen), and keep
  the conversation/model state outside the drawer.

The edge-only gesture can be implemented without covering the conversation:

```swift
Color.clear
    .frame(width: 24)
    .contentShape(Rectangle())
    .highPriorityGesture(
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onEnded { value in
                if value.translation.width > 60,
                   abs(value.translation.height) < 80 {
                    drawerOpen = true
                }
            },
        isEnabled: !drawerOpen
    )
```

For iPad, `navigationSplitViewColumnWidth(min:ideal:max:)` is a preference, not a guarantee; SwiftUI
may adjust it to the available presentation. The 320 pt sidebar and centered 680 pt chat column are
therefore layout targets to verify in landscape, Split View, and Slide Over, not rigid constraints
([NavigationSplitView](https://developer.apple.com/documentation/swiftui/navigationsplitview), [column width](https://developer.apple.com/documentation/swiftui/view/navigationsplitviewcolumnwidth(min:ideal:max:))).

### Model menu: stock `Menu` vs custom glass popover

Current Apple documentation explicitly supports **two-line menu items**: initialize a `Button` with
a view builder containing multiple `Text` views; the first is the title and the second is the
subtitle. That helps with display name + raw ID, but it is not a general promise that an arbitrary
colored 26–32 pt tile, monospaced second line, checkmark, and footer actions will all render exactly
as designed ([Menu](https://developer.apple.com/documentation/swiftui/menu)). Prototype the stock
control on device, but use a custom popover for the approved rich row design rather than relying on
undocumented menu rendering behavior.

A custom card can use ordinary SwiftUI layout and one glass effect:

```swift
struct ModelMenuCard: View {
    let models: [ModelDescriptor]
    let selectedID: String
    let onSelect: (String) -> Void
    let onEdit: () -> Void
    let onCapabilities: () -> Void

    var body: some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(models) { model in
                    Button {
                        onSelect(model.id)
                    } label: {
                        HStack(spacing: 12) {
                            ModelIconTile(model: model) // 32 pt colored tile
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.displayName)
                                    .lineLimit(1)
                                Text(model.rawID)
                                    .font(.system(.footnote, design: .monospaced))
                                    .lineLimit(1)
                            }
                            Spacer()
                            if model.id == selectedID {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    .accessibilityLabel("\(model.displayName), \(model.rawID)")
                }

                Divider()
                Button("Edit names and icons", action: onEdit)
                Button("Voice, dictation and images", action: onCapabilities)
            }
            .padding(12)
            .glassEffect(
                .regular.interactive(),
                in: .rect(cornerRadius: 24)
            )
        }
        .frame(width: 320)
    }
}
```

If the row/footer buttons acquire their own glass borders, use `.buttonStyle(.plain)` for those
buttons so the card has one deliberate material rather than nested glass effects.

Attach it to the chip with the verified popover modifier:

```swift
Button("Choose model") {
    isModelMenuPresented = true
}
.popover(isPresented: $isModelMenuPresented) {
    ModelMenuCard(
        models: models,
        selectedID: selectedID,
        onSelect: selectModel,
        onEdit: editModels,
        onCapabilities: showCapabilities
    )
}
.presentationCompactAdaptation(horizontal: .popover, vertical: .sheet)
```

`.popover(isPresented:attachmentAnchor:arrowEdge:content:)` also accepts
`attachmentAnchor: .point(.bottom)` and an `arrowEdge`; choose the anchor/edge for the chip's actual
position rather than hard-coding an arrow direction. On iPhone, popovers normally adapt into sheets,
and vertically compact presentations can become full-screen covers. The compact-adaptation modifier
above requests `.popover` horizontally and `.sheet` vertically; test that choice on both orientations
([popover](https://developer.apple.com/documentation/swiftui/view/popover(ispresented:attachmentanchor:arrowedge:content:)), [compact adaptation](https://developer.apple.com/documentation/swiftui/view/presentationcompactadaptation(horizontal:vertical:))).

**When a matched-geometry overlay is preferable:** use an in-hierarchy `ZStack`/overlay with the
chip and menu inside the **same** `GlassEffectContainer` and `@Namespace`. Give the chip and menu
different stable IDs when they are different shapes, and animate their appearance. A `.popover` is
a separate presentation and should not be assumed to participate in that container's morph. Use the
overlay when the chip → menu transition is a requirement; otherwise the system popover is simpler
and gives better presentation behavior. `glassEffectUnion` is not a substitute for this transition.

## 3. Swift 6 concurrency and state management

### Build settings: verify the target, don't assume

Xcode 26 includes Swift 6.2. New app templates enable “main actor by default” / approachable
concurrency, and Swift 6.2 can infer `@MainActor` for unannotated code in a module. This is separate
from SwiftUI's own `@MainActor` isolation on `View` ([WWDC25 Explore concurrency in SwiftUI](https://developer.apple.com/videos/play/wwdc2025/266), [WWDC25 Embracing Swift concurrency](https://developer.apple.com/videos/play/wwdc2025/268)).

For the app target, use and verify:

| Build setting | Recommended value | Meaning |
|---|---|---|
| `SWIFT_VERSION` | `6.2` | Swift 6.2 language mode; strict concurrency is complete in Swift 6 mode |
| `SWIFT_STRICT_CONCURRENCY` | `complete` | Complete data-race checking |
| `SWIFT_DEFAULT_ACTOR_ISOLATION` | `MainActor` | Infer main-actor isolation for unannotated UI-module code |
| `SWIFT_APPROACHABLE_CONCURRENCY` | `YES` | Enables the approachable-concurrency upcoming features; use intentionally in the app/UI module |

Apple's build-settings reference confirms these setting names and that strict checking is always
complete in Swift 6 mode ([Build settings reference](https://developer.apple.com/documentation/xcode/build-settings-reference)).
For a Swift package using PackageDescription 6.2, the corresponding API is
`.defaultIsolation(MainActor.self)`; its only valid actor argument is `MainActor.self` or `nil`
([defaultIsolation](https://developer.apple.com/documentation/packagedescription/swiftsetting/defaultisolation(_:_:))).
Do not apply main-actor-by-default blindly to a general-purpose networking package; make those
boundaries explicit there.

### `@Observable` is for observation, not synchronization

```swift
import Observation
import SwiftUI

@Observable
@MainActor
final class ChatUIModel {
    var messages: [Message] = []
    var draft = ""
    var revision = 0
    var isStreaming = false
}
```

`@Observable()` adds observation support and conformance to `Observable`; merely conforming to the
protocol does not add observation ([Observable()](https://developer.apple.com/documentation/observation/observable())). Keep this class on the main actor (explicitly or through the verified default
isolation). Do not share a mutable `@Observable` class with background tasks. Pass immutable,
`Sendable` snapshots/events across actor boundaries instead.

**iOS 27 state note:** WWDC26 converts `@State` to a macro with lazy class initialization, once per
view lifetime, and back-deploys that behavior to releases that already support `@Observable`.
If you assign a class in `init`, remove a redundant default assignment at the declaration; Apple
notes this can be source-breaking. This is a state-lifetime improvement, not a concurrency boundary
([WWDC26 SwiftUI](https://developer.apple.com/videos/play/wwdc2026/269), [WWDC26 guide](https://developer.apple.com/wwdc26/guides/swiftui/)).

A useful boundary map for this app:

| Component | Isolation / ownership | What crosses the boundary |
|---|---|---|
| `ChatUIModel`, composer, scroll state | `@MainActor` / default main-actor UI module | Immutable message snapshots and UI commands |
| `ChatStreamer` / `ModelRepository` | `actor`; owns `URLSession`, cancellation, SSE parser and connection state | `Sendable` events, model DTOs, errors |
| Audio service | One serialized audio isolation domain (actor or dedicated audio queue); engine/session owned there | Throttled level/state snapshots to MainActor; engine callbacks never mutate UI directly |
| Persistence / CloudKit | Persistence actor plus each context's own queue; `NSPersistentCloudKitContainer` or `CKSyncEngine` owned there | `NSManagedObjectID`, DTOs, sync status; never managed-object instances across queues |

For audio, `AVAudioEngine` is a class, not a Swift actor. Choose one serialization domain for the
engine and audio session, and marshal level/timer updates to MainActor at a bounded rate. Do not
solve this by annotating every audio callback `@MainActor` or by concurrently mutating a shared
engine graph. Its `Sendable` conformance does not make concurrent graph mutation a good design
([AVAudioEngine](https://developer.apple.com/documentation/avfaudio/avaudioengine)).

For Core Data, bind each context and its retrieved objects to that context's queue. Use
`perform(_:)` for asynchronous work and `performAndWait(_:)` for synchronous work; use
`NSManagedObjectID` when handing references between queues
([Using Core Data in the background](https://developer.apple.com/documentation/coredata/using-core-data-in-the-background)).
`NSPersistentCloudKitContainer` and `CKSyncEngine` are available for the handoff's sharing design,
but their delegate/state callbacks still need a single persistence serialization domain. `CKSyncEngine`
is `Sendable`; that does not make a mutable delegate, context, or managed object safe to share
([CKSyncEngine](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5)).

### Streaming actor shape

The following is the intended shape, with SSE parsing elided. `StreamEvent` should be a `Sendable`
value type, and a real app should use its configured session/delegate for custom TLS rather than
assuming `URLSession.shared` is sufficient:

```swift
actor ChatStreamer {
    private let session: URLSession

    init(session: URLSession) {
        self.session = session
    }

    func stream(request: URLRequest) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, _) = try await session.bytes(for: request)
                    for try await line in bytes.lines {
                        // Parse one complete SSE event and yield a Sendable StreamEvent.
                        // continuation.yield(event)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
```

Consume that stream in one structured task, cancel it on Stop/chat change, and coalesce its output
before mutating `ChatUIModel`. Avoid `Task.detached` for UI mutation. `Sendable` means a value can
cross concurrency domains without a data race; actors protect their own mutable state, while
`@MainActor` classes are implicitly sendable because the main actor coordinates access
([Sendable](https://developer.apple.com/documentation/swift/sendable)).

## 4. App icon and appearance

### Icon Composer `.icon` vs `AppIcon.appiconset`

| Format | What it provides | When to use |
|---|---|---|
| **Icon Composer `.icon` bundle** | Layered SVG/PNG artwork plus Icon Composer metadata; Default, Dark, and Mono annotations, with clear/tinted options and Liquid Glass controls | Primary iOS 26+ icon when you want system Liquid Glass and appearance variants |
| **`AppIcon.appiconset`** | Traditional asset-catalog image wells; iOS supports Any (light), Dark, and Tinted variations; a single 1024×1024 image can generate sizes | Existing/legacy artwork, tvOS/visionOS stacks, or when exact older-release appearance must be preserved |

Apple says an Icon Composer file is added to the Xcode target and the system renders the different
platforms, appearances, and sizes from it. It also generates app-icon images at build time for older
releases. **Adding an Icon Composer file replaces the existing icon asset catalog** for that purpose;
do not keep two competing primary `AppIcon` sources ([Creating your app icon using Icon Composer](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer)).
Other assets still belong in `Assets.xcassets`.

For the handoff's final icon (the [standalone Icon Composer download](https://developer.apple.com/icon-composer/)
requires macOS Tahoe 26.4+; current Xcode includes the tool):

1. Design layered, unmasked square artwork (1024×1024 for iPhone/iPad/Mac). Prefer SVG; outline text
   and avoid pre-baked blur/shadows/specular effects that the system should provide. Icon Composer
   recommends at most four layer groups for complexity control.
2. Annotate Default, Dark, and Mono in Icon Composer. Preview clear and tinted Mono variants over
   real backgrounds and at small sizes. Keep the core glyph consistent across appearances
   ([App icons HIG](https://developer.apple.com/design/human-interface-guidelines/app-icons)).
3. Add the `.icon` bundle to the app target. Set the target's **App Icon** name to `AppIcon` **without
   the extension**. Remove the duplicate primary `AppIcon.appiconset` if using the `.icon` source.
4. Build on a Mac with Xcode 26+; `xcodebuild` performs the icon compilation/generation. Fastlane
   should archive that result, not try to reinterpret the Icon Composer format. If App Store Connect
   requires a flattened 1024 px marketing icon, export that deliberately from Icon Composer.

XcodeGen only writes the project. A synchronized-folder source is a clean way to include the bundle
without manually listing every layer:

```yaml
targets:
  App:
    sources:
      - path: App
        type: syncedFolder
    settings:
      # Target App Icon name: AppIcon (no .icon extension)
      ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon
      SWIFT_VERSION: 6.2
      SWIFT_STRICT_CONCURRENCY: complete
      SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor
      SWIFT_APPROACHABLE_CONCURRENCY: YES
```

XcodeGen documents `syncedFolder` and explicit `buildPhase: resources` for file sources
([ProjectSpec](https://github.com/yonaskolb/XcodeGen/blob/master/Docs/ProjectSpec.md)). If you use an
explicit file source instead of a synchronized folder, put the `.icon` bundle in the resources build
phase. Run `xcodegen generate`, inspect the generated project with `xcodegen dump`, and verify the
actual build with `xcodebuild -showBuildSettings` and an archive on the Mac CI runner. The Linux
research environment cannot perform that final Xcode build.

### Dark-first semantic colors that survive Light/Dark/System

Prefer named asset-catalog color sets with Any/Light/Dark (and increased-contrast variants where
needed). `Color("name")` resolves the appropriate variant at render time
([Color.init(_:bundle:)](https://developer.apple.com/documentation/swiftui/color/init(_:bundle:))):

```swift
extension Color {
    static let canvas = Color("Canvas")
    static let groupedCard = Color("GroupedCard")
    static let raisedFill = Color("RaisedFill")
    static let textPrimary = Color("TextPrimary")
    static let textSecondary = Color("TextSecondary")
    static let separator = Color("Separator")
}
```

Use semantic names in views, not raw hex values scattered through the UI. Even with a dark-first
approved palette, supply light variants: Liquid Glass can adapt to light content and the user can
choose Light, Dark, or Match iPhone. For text on glass, prefer system vibrant/semantic colors over a
fixed white/black value.

If an existing `UIColor` must be reused, `UIColor(dynamicProvider:)` and `Color(uiColor:)` are
verified and preserve adaptability:

```swift
let quietText = UIColor { traits in
    traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.949, green: 0.949, blue: 0.957, alpha: 1)
        : UIColor(red: 0.08, green: 0.09, blue: 0.10, alpha: 1)
}
let swiftUILight = Color(uiColor: quietText)
```

Always use the `traits` supplied to the closure, not the current environment's traits
([UIColor.init(dynamicProvider:)](https://developer.apple.com/documentation/uikit/uicolor/init(dynamicprovider:)), [Color.init(uiColor:)](https://developer.apple.com/documentation/swiftui/color/init(uicolor:))). Asset catalogs are preferable for new tokens; this bridge is for legacy UIKit colors.

## 5. Implementation and verification checklist

- [ ] Glass appears only on floating controls/navigation, never on message bubbles or the conversation
  content layer. No custom blur or opaque backing is used to imitate it.
- [ ] Composer remains one persistent glass view from the 52 pt idle capsule to the expanded card;
  Voice/Send/Stop keeps one action identity and updates its label/action.
- [ ] Keyboard dismissal is interactive, focus is retained during expansion, and there is no opaque
  bar or layout jump when the keyboard, rotation, or composer height changes.
- [ ] Fast SSE streaming remains lossless in the networking actor; UI receives coalesced snapshots.
  Scrolling up pauses following and reveals **Jump to latest**; returning to the bottom resumes it.
- [ ] Test with long messages, code blocks, images, Markdown re-layout, rotation, keyboard up/down,
  and a physical 60/120 Hz device. Use Instruments' SwiftUI, Time Profiler, and Hangs/Hitches tools.
- [ ] iPhone edge-swipe/button drawer and iPad persistent 320 pt sidebar / centered 680 pt column are
  tested in landscape, Split View, and Slide Over. Size-class changes preserve model state.
- [ ] Model menu is checked on device. If stock `Menu` cannot reproduce the approved rich rows, the
  custom popover/overlay is used; compact presentation behavior is tested in both orientations.
- [ ] Light, Dark, System, increased contrast, Reduce Transparency, and Reduce Motion are tested at
  both ends of the iOS 27 glass slider. VoiceOver labels and ≥44 pt touch targets are present.
- [ ] Swift 6 strict concurrency builds cleanly with the intended actor boundaries; no mutable
  `@Observable` object, managed object, audio engine, or CloudKit delegate is shared unsafely.
- [ ] The primary icon is an Icon Composer `.icon` bundle with Default/Dark/Mono variants. The Mac
  CI archive/TestFlight build proves Xcode 26+ compiles it and generates required fallbacks.

### API corrections and gotchas to carry into implementation

- Use `.scrollPosition($position, anchor: ...)`, not a nonexistent bare-value form.
- Use `.onScrollGeometryChange(for:of:action:)` (not `for:of:_:action:`), and remember that it and
  `onScrollPhaseChange` target the first scroll view in the hierarchy.
- Use `.buttonStyle(.glass)` / `.buttonStyle(.glassProminent)` for standard styles and
  `.buttonStyle(.glass(.regular.tint(...)))` for a custom `Glass`; there is no verified
  `.glassProminent(_:)` function.
- `glassEffectID` is for transitions/morphs; `glassEffectUnion` is for unified geometry at rest.
- iOS 27's glass slider is automatic system behavior, not a new SwiftUI property to read.
- Stock `Menu` now documents title + subtitle buttons, but the approved colored tile/mono ID/check/
  footer layout still warrants a custom popover or overlay rather than assumptions.
- `defaultScrollAnchor(.bottom)` can affect content-size changes. Use the role-specific anchors and
  explicit follow state shown above instead of relying on it as an auto-scroll switch.

## Sources and verification notes

Primary engineering references used for this document:

- WWDC25 [Meet Liquid Glass](https://developer.apple.com/videos/play/wwdc2025/219/) and
  [Build a SwiftUI app with the new design](https://developer.apple.com/videos/play/wwdc2025/323/).
- WWDC26 [Keynote](https://developer.apple.com/videos/play/wwdc2026/101) and
  [What's new in SwiftUI](https://developer.apple.com/videos/play/wwdc2026/269).
- Apple [Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views),
  [Materials](https://developer.apple.com/design/human-interface-guidelines/materials),
  [Color](https://developer.apple.com/design/human-interface-guidelines/color), and
  [Scroll views](https://developer.apple.com/design/human-interface-guidelines/scroll-views).
- WWDC25 [Explore concurrency in SwiftUI](https://developer.apple.com/videos/play/wwdc2025/266),
  [Embracing Swift concurrency](https://developer.apple.com/videos/play/wwdc2025/268), and
  [Optimize SwiftUI performance with Instruments](https://developer.apple.com/videos/play/wwdc2025/306/).
- Apple [Xcode build settings reference](https://developer.apple.com/documentation/xcode/build-settings-reference),
  [Observation.Observable()](https://developer.apple.com/documentation/observation/observable()),
  [Creating your app icon using Icon Composer](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer),
  and [App icons HIG](https://developer.apple.com/design/human-interface-guidelines/app-icons).
- Apple [Using Core Data in the background](https://developer.apple.com/documentation/coredata/using-core-data-in-the-background),
  [CKSyncEngine](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5), and
  [URLSession.AsyncBytes](https://developer.apple.com/documentation/foundation/urlsession/asyncbytes).
- XcodeGen [ProjectSpec](https://github.com/yonaskolb/XcodeGen/blob/master/Docs/ProjectSpec.md)
  for `syncedFolder` and resource build-phase syntax only.

**Verification limit:** declarations, availability, session guidance, and links were checked on
2026-12-21. Swift/UIKit compilation and physical-device motion, keyboard, glass-slider, and icon
builds still require a Mac with Xcode 26+ and real iOS 26/27 devices; they were not run in this
Linux research environment.
