# Design spec — chat, composer, model menu, voice, dictation, images & iPad

## Scope and source precedence

This is an implementation-ready UI/state specification for **Screens 1–7, 16–18, and 21** of the approved handoff. It is documentation only; this checkout contains no SwiftUI target to compile or test.

- Target: native SwiftUI, **iOS 26+**, iPhone and iPad; iOS 27 is current.
- Primary authority: `design/handoff/README.md`. Later R3/R4 decisions supersede R1/R2. Canvas HTML supplies exact board geometry, copy, and accessibility labels; rendered PNGs were used to verify hierarchy and proportions.
- Canvas dimensions are **points**: iPhone boards are 390 × 844; the iPad board is 1180 × 820. Use safe areas and adaptive layout in SwiftUI rather than absolute canvas coordinates.
- The canvas uses Inter/JetBrains Mono as stand-ins. The app uses **SF Pro / SF Mono** and Dynamic Type.
- Dark Quiet Glass is the designed appearance. Light mode is not designed: the light values below are sensible semantic fallbacks, not a second approved visual direction. Do not import B-chat's light Home Base styling.
- Liquid Glass is only for floating controls (top buttons, composer, chips, banners, menus, and the read-aloud player), never the conversation background. Use system glass (`GlassEffectContainer` / `.glassEffect`), not a hand-drawn blur.

### Required-screen cross-check

| # | README board | Rendered PNG inspected | Final treatment in this spec |
|---|---|---|---|
| 1 | `R2-home` | `r1-composer-r2-home-focused.png` | Empty chat, resume card, idle composer; use current `Chats` label. |
| 2 | `R3-focused` | `r3-focused-modelmenu-settings-models.png` | Final focused card and model chip. |
| 3 | `R3-modelmenu` | same R3 board | Final icon/two-line model menu; R2 menu is not built. |
| 4 | `A-models` | `r1-a-quiet-glass-and-b-home.png` | Still the target capabilities sheet, but remove stale Tailscale copy. |
| 5 | `R2-image` | `r2-modelmenu-image-sidebar-share.png` | Image mode and inline image; apply R3 chip icon rule. |
| 6 | `A-chat` | `r1-a-quiet-glass-and-b-home.png` | Keep message/Markdown/reasoning/Stop pattern; remove old top model chip. |
| 7 | `B-chat` | `r1-b-chat-and-c-reader.png` | **Pattern only:** dark read-aloud mini-player; no light Home Base rest. |
| 16 | `R4-dictation` | `r4-setup-found-dictation-voice.png` | Final dictation recording panel. |
| 17 | `R4-voice` | same R4 board | Final full-screen live voice. |
| 18 | `R4-msgmenu` | `r4-msgmenu-offline-partial.png` | Final long-press reply menu. |
| 21 | `R4-ipad` | `r4-ipad-r5-names-icons.png` | Final iPad split layout and always-open composer card. |

Rendered-board audit: the PNGs confirm R3's 32 pt colored tiles and two-line model rows, the focused chip's leading icon, R4's waveform/orb/reply-menu hierarchy, and the iPad 320/680 pt proportions. The PNGs use Inter as a stand-in and gray board labels; those labels and the stand-in font are not app UI. Contrast must be rechecked with SF Pro and the semantic light fallbacks.

Supplemental state references inspected: `R4-offline`, `R4-partial`, `R3-family`, `R3-join`, and the image/reasoning patterns in rejected `C-chat`. Screens 8–15, 19, and 20 are not additional deliverables here, but their rules affect the composer matrix.

### Source conflicts and required resolutions

These are deliberate normalizations, not accidental omissions:

| Canvas issue | Final rule |
|---|---|
| `R2-home` and `R2-image` say `Chats and spaces`; R3 replaces Spaces with one family library. | Use **`Chats`**. Do not route to `R2-shared` or a Spaces screen. |
| `A-models` says `Connected over Tailscale · 9 models`. | Use **`Connected · 9 models`** (dynamic count). “Tailscale” is allowed only in the setup hint. |
| `A-chat` puts a model chip in the top bar. | Do **not** build that top-bar chip. R2/R3 move model selection into the focused composer; retain A-chat's message, Markdown, reasoning, and Stop patterns. |
| `B-chat` is light Home Base with a different chat layout. | Use only its mini-player pattern, restyled in Quiet Glass dark above the composer. |
| `R2-image` has a 38 pt mode chip and no icon tile; the global handoff token is a 36 pt chip and R3 requires an icon tile. | Use a **36 pt** chip/radius 18 with a leading 26 pt icon tile. The canvas's 28 pt close glyph gets a 44 pt hit area. |
| `R3-modelmenu` data has the unrenamed Mistral primary/secondary values reversed (`name` is the raw ID and `id` is `Not renamed yet`). | For an unrenamed model, show the **raw ID as primary** and **`Not renamed yet`** as the secondary status, matching the rendered board. For a renamed model, show display name primary and raw ID secondary. |
| `R3-modelmenu` omits the mic in its example composer. | Capability rules win: show `Dictate` whenever STT is available; menu opening must not remove a supported control. |
| `R4-msgmenu` literally says `Share…`; README and the requested final grouping say `Share`. | Use **`Share`** in the final menu. |
| `R4-voice` links Transcript and End to the dictation board, while the README says Transcript returns to the chat. | Return to the chat transcript; End stops the session and returns to chat. |
| `R4-ipad` contains `Hide sidebar`, but README requires the sidebar always visible. | Use a fixed/always-visible 320 pt `NavigationSplitView` sidebar; do not render a dead hide button. If collapsing is later approved, `Hide sidebar` is the canvas label. |
| `C-chat` supplies loading/reasoning patterns but is a rejected Reader direction. | Reuse only behavior/copy patterns, restyled with Quiet Glass tokens; never import its black/serif layout. |

## 1. Design tokens

### 1.1 Color tokens

“Semantic SwiftUI name” is the recommended system color/material to use for light mode and adaptive behavior. Dark hex values are the canvas/handoff values; where a semantic color cannot exactly reproduce a dark hex, use the dark token explicitly and the semantic color as the light fallback.

| Token | Dark value | Semantic SwiftUI name / material | Sensible light fallback | Use |
|---|---|---|---|---|
| `background` | `#0E0F11` | `Color(uiColor: .systemBackground)` | `.systemBackground` | Conversation and app background. |
| `liveVoiceBackground` | `#050506` | `.systemBackground` with dark override | `.systemBackground` | Full-screen live voice only. |
| `groupedCard` | `#1C1D20` | `.secondarySystemGroupedBackground` | `.secondarySystemGroupedBackground` | Grouped cards and reasoning container. |
| `sheet` | `#18191C` | `.systemGroupedBackground` | `.systemGroupedBackground` | Full-height model sheet. |
| `sheetCard` | `#222327` | `.secondarySystemBackground` | `.secondarySystemBackground` | Cards inside sheets. |
| `raisedFill` | `#26282C` | `.tertiarySystemFill` | `.tertiarySystemFill` | User bubble, chips, raised controls. |
| `controlFill` | `rgba(255,255,255,.08)` | `.tertiarySystemFill` | `.tertiarySystemFill` | Focused attach/chip backgrounds. |
| `glassFill` | `rgba(44,46,51,.55)` | `.glassEffect` / `.regularMaterial` | `.thinMaterial` | Floating controls and composer. |
| `glassBorder` | `rgba(255,255,255,.12)` | `.glassEffect` border | `.separator` | Floating-control stroke. |
| `glassHighlight` | `rgba(255,255,255,.16)` inset top | system glass highlight | white system highlight | Inset top highlight; do not add a second blur. |
| `modelMenuFill` | `rgba(40,42,47,.88)` | `.glassEffect` / `.regularMaterial` | `.regularMaterial` | Model menu. |
| `replyMenuFill` | `rgba(44,46,51,.9)` | `.glassEffect` / `.regularMaterial` | `.regularMaterial` | Reply action menu. |
| `separator` | `#2A2C31` | `.separator` | `.separator` | Rows and code borders. |
| `textPrimary` | `#F2F2F4` | `.label` | `.label` | Primary text and white-action glyph in dark. |
| `textSecondary` | `#9A9CA3` / `#A6A8AE` | `.secondaryLabel` | `.secondaryLabel` | Secondary text/status. |
| `textTertiary` | `#7C7E86` / `#8E9097` | `.tertiaryLabel` | `.tertiaryLabel` | Placeholders, metadata, hints. |
| `textStrongMuted` | `#C7C8CD` | `.secondaryLabel` | `.secondaryLabel` | Muted headings and glyphs. |
| `primaryAction` | `#F2F2F4` | dark custom fill; light `.label` | `.label` | Send, Live voice, Connect, Stop. |
| `primaryActionGlyph` | `#0E0F11` | light `.systemBackground` | `.systemBackground` | Glyph on primary action. |
| `statusOK` | `#34C759` | `.systemGreen` | `.systemGreen` | Connected/ok dot and checks. |
| `statusWarning` | `#E8A33D` | `.systemOrange` | `.systemOrange` | Warning/amber status. |
| `recordingEnd` | `#FF453A` | `.systemRed` | `.systemRed` | Recording dot and live-voice end button. |
| `destructiveText` | `#FF6961` | `.systemRed` | `.systemRed` | Delete/destructive text. |
| `avatarOwner` | `#3A3C42` | `.tertiarySystemFill` | `.tertiarySystemFill` | Owner avatar. |
| `avatarOrange` | `#E8A33D` | `.systemOrange` | `.systemOrange` | Family avatar example. |
| `avatarBlue` | `#7AA7FF` | `.systemBlue` | `.systemBlue` | Family avatar example. |
| `codeBackground` | `#17181B` | `.secondarySystemFill` | `.secondarySystemFill` | Fenced code block. |
| `codeBorder` | `#23252A` | `.separator` | `.separator` | Code block/header divider. |
| `codeText` | `#E6E6E9` | `.label` | `.label` | Code text. |
| `inlineCodeBackground` | `#1C1D21` | `.tertiarySystemFill` | `.tertiarySystemFill` | Inline code. |
| `imageBackground` | `#1B1D22` | `.secondarySystemFill` | `.secondarySystemFill` | Inline image canvas. |
| `skeleton` | `#141416` | `.tertiarySystemFill` | `.tertiarySystemFill` | Image loading skeleton. |
| `voiceOrb` | `#E9EAEE` | `.secondarySystemFill` | `.secondarySystemFill` | Live-voice orb. |

Canvas glass also uses a 24 pt blur with 170% saturation, a 1 pt border, an inset top highlight, and a `0 10 30 rgba(0,0,0,.4)` shadow. In SwiftUI these are system-glass characteristics, not instructions to implement a custom blur. The model menu uses a 30 pt blur for reply actions and a dimmed scrim (`rgba(0,0,0,.5)` model menu; `rgba(0,0,0,.55)` plus 6 pt blur for reply actions).

One-off canvas support colors are not additional global design tokens; map them to the nearest semantic fallback and keep the dark value where exact board matching matters:

| Canvas value | Use | Semantic fallback |
|---|---|---|
| `#2C2E33` | A-models row separators | `.separator` |
| `#B6B8BE` | Capability tag text | `.secondaryLabel` |
| `#4A4C52` | Sheet grabber and inactive waveform bars | `.tertiaryLabel` / `.tertiarySystemFill` |
| `#1A1B1E` | Reply card behind the action menu | `groupedCard` |
| `#16171A` | iPad sidebar | dark custom sidebar fill; `.systemGroupedBackground` light |
| `#24262A` | iPad search/segment/row fill | `.tertiarySystemFill` |
| `#1E1F23` | iPad family row | `.secondarySystemFill` |
| `#222428` | iPad sidebar border | `.separator` |
| `#45474D` | Selected iPad filter segment | `.secondarySystemFill` |
| `#3A3A3F` | Image skeleton glyph | `.tertiaryLabel` |
| `#26272B`, `#55575D`, `#3E4045` | Keyboard mock only | Use the system keyboard; do not create app tokens for it. |

### 1.2 Model icon tile color pairs

Tile background / glyph pairs are exact dark handoff values:

| Colour | Background | Glyph |
|---|---|---|
| Gray | `#2A2C31` | `#C7C8CD` |
| Purple | `#2E2547` | `#B79CFF` |
| Blue | `#1B2A44` | `#7AA7FF` |
| Teal | `#173B36` | `#5EE0B4` |
| Green | `#22361F` | `#8FD16A` |
| Orange | `#3B2A17` | `#F0A050` |

Tile sizes/radii: **26 pt / 8 pt** in a chip (glyph 16 pt), **32 pt / 9 pt** in model lists (glyph 18 pt), and **64 pt / about 18 pt** in the editor (about 28% radius). An unrenamed model uses the gray tile and the custom default robot glyph. Light-mode tile pairs are not separately designed; use semantic tinted fills and re-check the 4.5:1 text/glyph contrast requirement.

### 1.3 Typography scale

Use Dynamic Type everywhere. The canvas point sizes are the design baseline; the SwiftUI style is the responsive mapping. Do not hard-code these sizes in production. Line-height adjustments below are layout guidance, not a substitute for Dynamic Type.

| Canvas size / weight / line-height | SwiftUI Dynamic Type mapping | Use / implementation note |
|---|---|---|
| 34 / 700 / 41 | `.largeTitle` + `.fontWeight(.bold)` | Large sheet/settings titles. |
| 30 / 600 / 36 | `.title` + `.fontWeight(.semibold)` | Empty-state greeting; README's explicit 30 → `.title` mapping. |
| 26 / 600 / 32 | `.title` + `.fontWeight(.semibold)` | Focused-composer greeting; canvas size is the board metric, while `.title` supplies the responsive system style. |
| 22 / 700 / 28 | `.title2` + `.fontWeight(.bold)` | Sheet title (`homelab`). |
| 20 / 400 / 28 | `.title3` + regular | Live-voice captions; use line spacing for the 28 pt baseline if needed. |
| 17 / 400 / 25 | `.body` | Message body; 25 pt baseline can be represented with line spacing. |
| 17 / 400 / 24 | `.body` | Composer text and iPad messages; 24 pt baseline. |
| 17 / 400 | `.body` | Text fields/placeholders. |
| 16 / 400 or 600 | `.callout` | Rows, model names, menu items. |
| 15 / 500 or 600 | `.subheadline` + weight | Model chip, secondary actions, reasoning toggle. |
| 15 / 400 | `.subheadline` | Reasoning metadata and small status text. |
| 14 / 400 or 600 | `.footnote` (nearest handoff style) | Canvas has no dedicated 14 pt Dynamic Type mapping; use weight for emphasis. |
| 13 / 400 | `.footnote` | Captions, metadata, model-menu header, code language. |
| 13 / 400 / 20, SF Mono | `.footnote` + monospaced design | Fenced code; README permits SF Mono 11–13. |
| 12 / 400 | `.caption` | Dictation helper and iPad sidebar labels. |
| 11 / 400, SF Mono | `.caption2` + monospaced design | Raw model IDs in model-menu rows. |
| 15 / 400, SF Mono | `.subheadline` + monospaced design | Inline code on the iPad board. |

### 1.4 Geometry, spacing, targets, and motion

| Element | Exact board/token geometry |
|---|---|
| iPhone top glass button | 44 × 44 pt circle, radius 22; top 58, horizontal margin 16 in the canvas. |
| iPhone content margins | 16 pt standard; 20 pt message/dictation content; 32 pt empty-state greeting. |
| Idle composer | 52 pt high, radius 26; horizontal margin 12, bottom 34; row gap 8. |
| Idle attach / primary button | 52 × 52 pt circle, radius 26. |
| Idle field | Flexible width, 52 pt high, radius 26; padding left 18, right 6; placeholder 17 pt. |
| Idle nested mic | 40 × 40 pt circle; does not count as a separate top-level row element. |
| Focused card | Radius 26; padding 12 top, 10 horizontal, 10 bottom; vertical gap 10; text padding 0 8. |
| Focused bottom row | Gap 8; attach 36 × 36/radius 18; model chip 36 high/radius 18; mic 36 × 36; primary 40 × 40/radius 20. |
| Model chip | Max width **190 pt including tile/padding/chevron**; leading 26 × 26 tile/radius 8; 15 pt medium name; tail ellipsis. |
| Mode chip | 36 pt high/radius 18 (R2-image's 38 pt board value normalized to the global token); close visual 28 pt but hit target at least 44 pt. |
| Model menu | Radius 24; padding 6 vertical; model rows min-height 54; footer rows min-height 46; tile 32/radius 9. |
| Grouped cards / sheets | Grouped card radius 16; sheet top radius 34; list rows 50–54 pt. |
| Reply menu | Width 254 pt; radius 16; rows 44 pt; 6 pt group separators. |
| Dictation panel | 64 pt high, radius 32; cancel/confirm/send 46 pt circles; waveform 36 pt high. |
| Live voice controls | Mute/pause 64 pt circles; end 72 pt circle; gaps 28 pt; bottom 56 pt. |
| Read-aloud player pattern | 52 pt high, radius 26; left/right 24, bottom 98 in the source pattern; 12 pt gap above a 52 pt composer at bottom 34. |
| iPad | Sidebar 320 pt; main message and composer column 680 pt centered; composer bottom 24; sidebar padding 32 top, 12 horizontal, 20 bottom. |
| Touch targets | **At least 44 × 44 pt** for every icon-only control. Preserve smaller canvas glyphs/visual circles where desired, but wrap them in a 44 pt hit area. |
| Motion | Idle ↔ card and voice ↔ Send use glass morphing with matched geometry. Streaming caret: 0.9 s alternate opacity .35 ↔ 1. Recording dot: 0.8 s alternate opacity 1 ↔ .35. Voice orb/ring: 1.1 s alternate scale/opacity. |
| Accessibility motion | Respect Reduce Motion: no pulsing/breathing/sheen; retain textual state. Respect Reduce Transparency and Dynamic Type. |
| Haptics | Light on send; selection on model change; success when setup connects. |

## 2. Shared SwiftUI structure and icon dictionary

### 2.1 Container hierarchy

```text
ChatScreen (NavigationStack)
└─ ZStack
   ├─ VStack
   │  ├─ TopBar (floating glass buttons; no conversation glass)
   │  ├─ MessageScroll (ScrollView; newest pinned unless user scrolled up)
   │  └─ ComposerHost (safe-area/keyboard aware)
   ├─ ReadAloudMiniPlayer (floating, above ComposerHost)
   ├─ ModelMenuPopover (anchored to the focused model chip)
   ├─ ModelCapabilitiesSheet (sheet)
   └─ LiveVoiceFullScreen (full-screen coverage)
```

The composer has two visual presentations of the same state model: an **idle pill row** and a **focused card**. On iPad, the focused/open card is always shown. Message content is never inside a glass container.

### 2.2 Common SF Symbol mapping

These are the stock SF Symbol names to use for the canvas glyphs. The handoff explicitly asks to check suggested model glyphs in the SF Symbols app on the target iOS version. “Custom” below means a real asset is still required; do not silently substitute an unrelated symbol.

| Canvas glyph | SF Symbol name | Typical canvas size / note |
|---|---|---|
| Sidebar / two horizontal lines | `line.3.horizontal` | 22 pt; closest stock glyph. If an exact two-line shape is required, create a custom `sidebar.lines` symbol. |
| New chat (square + pencil) | `square.and.pencil` | 19–20 pt. |
| Edit names and icons | `pencil` | 18 pt in the model-menu footer. |
| Voice/dictation/images sliders | `slider.horizontal.3` | 18 pt in the model-menu footer. |
| Attach / create (+) | `plus` | 22 pt idle, 20 pt focused. |
| Dictation microphone | `mic` | 20 pt; use `mic.fill` only if the filled style is deliberately chosen. |
| Live voice / audio bars | `waveform` | 20–22 pt; the dictation waveform itself is a custom animated bar view. |
| Send / send now | `arrow.up` | 20 pt. |
| Stop generating | `stop.fill` | 16 pt inside a 52 pt idle or 40 pt focused button. |
| Close / cancel / end | `xmark` | 12–26 pt depending on the control. |
| Check / current / selected | `checkmark` | 18–20 pt; model-menu current check is 18 pt. |
| Chip chevron down / up | `chevron.down` / `chevron.up` | 13 pt. |
| Row / reasoning chevron right | `chevron.right` | 14–16 pt. |
| Copy | `doc.on.doc` | 16–18 pt. |
| Select text / transcript | `text.alignleft` | 16–18 pt. |
| Read aloud (one wave) | `speaker.wave.1` | 18–20 pt; used by A-models and the reply menu. |
| Read aloud (two waves) | `speaker.wave.2` | 18–20 pt; used by the streaming quick action and B-chat pattern. |
| Regenerate | `arrow.clockwise` | 18 pt. |
| Share | `square.and.arrow.up` | 18 pt. |
| Branch into new chat | `arrow.triangle.branch` | 18 pt. |
| Delete | `trash` | 18 pt. |
| Save to Photos | `arrow.down.to.line` | 18 pt; verify the target SF Symbols version. |
| Image / photo | `photo` | 16–40 pt; image-mode chip uses 16 pt, skeleton uses 40 pt. |
| File attachment | `doc` | 20 pt in the attach menu. |
| Mute / unmute | `mic` / `mic.slash` | 24 pt live-voice control. |
| Pause / play | `pause.fill` / `play.fill` | 14–20 pt depending on player/voice control. |
| Search | `magnifyingglass` | 16 pt. |
| Settings | `gearshape` | 19 pt on iPad account row. |
| Hide sidebar (canvas-only; omitted in final always-visible layout) | `sidebar.left` | 20 pt; retain only if collapsing is later approved. |
| Offline | `moon` | 22 pt warning banner. |
| Retry countdown | `clock` | 13 pt queued-message metadata. |
| Partial-feature failure | `mic.slash` | 17 pt notice glyph. |
| Dismiss notice | `xmark` | 16 pt. |

### 2.3 Model glyph mapping

| Model icon key | SF Symbol / asset | Notes |
|---|---|---|
| `robot` (default) | **Custom SF-style robot symbol required** | No stock SF Symbol in the handoff matches the drawn robot. Create the asset; gray tile is the default for an unrenamed model. |
| `sparkle` | `sparkles` | Handoff-suggested match; verify in SF Symbols. |
| `eye` | `eye` | Handoff-suggested match. |
| `code` | `chevron.left.forwardslash.chevron.right` | Handoff-suggested match; used for Qwen3 Coder. |
| `bolt` | `bolt` | Handoff-suggested match. |
| `leaf` | `leaf` | Used for Llama 3.3 70B in the model menu. |
| `cube` | `cube` | Handoff-suggested match. |
| `mountain` | `mountain.2` | Handoff-suggested match; verify. |
| `flame` | `flame` | Handoff-suggested match. |
| `photo` | `camera` | Handoff-suggested model-photo glyph; `photo` is used for image-mode content instead. |

Status dots, avatar initials, the voice orb/rings, waveform bars, streaming caret, progress track, and skeleton sheen are custom shapes/views, not SF Symbols. The dictation helper's `✓` and `↑` are literal Unicode text glyphs, not separate SF Symbol assets.

### 2.4 VoiceOver source rule

The audited canvases contain `aria-label`, roles, `aria-pressed`, `aria-expanded`, and `aria-checked`, but **no `aria-describedby` or explicit hint attributes**. Therefore there are no source-defined VoiceOver hints to reproduce. Use the exact labels listed in each screen section; visible text labels serve as labels for menu rows. Any additional hint should be a separate accessibility decision, not presented as canvas copy.

## 3. Screen-by-screen specification

### Screen 1 — New chat (empty) — `R2-home`

**SwiftUI hierarchy:** `EmptyChatView` → `ZStack` → `VStack` { `TopBar`, centered `EmptyState`, optional `ResumeCard`, `ComposerHost` }.

**Canvas layout and copy**

- Top bar: 44 pt sidebar button at top 58, left 16. Current VoiceOver label: **`Chats`** (the R2 canvas label `Chats and spaces` is superseded). Icon: `line.3.horizontal` (or the flagged custom two-line asset for pixel exactness).
- Empty state: centered at top 300, left/right 32; vertical gap 14.
  - **`What’s on your mind?`** — 30 pt / 36 line height / semibold / tracking −0.5; `.title` mapping.
  - Status row: 14 pt, secondary color, gap 8; 8 × 8 pt green dot (radius 4).
  - Literal example: **`homelab · Qwen3 27B`**. Dynamic format: `"\(serverName) · \(chatModelDisplayName)"`.
- Optional resume area: left/right 16, bottom 120; gap 8.
  - Section label: **`Pick up where you left off`**, 13 pt tertiary, padding-left 4.
  - Glass card: radius 18, padding 12 top/bottom and 14 horizontal, gap 12.
  - Title: **`Dinners for next week`**, 15 pt medium.
  - Subtitle: **`Sam replied · Family`**, 13 pt secondary; dynamic format `"\(senderName) replied · Family"`.
  - Two overlapping 24 pt avatar circles, radius 12, 2 pt `#26282C` border, −8 pt overlap; initials `S` and `A`; orange `#E8A33D` and blue `#7AA7FF`.
- Idle composer: left/right 12, bottom 34, gap 8; 52 pt controls/radius 26.
  - Attach: 52 pt glass circle, **`Attach or create`**, `plus` 22 pt.
  - Field: flexible, 52 pt glass pill, padding left 18/right 6; placeholder **`Ask anything`**, 17 pt tertiary; nested mic is **`Dictate`**, `mic` 20 pt.
  - Solid primary: 52 pt white circle, **`Start live voice`**, `waveform` 22 pt; dark glyph `#0E0F11`.

**Behavior:** tapping the field opens the focused card (Screen 2) and raises the keyboard. The attach menu contains only supported `Create image`, `Photo`, and `File` actions. The mic opens Screen 16; the solid button opens Screen 17. The optional resume card opens the current family chat, never the superseded R2 shared-chat screen. Controls are capability-filtered; the board's all-control example is not a requirement to show every control.

### Screen 2 — Composer focused — `R3-focused`

**SwiftUI hierarchy:** `FocusedComposerCard` → `VStack` { multiline `TextEditor`/text view, `HStack` { `AttachButton`, `ModelChip`, `Spacer`, `DictateButton?`, `PrimaryButton` } } above the system keyboard.

- Top bar: same 44 pt sidebar button, top 58/left 16, label **`Chats`**.
- Greeting: top 190, left/right 32, centered; **`What’s on your mind?`**, 26 pt / 32 line height / semibold / tracking −0.4, `#C7C8CD`.
- Card: left/right 12, bottom 278 in the canvas (270 pt keyboard mock), radius 26, glass, padding 12 10 10, vertical gap 10.
- Text: padding 0 8, 17 pt / 24 line height, primary. Literal example: **`Write a systemd unit that restarts llama-server if it dies`**; it must wrap as multiline text.
- Bottom row, gap 8:
  - Attach: 36 × 36 pt circle/radius 18, `rgba(255,255,255,.08)`, `plus` 20 pt, label **`Attach or create`**.
  - Model chip: min-width 0, max width 190 pt, height 36, radius 18, `rgba(255,255,255,.08)`, gap 7, padding `0 10 0 5`, 15 pt medium. Leading 26 × 26 tile/radius 8; example orange `#3B2A17` / `#F0A050`, `chevron.left.forwardslash.chevron.right` 16 pt. Name **`Qwen3 Coder`**; trailing `chevron.down` 13 pt, `#9A9CA3`. Label **`Model: Qwen3 Coder. Change model`**; dynamic format `"Model: \(modelDisplayName). Change model"`.
  - Flexible spacer.
  - Dictate: 36 × 36 pt transparent circle, `mic` 20 pt, **`Dictate`**.
  - Send: 40 × 40 pt white circle/radius 20, `arrow.up` 20 pt, **`Send`**.
- The canvas keyboard is only a mock: 270 pt high, `#26272B`, top radius 30, keys 42 pt/radius 8. Use the system keyboard; keep the card above it.

**Behavior:** tap field → card + keyboard; tap chip → Screen 3 and keyboard goes down. A single chat model still shows the chip/name and leading tile, but hides the chevron and does not open a popover. Chip names truncate with an ellipsis within the 190 pt limit. Send appears when there is text (or an attachment, as specified in the state machine). Use a glass-morphing idle ↔ focused transition.

### Screen 3 — Model menu — `R3-modelmenu`

**SwiftUI hierarchy:** `ModelMenuPopover` → custom glass `VStack` { header, `ForEach` model rows, separator, footer rows } anchored above the composer; a dimmed scrim covers the conversation. Do not rely on stock `Menu` if it cannot render the tiles/two-line rows.

- Menu: left/right 12, bottom 166, radius 24, padding 6 vertical; `role=menu`, VoiceOver label **`Choose model`**; fill `rgba(40,42,47,.88)`/system glass.
- Header: padding 8 16 4; **`Chat models on homelab`**, 13 pt secondary.
- Model row: min-height 54, padding 6 14, gap 12; 32 × 32 tile/radius 9; name 16 pt; raw ID 11 pt SF Mono secondary `#8E9097`; row gap 1; trailing current check 18 pt white, label **`Current`**.
- Exact board rows:

| Display name / primary | Raw ID / secondary | Icon and tile | State |
|---|---|---|---|
| `Qwen3 27B` | `qwen3-27b-instruct-2507-q4_k_m` | `sparkles`; purple `#2E2547` / `#B79CFF` | Regular |
| `Qwen3 Coder` | `qwen3-coder-30b-a3b-instruct-q5_k_m` | `chevron.left.forwardslash.chevron.right`; orange `#3B2A17` / `#F0A050` | Current; semibold |
| `Gemma 3 27B` | `gemma-3-27b-it-qat-q4_0` | `eye`; teal `#173B36` / `#5EE0B4` | Regular |
| `Llama 3.3 70B` | `llama-3.3-70b-instruct-iq3_xxs` | `leaf`; green `#22361F` / `#8FD16A` | Regular |
| `mistral-small-3.2-24b-instruct-2506-q4_k_m` | `Not renamed yet` | custom `robot`; gray `#2A2C31` / `#C7C8CD` | Unrenamed normalization; see conflict table |

- Separator: 1 pt `rgba(255,255,255,.1)`, margin 4 vertical.
- Footer rows: min-height 46, 18 pt `#C7C8CD` icons; **`Edit names and icons`** (`pencil`) and **`Voice, dictation and images`** (`slider.horizontal.3`). Both are menu items with their visible text as labels.
- Composer below the menu: left/right 12, bottom 34, radius 26, glass, padding 12 10 10, gap 10. The open chip is white with dark glyph, `aria-expanded=true` equivalent, label **`Model: Qwen3 Coder`**, and `chevron.up`; Send remains **`Send`**. The literal board has no mic; apply the STT capability rule rather than treating that omission as a design decision.

**Behavior:** chip tap toggles the menu and dismisses the keyboard; selecting a row updates the model, selection haptic, chip, and dismisses the menu. Footer opens Settings › Models or the capabilities sheet. With one chat model, no chevron/menu is shown.

### Screen 4 — Voice/dictation/images models — `A-models`

**SwiftUI hierarchy:** `ModelCapabilitiesSheet` → sheet `VStack` { grabber, header, `ChatModelsSection`, `OtherCapabilitiesSection`, `ServerAndCapabilitiesRow` }.

- Sheet: top 104 to bottom, radius 34 top corners, `#18191C`, top shadow `rgba(255,255,255,.08)`, padding 8 16 0, vertical gap 16. Grabber: 36 × 5 pt, radius 3, `#4A4C52`.
- Header: title **`homelab`**, 22 pt / 28 / bold (`.title2`); status row 13 pt secondary with 7 pt green dot. Final normalized copy: **`Connected · 9 models`**, dynamic format `"Connected · \(modelCount) models"`. Close: 36 pt circle/radius 18, `#2A2C31`, `xmark` 16 pt, label **`Close`**.
- Section label: **`Chat`**, 13 pt secondary, padding-left 4. Grouped card: `#222327`, radius 16, overflow hidden; rows min-height 52, padding 8 14, gap 12, 16 pt. Separators: 1 pt `#2C2E33`, margin-left 14. Capability tags: 12 pt `#B6B8BE`, `#2A2C31`, radius 6, padding 2 6.
- Chat rows:
  - **`Qwen3 27B`** with tags **`Reasoning`**, **`Tools`**; trailing `checkmark` 20 pt white, label **`Selected`**.
  - **`Gemma 3 27B`** with tag **`Vision`**.
  - **`Llama 3.3 70B`** with trailing **`+6 more`**, 13 pt secondary.
- Section label: **`Voice and images`**. Each row has a 20 pt `#C7C8CD` icon, visible label, and 14 pt secondary trailing model/voice:

| Label | Icon | Trailing text |
|---|---|---|
| `Dictation` | `mic` | `whisper-v3-turbo` |
| `Read aloud` | `speaker.wave.1` | `kokoro · Heart` |
| `Live voice` | `waveform` | `ultravox` |
| `Images` | `photo` | `flux.1-schnell` |

  Separators after the first three rows have margin-left 46.
- Footnote: **`Only what homelab offers is listed. Anything missing here never shows up in the chat.`**, 13 pt / 18, `#8E9097`, margin 4.
- Bottom row: **`Server and capabilities`**, `#222327`, radius 16, min-height 52, trailing `chevron.right` 16 pt `#7C7E86`.

**Behavior:** sheet dismisses with Close or outside tap; chat rows select a chat model; capability rows select the corresponding modality model; the bottom row opens server/capability settings. Only capabilities that exist and answer are listed—never disabled placeholders. The sheet remains the target of the model menu's `Voice, dictation and images` item despite its round-1 origin.

### Screen 5 — Image mode — `R2-image`

**SwiftUI hierarchy:** `ImageChatView` → `ZStack` { top gradient/`TopBar`, `ScrollView` { inline `GeneratedImage`, `ImageActions` }, floating `ImageModeChip`, `FocusedComposerCard` }.

- Top bar: 44 pt sidebar and new-chat buttons at top 58, left/right 16; labels **`Chats`** (normalized) and **`New chat`**; icons `line.3.horizontal` and `square.and.pencil`. The canvas top gradient is 116 pt high, `#0E0F11` at 70% to transparent.
- Inline generated image: top 116, left/right 16; board image 358 × 196 pt, radius 20, `#1B1D22`, overflow hidden. VoiceOver label example: **`Generated image: three stacked boxes in isometric view`**; use a dynamic description such as `"Generated image: \(imageAccessibilityDescription)"` for real content.
- Image actions directly below: margin-left −6; Save and Share are 36 pt transparent circles/radius 18, `#9A9CA3`, icons 18 pt; use 44 pt hit areas.
  - **`Save to Photos`** — `arrow.down.to.line`.
  - **`Share`** — `square.and.arrow.up`.
  - Trailing metadata: **`flux.1-schnell · 6 s`**, 13 pt `#8E9097`; dynamic format `"\(imageModelID) · \(elapsedSeconds) s"`.
- Image-mode chip above card: left 12, bottom 408 in the canvas, glass; final height 36/radius 18, padding `0 6 0 12`, gap 7, 14 pt semibold. `photo` 16 pt + **`Create image`** + close visual 28 pt/radius 14 with `xmark` 12 pt. Close label **`Leave image mode`**; hit area at least 44 pt.
- Focused card: left/right 12, bottom 278, radius 26, glass, padding 12 10 10, gap 10. Text: **`Same rack, but at night with the LEDs glowing`**, 17 pt / 24.
- Bottom row: attach 36 pt **`Attach or create`**; image model chip 36 pt/radius 18, 15 pt medium, padding `0 10 0 12`, trailing `chevron.down` 13 pt. Canvas label: **`Image model: flux.1-schnell. Change`**; dynamic format `"Image model: \(imageModelDisplayName). Change"`. Apply R3's leading 26 pt icon tile (normally `photo`) even though the R2 board omits it. Primary: 40 pt white circle, **`Create image`**, `arrow.up` 20 pt. Mic is hidden in image mode.
- Use the system keyboard; the canvas's 270 pt keyboard mock is not app UI.

**Behavior:** `Create image` in the attach menu enters image mode, shows the mode chip, and switches the model chip to the image model. Leaving image mode restores the chat model and normal primary-button rules. Tapping the ready image opens the full-screen viewer (Section 5.4); Save and Share work both inline and in that viewer. Loading, skeleton, and progress states are specified in Section 5.4.

### Screen 6 — Streaming reply — `A-chat`

**SwiftUI hierarchy:** `StreamingChatView` → `ScrollView` → `MessageList` → `AssistantMessage` { `MessageActions?`, `ReasoningBlock`, `MarkdownText`, `CodeBlock`, streaming caret }; `ComposerHost` floats above the bottom gradient.

- Message content: top 40, left/right 20, vertical gap 18; 17 pt / 25 line height. A top gradient is 150 pt high (`#0E0F11` to transparent at 62%); a bottom gradient is 130 pt high (transparent to `#0E0F11` at 60%).
- Previous assistant paragraph: **`…then compact it from an elevated PowerShell once WSL is shut down.`**, `#C7C8CD`.
- Completed assistant quick actions: 36 pt transparent circles/radius 18, `#9A9CA3`, gap 2, margin-left −8; use 44 pt hit areas.
  - **`Copy`** — `doc.on.doc` 18 pt.
  - **`Read aloud`** — `speaker.wave.2` 18 pt; only when TTS is available.
  - **`Regenerate`** — `arrow.clockwise` 18 pt; only for a completed assistant reply with write access.
- User bubble: align trailing, max width 280 pt, `#26282C`, radius 22, padding 10 16, primary text. Literal copy: **`Deleting files didn’t shrink it at all. Is that normal?`**
- Assistant content vertical gap 14:
  - Reasoning toggle: **`Thought for 14s`**, 15 pt `#9A9CA3`, gap 4, trailing `chevron.right` 14 pt when collapsed. Dynamic format: `"Thought for \(seconds)s"`.
  - Paragraph: **`Yes. A WSL2 distro lives in an ext4.vhdx that grows on demand but never gives space back on its own. Deleting files frees blocks inside Linux, not on Windows.`** (`ext4.vhdx` is bold/semibold).
  - Paragraph: **`Two fixes, from easiest:`**.
  - Code block: radius 14, `#17181B`, 1 pt `#23252A` border. Header padding 6 6 6 14, bottom divider 1 pt; language **`bash`**, 13 pt secondary; copy button visual 32 pt with `doc.on.doc` 16 pt and label **`Copy code`** (44 pt hit area). Code: SF Mono 13 pt / 20 line height, `#E6E6E9`, padding 12 14. Literal code:

```bash
sudo fstrim -av
wsl --manage Ubuntu --set-sparse true
```

  - Final streamed paragraph: **`With sparse mode on, Windows reclaims trimmed space automatically, so you won’t need diskpart`** followed by a 9 × 9 pt white circular caret, margin-left 6. Caret pulses 0.9 s alternate opacity .35 ↔ 1; Reduce Motion removes the pulse and leaves the text state visible.
- **Do not import the old top-bar model chip.** Use the current top bar (`Chats` 44 pt and `New chat` 44 pt, labels exactly as in Screen 5) and put model selection in the composer. The canvas's old top chip label `Model: Qwen3 27B. Change model` is retained only as a historical reference.
- Streaming composer: idle left/right 12/bottom 34, gap 8; attach 52 pt **`Attach or create`**; field 52 pt with placeholder **`Ask anything`** and input label **`Message`**; nested mic 40 pt **`Dictate`**; solid 52 pt white circle **`Stop generating`**, `stop.fill` 16 pt. In a focused card, the same Stop primary is 40 pt and the normal chip/attach/mic rules remain.

**Behavior:** while any chat/image request streams, Stop has priority over Live Voice, Send, and Create image. Keep newest content pinned above the composer unless the user has scrolled up; then show a **Jump to latest** button (implementation copy from the README behavior rule). Stop cancels the active request and restores the appropriate Send/Live Voice/hidden primary state.

### Screen 7 — Read aloud — `B-chat` pattern only

Do not build B-chat's light conversation, top bar, white message card, blue bubbles, or 54 pt composer. Use only the floating mini-player behavior, restyled with Quiet Glass dark tokens above the composer.

**Dark SwiftUI hierarchy:** `ReadAloudMiniPlayer` → glass `HStack` { `PlayPauseButton`, `VStack` { label/time row, progress track }, `StopButton` }.

- Source pattern geometry: left/right 24, bottom 98, height 52, radius 26, padding 0 6, gap 10. This leaves a 12 pt gap above a 52 pt composer at bottom 34. On iPad, center the player over the 680 pt composer column.
- Play/pause: source 40 pt circle; dark restyle uses the primary-action fill/glyph (white/dark in Quiet Glass), `pause.fill` while playing or `play.fill` while paused; use a 44 pt hit area. Source label while playing: **`Pause`**.
- Text/progress: label **`Reading aloud`**, 13 pt semibold; time **`0:42 / 1:30`**, 13 pt secondary; dynamic format `"\(currentTime) / \(duration)"` with `m:ss` values. Track: 4 pt high/radius 2, dark separator `#2A2C31`; fill 47% in the example, primary action color. Use a paused label **`Paused`** and `play.fill` when paused (implementation state copy; the canvas only draws playing).
- Stop: source 36 pt transparent circle, `xmark` 16 pt; dark secondary glyph with 44 pt hit area. Label **`Stop reading`**.
- The per-message active listen button uses label **`Reading aloud`** and pressed=true, with `speaker.wave.2`; inactive label is **`Read aloud`**. The old B-chat labels `Edit and branch`, `Back to chats`, and `More` are not part of the final pattern.

**Behavior:** Read aloud starts/resumes without covering the conversation; play/pause updates the same player; Stop reading stops audio and dismisses it. The player is glass because it floats, not because the conversation is glass. Stop playback immediately when live voice begins or the user starts talking, as required by the live-voice rules.

### Screen 16 — Dictation — `R4-dictation`

**SwiftUI hierarchy:** `DictationView` → existing `MessageScroll` + `TopBar` + bottom `VStack` { recording status, `DictationPanel`, helper text }. The dictation panel replaces the normal composer while recording.

- Existing conversation: top 120, left/right 20, gap 14, 17 pt / 25.
  - User bubble: trailing, max 280, `#26282C`, radius 22, padding 10 16; **`Which whisper model should I keep loaded?`**
  - Assistant paragraph: **`Keep large-v3-turbo. On the 5090 it transcribes a 30-second clip in well under a second, and it’s close enough to large-v3 for dictation.`** (`large-v3-turbo` semibold).
  - Secondary paragraph: **`If VRAM gets tight when the 70B is loaded, drop to distil-large-v3.`**, `#C7C8CD`.
- Top bar: 44 pt `Chats` and `New chat` buttons at top 58, left/right 16; icons `line.3.horizontal` and `square.and.pencil`.
- Bottom container: left/right 12, bottom 34, vertical gap 10.
- Status row: centered, gap 8, 13 pt `#9A9CA3`; 8 × 8 pt red recording dot/radius 4, pulse 0.8 s alternate opacity 1 ↔ .35; exact label **`Listening · Whisper Turbo`**. Dynamic format: `"Listening · \(sttModelDisplayName)"`.
- Dictation panel: glass `role=group`, label **`Dictation`**, height 64, radius 32, padding 0 8, gap 8.
  - Cancel: 46 pt circle/radius 23, `rgba(255,255,255,.08)`, `xmark` 18 pt, label **`Cancel dictation`**.
  - Waveform: flexible, min-width 0, height 36, gap 3, overflow hidden; 30 bars, each 3 pt wide/radius 2. Heights in order: `6,10,18,26,14,8,20,30,22,12,6,16,28,34,24,14,10,18,12,6,4,4,4,4,4,4,4,4,4,4`; first 20 are `#F2F2F4`, remaining 10 `#4A4C52`. The waveform is `aria-hidden`; do not expose 30 separate VoiceOver elements.
  - Timer: **`0:07`**, 15 pt, tabular numerals, `#C7C8CD`; dynamic `m:ss` format.
  - Insert/edit: 46 pt circle/radius 23, raised fill, `checkmark` 20 pt, label **`Stop and put the words in the message box`**.
  - Send now: 46 pt white circle/radius 23, dark `arrow.up` 20 pt, label **`Stop and send`**.
- Helper: centered, 12 pt `#7C7E86`; exact string **`✓ to edit the text first · ↑ to send it now`**.

**Behavior:** Cancel discards the recording and restores the composer. Insert/edit stops recording, shows **`Transcribing…`** in the field, then inserts the transcript and focuses the field for editing. Send now stops recording, shows the same transcription state, then sends automatically. The endpoint is not streaming; prevent duplicate transcription requests and do not show a dead primary button during transcription. Reduce Motion removes the recording-dot pulse but keeps `Listening · …` visible.

### Screen 17 — Live voice — `R4-voice`

**SwiftUI hierarchy:** `LiveVoiceFullScreen` → `ZStack` { top model pill + `TranscriptButton`, centered `VoiceOrb`, `VStack` { status, captions, interrupt hint }, bottom `HStack` { mute, end, pause } }.

- Full-screen background: `#050506`; primary text `#F2F2F4`.
- Top bar at top 58, left/right 16:
  - Model pill: glass, height 40/radius 20, padding `0 14 0 6`, gap 8, 15 pt semibold. Leading 28 × 28 tile/radius 8, teal `#173B36` / `#5EE0B4`, `waveform` 16 pt; text **`Ultravox`**.
  - Transcript pill: glass, height 40/radius 20, padding 0 14, gap 6, 15 pt medium; `text.alignleft` 16 pt + **`Transcript`**; label **`Show transcript`**.
- Orb container: top 170, centered, 280 × 280 pt. Outer ring: inset 0, radius 140, `rgba(255,255,255,.045)`; inner ring: inset 30, radius 110, `rgba(255,255,255,.07)`; orb: 160 × 160/radius 80, `#E9EAEE`, with shadows `inset 0 -18 40 rgba(0,0,0,.18)` and `0 0 60 rgba(255,255,255,.18)`. Orb and rings are accessibility-hidden decorative views. Orb breathes scale 1 ↔ 1.06; rings scale .96 ↔ 1.04 and opacity 1 ↔ .6 over 1.1 s alternate. Reduce Motion disables both.
- Status/caption block: top 480, left/right 28, centered, gap 12.
  - Status: `role=status`, 15 pt semibold primary; exact states **`Listening`**, **`Thinking`**, **`Speaking`** (the board shows `Speaking`). Announce state changes as status, not as a new button label.
  - Live caption: 20 pt / 28, `#C7C8CD`; literal example **`Keep large-v3-turbo loaded. On the 5090 you won’t notice the wait, and it’s accurate enough for dictation…`**.
  - Hint: 13 pt `#7C7E86`; exact string **`Just start talking to interrupt`**.
- Controls: centered, bottom 56, gap 28.
  - Mute: 64 pt glass circle/radius 32, `mic` 24 pt, label **`Mute microphone`**. When muted, use `mic.slash` and the implementation label **`Unmute microphone`**.
  - End: 72 pt circle/radius 36, `#FF453A`, white `xmark` 26 pt, label **`End live voice`**.
  - Pause: 64 pt glass circle/radius 32, `pause.fill` 20 pt, label **`Pause`**. When paused, use `play.fill` and implementation label **`Resume`**.

**Behavior:** the idle solid Live Voice button morphs into this full-screen view. Status and captions follow the realtime session. Starting to talk stops playback immediately and switches to Listening; Transcript returns to the chat transcript (not to the dictation screen); End stops the session and returns to chat. Mute and Pause are independent controls. No normal composer is visible in this full-screen state.

### Screen 18 — Long-press a reply — `R4-msgmenu`

**SwiftUI hierarchy:** `ReplyActionsMenu` → dimmed/blurred scrim + anchored custom glass menu; trigger is a long press on an assistant reply. Use a custom menu if stock `Menu` cannot preserve the groups/icons.

- Reply card behind menu: top 120, left/right 16, `#1A1B1E`, radius 22, padding 16, gap 10, shadow `0 20 50 rgba(0,0,0,.6)`. Text: **`Keep large-v3-turbo. On the 5090 it transcribes a 30-second clip in well under a second, and it’s close enough to large-v3 for dictation.`**, 17 pt / 25; `large-v3-turbo` semibold.
- Metadata: 18 × 18 tile/radius 5, purple `#2E2547` / `#B79CFF`, `sparkles` 12 pt; **`Qwen3 27B · 2:41 PM`**, 13 pt `#8E9097`; dynamic format `"\(modelDisplayName) · \(time)"`.
- Scrim: `rgba(0,0,0,.55)` plus 6 pt blur.
- Menu: `role=menu`, label **`Reply actions`**; top 302, left 16, width 254, radius 16, overflow hidden, `rgba(44,46,51,.9)`/system glass, 30 pt blur, shadow `0 20 50 rgba(0,0,0,.5)`. Rows: 44 pt high, padding 0 16, 16 pt, trailing icon; 1 pt `rgba(255,255,255,.08)` separators; 6 pt dark group gaps after Share and Branch.

| Group | Exact final action | Icon |
|---|---|---|
| 1 | `Copy` | `doc.on.doc` 18 pt |
| 1 | `Select text` | `text.alignleft` 18 pt |
| 1 | `Read aloud` | `speaker.wave.1` 18 pt |
| 1 | `Share` (canvas literal: `Share…`) | `square.and.arrow.up` 18 pt |
| 2 | `Regenerate` | `arrow.clockwise` 18 pt |
| 2 | `Try another model ›` (visible text `Try another model` + `chevron.right` 16 pt) | `chevron.right` |
| 2 | `Branch into new chat` | `arrow.triangle.branch` 18 pt |
| 3 | `Delete` — `#FF6961` | `trash` 18 pt |

Each row is a menu item whose visible text is its VoiceOver label. The canvas has no separate per-row `aria-label` or hints.

**Behavior and filtering:** Copy, Select text, and Share remain available for readable messages. Read aloud requires an available TTS model/audio. Regenerate, Try another model, Branch, and Delete require the appropriate write permission and a non-streaming, actionable message; Try another model additionally requires more than one chat model. In a read-only shared family chat, show only Copy, Select text, Share (and Read aloud only when audio is available); hide mutation actions rather than showing dead buttons. Delete uses a destructive confirmation before removing the message. The old B-chat `Edit and branch` action is replaced by `Branch into new chat`.

### Screen 21 — iPad landscape — `R4-ipad`

**SwiftUI hierarchy:** `NavigationSplitView` { fixed 320 pt `Sidebar`, main `VStack` { `TopBar`, centered 680 pt `MessageColumn`, centered 680 pt open `ComposerCard` } }. The sidebar remains visible; the composer card is always open, including when empty.

**Sidebar (canvas 1180 × 820 board):**

- Navigation: width 320, `#16171A`, padding 32 top / 12 horizontal / 20 bottom, right border 1 pt `#222428`; VoiceOver navigation label **`Chats`**.
- Search/new-chat row: search field height 38/radius 19, `#24262A`, padding 0 12, gap 8; `magnifyingglass` 16 pt; placeholder **`Search`**, 15 pt; input label **`Search chats`**. New chat is a 38 pt visual circle/radius 19 with 44 pt hit area, label **`New chat`**, `square.and.pencil` 17 pt.
- Family row: margin-top 12, min-height 50, `#1E1F23`, radius 10; overlapping D/S/A avatars; **`Family library`**, 14 pt semibold; **`Everyone sees every chat`**, 12 pt secondary.
- Filter radiogroup: label **`Show chats from`**; container gap 2, padding 2, radius 10, `#24262A`; segments height 28/radius 8, 13 pt semibold: **`Everyone`** (selected; `#45474D` background), **`Mine`**, **`Images`**.
- Day labels: **`Today`**, **`Yesterday`**, 12 pt `#8E9097`, padding 0 10, margin 12 top/2 bottom. Chat rows min-height 40, padding 0 10, gap 10, radius 10, 15 pt; avatar 20 pt; titles truncate.
- Exact sample chat titles: `Systemd unit for llama-server`, `Dinners for next week`, `Science fair volcano ideas`, `Rack diagram for the blog` under Today; `Spanish practice, ordering food`, `Which whisper model to keep loaded`, `WSL2 disk keeps growing` under Yesterday. Route these to current family chats, not R2-shared.
- Account footer: top border 1 pt `#26282C`, padding 12 10 0; 28 pt owner avatar `D`; **`David`**, 14 pt medium; status **`homelab · 10 models`**, 12 pt secondary with green dot; Settings button visual 34 pt with 44 pt hit area, label **`Settings`**, `gearshape` 19 pt.

**Main column and top bar:**

- Top bar: top 24, left/right 20; centered title **`Systemd unit for llama-server`**, 16 pt semibold; New chat 44 pt glass circle, label **`New chat`**. The canvas's `Hide sidebar` button (`sidebar.left`, label **`Hide sidebar`**) is intentionally omitted because the README requires an always-visible sidebar. The canvas top gradient is 90 pt high; the bottom gradient is 150 pt high.
- Message column: top 92, width 680, centered, gap 16, 17 pt / 25. User bubble: trailing, max width 460, `#26282C`, radius 22, padding 10 16; **`Write a systemd unit that restarts llama-server if it dies`**.
- Inline text/code: **`Save this as /etc/systemd/system/llama-server.service:`**; inline code uses SF Mono 15 pt, `#1C1D21`, radius 6, padding 1 6. Code block uses the Section 5.3 header/copy/horizontal-scroll rules; language **`ini`**, header padding 4 6 4 14.
- Exact code sample:

```ini
[Unit]
Description=llama.cpp server
After=network-online.target

[Service]
ExecStart=/usr/local/bin/llama-server -m /models/qwen3-coder.gguf --port 8080
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
```

- Following paragraph: **`Then run systemctl enable --now llama-server. If it crashes, systemd starts it again after five seconds.`** (`systemctl enable --now llama-server` is inline code).
- Composer: bottom 24, centered width 680, radius 26, glass, padding 12 10 10, vertical gap 10. Placeholder **`Reply`**, 17 pt / 24 tertiary. Bottom row: attach 36 pt **`Attach or create`**; model chip 36 pt/max 190 with leading 26 pt orange tile and **`Qwen3 Coder`**, label **`Model: Qwen3 Coder. Change model`**; Dictate 36 pt **`Dictate`**; empty-field solid primary 40 pt **`Start live voice`**, `waveform` 20 pt. With text, that primary morphs to **`Send`**; while streaming it is **`Stop generating`**.

**Behavior:** use the iPad split view rather than the iPhone drawer. Sidebar selection changes the current chat without closing the sidebar. The open composer remains visible above the bottom safe area; message/code columns remain centered at 680 pt. Copy code, model selection, dictation, and live voice behave exactly as on iPhone.

## 4. Adaptive composer state machine

### 4.1 Inputs, states, and precedence

Capability profiles are cumulative from chat baseline. `+images` means image **generation** (`POST /v1/images/generations`); `+vision` means photo/file attachments for a vision-capable chat model. `all` means STT, image generation, vision, realtime, and the optional read-aloud/TTS capability. Read aloud is independent of the composer and is hidden whenever TTS is unavailable. Capability booleans come from `/model/info` when supplied, ID heuristics otherwise (`whisper*` → STT, `kokoro*`/`tts*` → read aloud, `flux*`/`sd*` → images, `*embed*` → Hidden), and user overrides; endpoint failure can hide a control without changing the stored model metadata.

Endpoint mapping for the state model: chat/vision `POST /v1/chat/completions` (SSE); dictation `POST /v1/audio/transcriptions`; read aloud `POST /v1/audio/speech`; live voice `/v1/realtime` (WebSocket); images `POST /v1/images/generations`. Model discovery is `GET /v1/models`, with optional `GET /model/info`.

`idle` means unfocused and empty; typing focuses the card. Interaction states are mutually exclusive in the matrix. When events overlap, apply this precedence:

1. `readOnlyFamilyMember` — a shared chat with Only read permission; private chats owned by the participant are not included.
2. `offline` — the server is unreachable; an already-active request may still be cancellable.
3. `dictating` / `transcribing` — the dictation panel or short transcription state owns the composer.
4. `streaming` — Stop overrides every other primary action.
5. `imageMode` — generation mode owns the model chip and primary action.
6. `withAttachments` — a focused card with an attachment tray; it modifies the focused states.
7. `focusedWithText` / `focusedEmpty` / `idle`.

**Legend for the matrices:** `field` means the 52 pt idle pill or the multiline text area in the focused card; `chip` means the 36 pt model chip with its leading icon tile; `+` means attach/create; `mic` means dictation; `P` means the solid primary button. `I`/`F` chrome means the corresponding idle/focused chrome from the rows above, with only the primary changed. `—` means hidden, never a disabled dead control. `n/a` means that state cannot be entered with that capability profile.

**Composer board copy audit.** `Composer.dc.html` labels its columns `Empty field` / `Typing` and its rows `1 · Text only`, `2 · Text + dictation`, `3 · + Image generation`, `4 · Text + live voice`, `5 · Everything on`. `R2-composer.dc.html` instead uses `Idle` / `Tapped, typing` and `1 · Text only`, `2 · + Dictation`, `3 · + Images`, `4 · + Live voice`, `5 · Everything on`. Their explanatory copy is design documentation, not strings to render in the app. In particular, the boards' sample field values (`How do I rotate Tailscale k`, `How do I rotate Tailscale keys`, `Isometric rack`, and `Isometric rack, LEDs glowing`) are dynamic demo content, not product labels; do not hard-code them or introduce “Tailscale” as UI chrome. The final state rules above and below supersede the older v1 image-chip treatment.

### 4.2 Truth table A — idle, focused, streaming, image mode

| Capability profile | `idle` | `focusedEmpty` | `focusedWithText` | `streaming` | `imageMode` |
|---|---|---|---|---|---|
| `chatOnly` | `field`; `P=—` | Card with empty field + `chip`; `P=—` | Card with text + `chip`; `P=Send` | `I`/`F` chrome; `P=Stop` (52/40) | `n/a` |
| `+stt` | `field` with nested `mic`; `P=—` | Card + `chip` + `mic`; `P=—` | Card + `chip` + `mic`; `P=Send` | `I`/`F` chrome + `mic`; `P=Stop` | `n/a` |
| `+images` | `+` + `field`; `P=—` | Card + `chip` + `+`; `P=—` | Card + `chip` + `+`; `P=Send` | `I`/`F` chrome + `+`; `P=Stop` | Mode chip **`Create image ×`** above card; `chip` switches to image model; mic hidden; `P=Create image` with prompt, otherwise `—`; generating uses `Stop` |
| `+vision` | `+` + `field`; `P=—` | Card + `chip` + `+`; `P=—` | Card + `chip` + `+`; `P=Send` | `I`/`F` chrome + `+`; `P=Stop` | `n/a` (vision alone cannot generate images) |
| `+realtime` | `field`; `P=Live Voice` | Card + `chip`; `P=Live Voice` | Card + `chip`; `P=Send` | `I`/`F` chrome; `P=Stop` | `n/a` |
| `all` | `+` + `field` with nested `mic`; `P=Live Voice` | Card + `chip` + `+` + `mic`; `P=Live Voice` | Card + `chip` + `+` + `mic`; `P=Send` | `I`/`F` chrome + `+` + `mic`; `P=Stop` | Mode chip **`Create image ×`**; image-model `chip`; `+` remains; mic hidden; `P=Create image` with prompt, otherwise `—`; generating uses `Stop` |

### 4.3 Truth table B — dictation, transcription, offline, read-only, attachments

| Capability profile | `dictating` | `transcribing` | `offline` | `readOnlyFamilyMember` | `withAttachments` |
|---|---|---|---|---|---|
| `chatOnly` | `n/a` | `n/a` | Queue; `field` only; `P=—` | Composer hidden; no composer controls | `n/a` |
| `+stt` | Screen 16 panel replaces composer: cancel, waveform/timer, insert/edit, send now | Field shows **`Transcribing…`**; `P=—` until complete; then insert/edit or auto-send | Queue; `field` only, mic hidden; `P=—` | Composer hidden; no composer controls | `n/a` |
| `+images` | `n/a` | `n/a` | Queue; `field` + `+`; image mode hidden; `P=—` | Composer hidden; no composer controls | `n/a` for photo/file attachments; generation has no attachment tray |
| `+vision` | `n/a` | `n/a` | Queue; `field` + `+`; `P=—` | Composer hidden; no composer controls | Focused card with attachment tray + `chip` + `+`; `P=Send` when text or an attachment exists; `Stop` if streaming |
| `+realtime` | `n/a` | `n/a` | Queue; `field` only, Live Voice hidden; `P=—` | Composer hidden; no composer controls | `n/a` |
| `all` | Screen 16 panel replaces composer: cancel, waveform/timer, insert/edit, send now | Field shows **`Transcribing…`**; `P=—` until complete; then insert/edit or auto-send | Queue; `field` + `+`; mic, Live Voice, and image mode hidden; `P=—` | Composer hidden; no composer controls | Focused card with attachment tray + `chip` + `+` + `mic`; `P=Send` when text or an attachment exists; `Stop` if streaming |

### 4.4 Primary-button transition rules

| Situation | Primary button | Size / icon / VoiceOver label |
|---|---|---|
| Idle, empty, no realtime capability | Hidden | — |
| Idle or focused empty with realtime | **Live voice** | 52 pt idle / 40 pt focused; `waveform`; **`Start live voice`** |
| Focused with text, or attachments with no text | **Send** | 40 pt focused; `arrow.up`; **`Send`** |
| Any active chat/image stream | **Stop** | 52 pt idle / 40 pt focused; `stop.fill`; **`Stop generating`** |
| Image mode with a nonempty prompt | **Create image** | 40 pt focused; `arrow.up`; **`Create image`** |
| Image generation in progress | **Stop** | Same Stop rule; do not show Create image simultaneously |
| Transcribing | Hidden | Field/status shows **`Transcribing…`** |
| Offline or read-only | Hidden for new messages | Existing active request may retain Stop so it can be cancelled |

The Live voice ↔ Send morph is driven by whether the field has sendable content: nonempty text, or at least one attachment. In ordinary chat, text alone enables Send. Image mode uses its own prompt rule and never falls back to Live voice while that mode is active. Stop always wins while a request is active.

### 4.5 Row composition and chip rules

- **Idle row maximum: three top-level elements.** They are optional `+`, the field (with nested mic), and optional solid primary. The model chip is not in the idle row. If `+` or primary is absent, the field expands; never add a fourth control to make a capability visible.
- **Focused row:** optional `+` + model `chip` + optional `mic` + one solid primary. The focused card may therefore contain four top-level controls; the three-element limit applies only to idle.
- **Single chat model:** the focused chip still shows the display name and leading icon tile, but has no chevron and no popover. Its label is `Model: \(modelDisplayName)` rather than `Model: \(modelDisplayName). Change model`; it is not a dead button.
- **Chip truncation:** maximum about/exact board width 190 pt, including the 26 pt leading tile, padding, name, and optional chevron. Truncate the name with a tail ellipsis; never truncate away the tile. Raw IDs in menu rows truncate independently.
- **Attach menu filtering:** `Create image` only with image generation; `Photo` and `File` only with vision/attachment support. `all` shows all three. No unsupported or disabled menu items.
- **Attachments:** show a focused-card tray above the text with thumbnails (52 × 52 pt, radius 12) and an `xmark` remove control with a 44 pt hit area. An attachment counts as sendable content. The canvas does not draw this tray; its geometry is an implementation specification derived from the requested `withAttachments` state.
- **Image mode:** show **`Create image ×`** above the card, switch the chip to the image model with its icon tile, hide mic, and use Create image/Stop as the primary. Leaving the mode restores the chat model and ordinary rules.
- **Offline:** keep the text field editable and queue messages. Use placeholder **`Write now, it’ll send later`** and queued-message metadata **`Sends when homelab is back`**. Hide mic, Live Voice, and image mode; retain `+` only for a supported local attachment flow. The R4-offline canvas's `Attach` label is normalized to **`Attach or create`** when the full menu is available. The glass status banner is at top 114, left/right 16, radius 20, padding 10 8 10 14, gap 12; it contains `moon` 22 pt, **`homelab isn’t answering`**, **`Retrying in 8 s`** (dynamic `"Retrying in \(seconds) s"`), and **`Retry`**.
- **Partial feature failure is different from offline:** hide only the failed feature and show a one-time dismissible notice. The R4-partial example is **`Dictation isn’t responding`** + **`The mic is hidden until it’s back. Chat works as normal.`** with `mic.slash` and **`Dismiss`**; chat and other available controls continue normally.
- **Read-only shared chat:** hide the composer rather than displaying disabled controls. Messages remain readable; mutation actions are filtered as described in Screen 18. No read-only chat composer board was supplied; hiding the composer is the implementation rule that avoids a dead/disabled composer.

## 5. Message actions, reasoning, Markdown, images, and read aloud

### 5.1 Message action model

A long press on an assistant reply opens Screen 18's grouped menu. The quick-action row on a completed assistant message is a shortcut for the most common actions (`Copy`, `Read aloud`, `Regenerate`), not a replacement for the full menu. Capability and permission filtering is part of the action model:

| Action | Availability / result |
|---|---|
| `Copy` | Always for readable message text; copies plain text to `UIPasteboard.general`. |
| `Select text` | Always for readable message text; enters the text-selection interaction rather than copying automatically. |
| `Read aloud` | Only with an available TTS model/endpoint and audio; starts the mini-player. Active state is `Reading aloud`, pressed=true. |
| `Share` | Always for readable message text; opens the system activity sheet. The final label is `Share`, not the canvas's `Share…`. |
| `Regenerate` | Completed assistant reply, write permission, online, not already streaming; starts a new request. |
| `Try another model ›` | More than one chat model, write permission, online; opens model selection for the retry/branch flow. Hidden for a single chat model. |
| `Branch into new chat` | Write permission or an explicitly supported private-chat flow; creates a new chat from the message context. Hidden in a read-only shared chat unless that private flow is explicitly enabled. |
| `Delete` | Write/owner permission, not streaming; destructive confirmation, then deletes. Use `#FF6961` and `trash`. |

The menu's visual grouping is **Copy / Select text / Read aloud / Share**, then **Regenerate / Try another model / Branch into new chat**, then **Delete**. Group gaps are 6 pt; rows remain 44 pt high. Long press should not select or copy text implicitly; the explicit Select text action owns that interaction.

### 5.2 Reasoning / thinking block

Reasoning is a collapsible block inside an assistant message, above the final Markdown answer.

| State | Label and affordance | Body / behavior |
|---|---|---|
| Collapsed, complete | **`Thought for 14s`** (dynamic `"Thought for \(seconds)s"`), 15 pt secondary, `chevron.right` 14 pt | Only the toggle is visible. Tap expands. |
| Expanded, complete | Same label, `chevron.up` (the expanded C-chat disclosure pattern) | Reasoning text in a `#1C1D20` card, radius 16, padding 12 14; 15 pt / 20 secondary text. Tap collapses. |
| Live streaming | **`Thinking · 9s`** (dynamic `"Thinking · \(seconds)s"`), with the current expanded/collapsed chevron | Reasoning body streams when expanded; show a streaming caret/status. When complete, change to **`Thought for \(seconds)s`**. If collapsed, retain the textual live status and do not animate under Reduce Motion. |

`Thought for 14s` is the final A-chat copy. `Thinking · 9s` is the only live-reasoning copy pattern in the audited source (`C-chat`); it is retained as behavior copy but restyled in Quiet Glass, not Reader. The reasoning toggle's accessible name is its visible label; expose expanded/collapsed state through the button's accessibility value/traits.

### 5.3 Markdown and code blocks

- Message body uses `.body` (17 pt / 25 pt canvas baseline), with semibold for bold Markdown. Inline code uses SF Mono, approximately 13–15 pt depending on the board, `#1C1D21` background, radius 6, padding 1 6. Use system tint for links and verify contrast in both appearances.
- Fenced code container: radius 14, `#17181B`, 1 pt `#23252A` border, overflow hidden. Header has the language label (`bash`, `ini`, etc.) at 13 pt secondary and a copy button. iPhone header padding is 6 6 6 14; iPad uses 4 6 4 14. The copy glyph is `doc.on.doc` 16 pt inside a visual 32 pt button with a 44 pt hit area; label **`Copy code`**.
- Code text is SF Mono 13 pt / 20 line height, `#E6E6E9`, padding 12 14. Use a horizontal `ScrollView` for long lines; **do not wrap code** merely because the old canvas uses `pre-wrap`. The requested horizontal-scroll behavior takes precedence.
- Copy confirmation: after copying, replace the header action with visible **`Copied`** and `checkmark` (implementation confirmation copy; no canvas string was supplied). Restore `Copy code` after 1.5 seconds. Keep the language label visible and announce the confirmation through VoiceOver.
- The code sample and exact language labels are in Screens 6 and 21. Do not put code inside a glass conversation container.

### 5.4 Image bubble, loading, viewer, Save, and Share

**Loading state**

- Use a full-width skeleton with height 200 pt and radius 20, `#141416`; a subtle sheen uses `rgba(255,255,255,.06)` over 1.6 s linear. Center a 40 pt `photo` glyph in `#3A3A3F`; label **`Image being created`** (the accessibility pattern from `C-chat`, restyled dark).
- Below the skeleton, use 13 pt secondary metadata: **`Creating with flux.1-schnell`** and **`step 3 of 4`**. Dynamic formats are `"Creating with \(imageModelID)"` and `"step \(currentStep) of \(totalSteps)"`.
- Reduce Motion removes the sheen and leaves a static skeleton plus the textual progress labels.

**Ready inline state**

- Optional image prompt bubble (the `C-chat` pattern, restyled dark): trailing, max 280 pt like the current user bubble, `raisedFill`, radius 22, padding 10 16. Use a small **`Image`** label (12 pt semibold teal, `photo` 13 pt) above 17 pt / 24 prompt text. The pattern's example is **`Isometric homelab rack: eGPU box, NAS, mini PC. Soft studio light.`**; it is demo content, not a required hard-coded string.
- Use the Screen 5 image treatment: 358 × 196 pt board ratio, radius 20, `#1B1D22`; content mode should preserve the image rather than crop important content. The image is tappable and has a dynamic generated-image accessibility description.
- Save and Share actions sit below the image: **`Save to Photos`** (`arrow.down.to.line`) and **`Share`** (`square.and.arrow.up`), with metadata **`flux.1-schnell · 6 s`** in the example.
- Save uses the Photos library (`UIImageWriteToSavedPhotosAlbum` or the appropriate Photos API) and handles permission failure visibly. Share uses `UIActivityViewController`. Do not save or share while the image is still loading.

**Full-screen viewer (implementation state required by the brief)**

- Present a full-screen image viewer with the image `.fit` on the dark background, a Close `xmark` button labeled **`Close`**, and the same **`Save to Photos`** / **`Share`** actions. The canvas does not specify viewer geometry; use safe-area insets and keep controls floating rather than placing glass over the image itself.
- Tapping the inline image opens the viewer; Close dismisses it. Save and Share remain available in both locations.

### 5.5 Read-aloud mini-player state

| Player state | Label / primary control | Progress and dismissal |
|---|---|---|
| Playing | **`Reading aloud`**; `pause.fill`, label **`Pause`** | `"\(currentTime) / \(duration)"`; example `0:42 / 1:30`; **`Stop reading`** dismisses. |
| Paused | **`Paused`** (implementation copy); `play.fill`, label **`Play`** | Preserve position; **`Stop reading`** dismisses. |
| Stopped | No floating player | Per-message **`Read aloud`** is available again when TTS is available. |

The player is a 52 pt glass pill above the composer with a 12 pt gap, using the dark tokens in Screen 7. It never replaces the message list or hijacks the screen. Starting live voice or speaking interrupt stops the read-aloud playback immediately.

## 6. Implementation verification checklist

Before considering the UI complete, test the following on a real device/simulator with the target iOS version:

- Every required screen number maps to the board in the cross-check table; R2/R1 superseded layouts are not accidentally reused.
- Dynamic Type at largest accessibility sizes, light/dark appearance, Reduce Transparency, Reduce Motion, and VoiceOver labels for every icon-only control.
- All six capability profiles against all ten interaction states, including single-model chip behavior, attachment sending, offline queuing, and read-only shared chats.
- Keyboard avoidance, streaming scroll pinning/jump-to-latest, Stop cancellation, dictation insert-versus-send-now, and live-voice interruption.
- Reasoning expansion/stream completion, Markdown/code horizontal scrolling, Copy code → Copied, image skeleton → inline image → full-screen viewer → Save/Share, and read-aloud play/pause/stop.
- iPad 320 pt sidebar + centered 680 pt column and always-open composer; no dead `Hide sidebar` control.

## 7. Source index

All canvas sources are under `design/handoff/canvas/`: `R2-home.dc.html`, `R3-focused.dc.html`, `R3-modelmenu.dc.html`, `A-models.dc.html`, `R2-image.dc.html`, `A-chat.dc.html`, `B-chat.dc.html`, `R4-dictation.dc.html`, `R4-voice.dc.html`, `R4-msgmenu.dc.html`, `R4-ipad.dc.html`, `Composer.dc.html`, and `R2-composer.dc.html`. Supplemental state/pattern sources in the same directory: `R4-offline.dc.html`, `R4-partial.dc.html`, `R3-family.dc.html`, `R3-join.dc.html`, and `C-chat.dc.html`.

Rendered boards inspected: `r1-composer-r2-home-focused.png`, `r2-modelmenu-image-sidebar-share.png`, `r2-shared-join-composer-v2.png`, `r3-focused-modelmenu-settings-models.png`, `r1-a-quiet-glass-and-b-home.png`, `r1-b-chat-and-c-reader.png`, `r4-setup-found-dictation-voice.png`, `r4-msgmenu-offline-partial.png`, and `r4-ipad-r5-names-icons.png`, all under `design/handoff/screens/`.

No external web findings are used. SF Symbol names are mapped from the canvas glyphs and the handoff's suggestions; verify the final glyph set in the SF Symbols app on the target iOS release, especially the flagged custom robot and any version-dependent symbol.
