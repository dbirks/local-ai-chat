# UX Polish Guide — Visual Craft Audit, Motion & Haptics, Light Mode, Accessibility

**Status:** Research / build-ready spec. Source of truth: `design/handoff/README.md` (2026-12-21, after Round 5) and the `.dc.html` boards in `design/handoff/canvas/`. Where this guide resolves a gap the boards leave open, it says so explicitly (**Resolution**) so coding workers never guess. It does not override the README; it fills the seams between boards.

**Scope audited (21 target screens, README §Screens):** 1 `R2-home`, 2 `R3-focused`, 3 `R3-modelmenu`, 4 `A-models`, 5 `R2-image`, 6 `A-chat`, 7 `B-chat` (read-aloud pattern only), 8 `R3-sidebar`, 9 `R3-settings`, 10 `R3-models`, 11 `R3-model-edit`, 12 `R3-family`, 13 `R3-join`, 14 `R4-setup`, 15 `R4-found`, 16 `R4-dictation`, 17 `R4-voice`, 18 `R4-msgmenu`, 19 `R4-offline`, 20 `R4-partial`, 21 `R4-ipad`. Also read: `R2-composer`, `R2-focused`, `R2-modelmenu`, `R2-sidebar`, `Composer.dc.html`, `Main.dc.html`, `Icon.dc.html`, `R5-names`, `R5-icons`, `R5-dither`, `icons/dither/make.py`. Superseded boards (`R2-share`, `R2-shared`, `R2-join`, `R2-modelmenu`, `R2-focused`, Round 1 B/C) were used only to confirm what *not* to build.

**Conventions used below:** all sizes in pt; all colours are the board hex values unless marked *derived* (computed from the board's translucent glass over its background). "Glass" = system `.glassEffect` / `GlassEffectContainer` only, on floating controls — never on the conversation (README §Platform). System font only (SF Pro / SF Mono); Inter in the boards is a stand-in.

---

## 1. Visual Consistency & Gap Audit

### 1.1 What is consistent (do not "fix")

- **Glass recipe is identical everywhere it appears:** `rgba(44,46,51,.55)`, `blur(24px) saturate(170%)`, 1 pt `rgba(255,255,255,.12)` border, inset top highlight `rgba(255,255,255,.16)`, `0 10px 30px rgba(0,0,0,.4)`. In SwiftUI this is one shared modifier — do not re-tune per screen. The message menu (`R4-msgmenu`) uses a denser variant `rgba(44,46,51,.9)` + `blur(30px)`; that is the *only* sanctioned denser glass.
- **Primary action is always the same:** white `#F2F2F4` pill/circle, `#0E0F11` glyph, 52 pt idle / 40 pt focused / 34 pt banner-Retry. Send, Live voice, Stop, Connect, Start chatting, Stop-and-send.
- **Top bar is always two 44 pt glass circles** (sidebar left, new-chat right) at `top: 58` (iPhone, below safe area), except `A-chat`/`R2-image` which add a centred 40 pt model pill — superseded by the composer chip in R3; **do not build the top-bar model pill** (see §1.3, G-01).
- **Grouped cards:** `#1C1D20`, radius 16, separator `#2A2C31` indented 56 pt (Settings) / full-bleed hairline in menus. Sheets: `#18191C` surface, `#222327` grouped cards, radius 34, grabber `#4A4C52` 36×5.
- **Icon tiles:** 26 pt in chip (radius 8), 32 pt in lists, 64 pt in editor (radius 18 ≈ 28%); glyph 16 pt in chip. Six colour pairs in README §Models — see §2.2.
- **Type scale is board-consistent:** body 17/25, greeting 30 semibold, large title 34/41 bold, sheet title 22, rows 16, secondary 15, captions 13, mono 11–13. Map to Dynamic Type per §4.4 — do not hard-code.
- **Copy rules hold:** "homelab", "reach", "connected"; no "Tailscale" except the single setup hint; plain verbs. One exception to police: `A-models` header reads "Connected over Tailscale · 9 models" — **superseded copy; build "Connected · 9 models"** (README §Decisions R4).

### 1.2 Screen-by-screen audit

| # | Screen | Verdict | Notes / gaps → §1.3 |
|---|---|---|---|
| 1 | `R2-home` | ✅ Build | Greeting 30/36 at `top:300`; status dot 8 pt `#34C759` + 14 pt `#9A9CA3`; "Pick up where you left off" 13 pt `#7C7E86` + glass card; idle row: 52 pt `+` glass, field, 52 pt white Live-voice. **No empty-state variant drawn** (no recent chats) → G-02. |
| 2 | `R3-focused` | ✅ Build | Card radius 26, padding `12 10 10`, text 17/24, bottom row `+` 36 · chip 36 (max-width 190, tile 26) · mic 36 · Send 40. Keyboard mock 270 pt is illustrative only. |
| 3 | `R3-modelmenu` | ✅ Build | Glass popover `bottom:166`, radius 24, header 13 pt, rows min-height 54, tile 32, mono ID 11 pt `#8E9097`, check on current, footer rows 46 pt. **No search, no "no chat models", no >8 models scroll behaviour drawn** → G-03. |
| 4 | `A-models` | ⚠️ Build, restyle | Sheet `#18191C`/`#222327`, 22 pt title, capability chips (Reasoning/Tools/Vision). Header copy superseded (above). **No empty capability group, no "endpoint down" row** → G-04. |
| 5 | `R2-image` | ✅ Build | "Create image ×" chip 38 pt above card; image card `#1B1D22` radius 20; Save/Share 36 pt icon buttons; `flux.1-schnell · 6 s` 13 pt `#8E9097`. **No generating / failed / multi-image state** → G-05. |
| 6 | `A-chat` | ✅ Build | User bubble `#26282C` radius 22, max-width 280 (460 on iPad); assistant plain text; "Thought for 14s" 15 pt `#9A9CA3` + chevron; code block `#17181B` border `#23252A`, header 13 pt + 32 pt copy; caret 9 pt `#F2F2F4` pulsing 0.9 s. **No "jump to latest", no streaming-error, no edit/regenerate distinction** → G-06. |
| 7 | `B-chat` (read aloud) | ⚠️ Pattern only | Mini-player: 52 pt bar, 40 pt blue play, progress track `#D1D1D6` / fill 47%, `0:42 / 1:30`, Pause + Stop-reading. **Blue is Home Base (rejected) — restyle per §1.3 G-07.** |
| 8 | `R3-sidebar` | ✅ Build | 322 pt, `#16171A`; search 40 pt `#24262A`; Family row 54 pt `#1E1F23`; segmented 30 pt, selected `#45474D`; day labels 13 pt `#8E9097`; rows 44 pt, avatar 22 pt; footer homelab + account 52 pt. **Mine/Images empty states, search-no-results, >1 screen of chats, private-chat badge all undrawn** → G-08. |
| 9 | `R3-settings` | ✅ Build | 34 pt title; section labels 13 pt `#8E9097`; cards `#1C1D20`; row icons 30 pt in tile colours; value 15 pt `#9A9CA3` max-width 150. **Appearance row is a dead row in the board (no chevron)** → G-09. |
| 10 | `R3-models` | ✅ Build | "10 found on homelab · checked just now" 13 pt `#7C7E86`; groups Chat / Voice and images / Hidden; refresh 44 pt. **No stale/failed refresh, no "0 models"** → G-10. |
| 11 | `R3-model-edit` | ✅ Build | Sheet `#18191C`, 64 pt preview tile, Name 16 pt, ID mono 12 pt `#A6A8AE` read-only; 9 icons + photo (10 cells); 6 colours; Vision/Tools/Reasoning with "Set by you" / "Found on homelab"; Hide switch. **No photo-picker state, no unsaved-changes guard, no duplicate-name warning** → G-11. |
| 12 | `R3-family` | ✅ Build | People rows, reachability dot, "Fix" for unreachable; segmented Others can: Chat / Only read; Allow private chats switch; destructive "Stop sharing the library" `#FF6961`. **No pending-invite state, no "you are read-only" variant** → G-12. |
| 13 | `R3-join` | ✅ Build | 3 numbered steps; step 1 green `#1F3A27` tint; Test button; "Open the library" / "Not now". **No Test-failed, no key-required, no already-joined** → G-13. |
| 14 | `R4-setup` | ✅ Build | 28 pt title; fields 16 pt, bottom border `#2A2C31`; switch 48×29 track `#3A3C42`, knob 25 pt white; Connect 52 pt. **No inline error layout, no "Add a header" expanded form, no disabled-Connect rule** → G-14. |
| 15 | `R4-found` | ✅ Build | "Connected · 38 ms" + green check; capability rows; suggested names with Edit; "+ 2 more"; Start chatting 52 pt. **No zero-capability, no slow (>2 s) state** → G-15. |
| 16 | `R4-dictation` | ✅ Build | Bar 64 pt radius 32; × 46, waveform 30 bars 3 pt wide (heights 4–34, live `#F2F2F4`, future `#4A4C52`), ✓ 46, ↑ 46 white; label "Listening · Whisper Turbo" + timer. **No Transcribing…, no no-speech, no max-duration** → G-16. |
| 17 | `R4-voice` | ✅ Build | `#050506`; orb 160 pt `#E9EAEE` in 280 pt zone; status 15 pt semibold; caption 20/28 `#C7C8CD`; controls 64 pt glass, end 72 pt `#FF453A`; "Just start talking to interrupt" 13 pt `#7C7E86`. **No Muted/Interrupted/Paused/Connecting visuals** → G-17. |
| 18 | `R4-msgmenu` | ✅ Build | Glass `rgba(44,46,51,.9)` radius 16, anchored under reply; rows: Copy, Select text, Read aloud, Share… / Regenerate, Try another model, Branch into new chat / Delete `#FF6961`. **No user-message variant, no "no read-aloud model" variant** → G-18. |
| 19 | `R4-offline` | ✅ Build | Glass banner: "homelab isn't answering · Retrying in 8 s · Retry" (34 pt white Retry); queued bubble opacity .75 + "Sends when homelab is back"; mic/live-voice/image hidden. **No countdown-paused, no long-error, no queued-count** → G-19. |
| 20 | `R4-partial` | ✅ Build | Dismissible notice card (icon 30 pt `#3A2A17`/`#E8A33D`): "Dictation isn't responding — The mic is hidden until it's back. Chat works as normal." **Only dictation drawn; pattern must generalise** → G-20. |
| 21 | `R4-ipad` | ✅ Build | Sidebar 320 pt always; centred 680 pt column; composer always the open card; user bubble max-width 460. **No iPad portrait, no iPad keyboard-docked composer, no split-view collapse** → G-21. |

### 1.3 Gap resolutions (build exactly this)

**G-01 — Top-bar model pill vs composer chip.** `A-chat`/`R2-image` show a top-bar model pill; R3 supersedes it. **Resolution:** the model lives *only* in the composer chip (focused) and in the home status line ("homelab · Qwen3 27B"). No top-bar pill on any screen. The `A-chat` pill's aria-label pattern ("Model: X. Change model") is reused verbatim on the chip.

**G-02 — Home with no recent chats.** **Resolution:** hide the "Pick up where you left off" block entirely (no empty card, no placeholder text). Greeting + status line + idle composer only. If the server is unreachable, keep the greeting, change the status dot to `#E8A33D` and the line to "homelab · not answering" (see G-19).

**G-03 — Model menu edge cases.** **Resolution:** (a) Menu is a custom glass popover anchored to the chip (README warns stock `Menu` cannot do coloured tiles + two-line rows) — `GlassEffectContainer` + `matchedGeometryEffect` on the chip, see §3.2. (b) >8 chat models: menu max-height 60% of screen, scrollable, current model pinned first only if it would otherwise scroll off — simpler: keep natural order, scroll. (c) Zero chat models: menu shows one row "No chat models on homelab" (13 pt `#9A9CA3`, non-interactive) + footer rows only. (d) Single chat model: chip shows name, no chevron, not tappable (README). (e) Long names: chip truncates at 190 pt (board), menu rows truncate name at one line, ID at one line — never wrap.

**G-04 — `A-models` sheet.** **Resolution:** groups with zero models are omitted entirely (never "No dictation models"). Header: "homelab · Connected · N models" (no Tailscale). A capability whose endpoint is down shows its row greyed (`#7C7E86`, no check) with caption "Not responding" — control hidden in chat per README, but the sheet explains why. "Server and capabilities" footer row opens Settings › Server.

**G-05 — Image mode states.** **Resolution:** (a) *Generating:* image card shows `#1B1D22` with a centred 28 pt activity indicator and caption "Creating with flux.1-schnell" (13 pt `#9A9CA3`); solid button becomes Stop (same morph as chat, §3.1). (b) *Failed:* card keeps the prompt, shows "Couldn't create that image" + Retry (white 34 pt) + Dismiss; chip stays in image mode. (c) *Multi-image:* generated images stack vertically in the same card column, each with its own Save/Share row; the latest is first. (d) *Lightbox:* tap image → full-screen `#050506` (dark) / `#000` (light) overlay, image fitted, top-right × 44 pt glass, bottom Save/Share 44 pt; swipe-down dismisses; VoiceOver label = the prompt text. (e) Image-mode chip × exits image mode and restores the chat model chip; the prompt text is preserved in the field.

**G-06 — Streaming / chat chrome.** **Resolution:** (a) *Jump to latest:* when the user scrolls >120 pt above the bottom during streaming, show a 36 pt glass pill "↓ Latest" above the composer; tap scrolls to bottom and hides it. (b) *Streaming error:* partial reply stays, caret replaced by a 13 pt `#E8A33D` line "Stopped — homelab cut the connection" + Retry (regenerates from the same prompt). (c) *Edit vs regenerate:* long-press on a *user* bubble offers Edit (prefills composer, replaces on send, truncates the reply chain after it) and Copy only — no Regenerate. Long-press on an *assistant* reply offers the `R4-msgmenu` set. Regenerate re-runs the last user prompt with the *current* model; "Try another model ›" opens the model menu in a "regenerate with…" mode (check becomes "Use this model"). (d) *Reasoning:* "Thought for Ns" expands to the reasoning text in 15 pt `#9A9CA3` above the answer; chevron rotates 90° (§3.4); while thinking, label is "Thinking…" with the chevron rotating continuously.

**G-07 — Read-aloud mini-player (restyle `B-chat` into Quiet Glass dark).** **Resolution:** keep `B-chat` geometry (52 pt bar, 40 pt play, 4 pt progress, `0:42 / 1:30`), replace all Home Base blue with Quiet Glass: bar = glass recipe, play = white `#F2F2F4` circle with `#0E0F11` glyph, progress track `rgba(255,255,255,.18)`, fill `#F2F2F4`, time 13 pt `#9A9CA3`, Pause = glass 40 pt, Stop reading = 36 pt icon button `#C7C8CD` (aria "Stop reading"). Sits above the composer (same slot as the image chip, §3.2). Only one player at a time; starting a second message's read-aloud replaces it. If no read-aloud model exists, the control never appears (README).

**G-08 — Sidebar filters & search.** **Resolution:** (a) *Mine empty:* "No chats from you yet" 15 pt `#9A9CA3`, centred, no rows. *Images empty:* same pattern, "No images yet" + a 36 pt "Create image" text button that closes the sidebar and enters image mode. (b) *Search no results:* "No chats match “query”" + Clear search button. (c) *Private chats:* row gets a 12 pt lock glyph after the avatar and caption "Private" in the day group only when the filter is Everyone — never leak private titles into Mine? No: Mine *is* the user's own; private rows show normally in Mine, and in Everyone they show title + lock (owner's own private chats are visible to the owner only — filter them out of Everyone for other people's devices; on the owner's device they appear with the lock). (d) *Long lists:* day groups in a scroll view; footer (homelab + account) pinned. (e) Search field: 16 pt (prevents iOS zoom), clear × appears when non-empty.

**G-09 — Appearance row.** **Resolution:** Appearance is a navigation row (chevron, value = current selection: "Match iPhone" / "Dark" / "Light"). Destination: segmented control (Match iPhone / Dark / Light) + a "Glass clarity" slider row (iOS 27 clear↔tinted) + note "Glass clarity follows your iPhone's setting." Privacy row navigates to a static page with the privacy line and "No analytics, ever" — no toggles.

**G-10 — Models settings.** **Resolution:** refresh failure keeps the last list, header becomes "10 found on homelab · couldn't refresh just now" (`#E8A33D` dot). Zero models: "No models found on homelab" + Retry. Hidden group shows count only ("1 embedding model") — tapping it reveals the row(s) with a "Hidden" badge; unhide from the editor.

**G-11 — Model editor.** **Resolution:** (a) Photo icon: opens Photos picker; chosen photo is cropped to a square, shown as the 64 pt tile, stored per-model in the library (shared). (b) Unsaved changes: Cancel with edits shows a confirmation ("Discard changes?"). (c) Duplicate display name: allowed, but the row in the model menu shows the raw ID beneath (already the pattern) — no blocking. (d) Capability switches: "Set by you" rows show a Reset link (reverts to "Found on homelab"); "Found on homelab" rows are editable and flip to "Set by you" on first change.

**G-12 — Family library.** **Resolution:** (a) Pending invite: person row with `#E8A33D` dot, caption "Invite sent · not joined yet", no Fix. (b) Read-only participant viewing this screen: all controls disabled, banner "You're read-only — only the library owner can change this." (c) "Stop sharing the library" requires typing confirmation? No — destructive confirm sheet: "Stop sharing? Everyone keeps their own copy of their chats." with Cancel / Stop sharing (`#FF6961`).

**G-13 — Joining.** **Resolution:** (a) Test failed: step 2 shows `#FF453A` dot + "Couldn't reach homelab" + Retry Test; steps 3 stays locked. (b) Key required: step 3 shows an API-key field (optional until Connect fails with 401, then required and labelled "homelab needs a key"). (c) Already joined (re-opened invite): skip to "You're in the library" + Open the library.

**G-14 — Setup.** **Resolution:** (a) Connect disabled until Name + a valid-looking Address (contains `.` or `localhost`) are present. (b) Inline errors appear *under* the offending field in 13 pt `#FF6961` (e.g. "That address doesn't look right", "homelab rejected the key"). (c) "Add a header" expands to a Name/Value pair with a second Add row; values go to Keychain only, never the library. (d) Self-signed rejection: inline error + the Trust switch highlighted with a `#E8A33D` ring until toggled.

**G-15 — Found screen.** **Resolution:** zero capabilities: "homelab is ready — Chat only" and the capability list shows just Chat; Start chatting still enabled. Slow connect (>2 s): Connect button shows a spinner and "Connecting…" — never a dead button.

**G-16 — Dictation.** **Resolution:** (a) After ✓ or ↑: bar morphs to a 52 pt glass pill "Transcribing…" with spinner; field shows the partial text greyed (`#7C7E86`) until the result lands. (b) No speech detected: pill "Didn't catch that" + Retry, field unchanged. (c) Max duration 60 s: timer turns `#E8A33D` at 45 s, auto-stops at 60 s into ✓ state. (d) Endpoint 5xx: bar collapses, partial notice (G-20) appears, mic hidden until background re-check succeeds.

**G-17 — Live voice states.** **Resolution (orb + status, all on `#050506`):** Listening = orb breathing (scale 1.0↔1.06, 2.4 s), status "Listening"; Thinking = orb holds at 1.03 with a slow 360° sheen sweep, status "Thinking…"; Speaking = orb pulses with audio amplitude (scale 1.0↔1.12, driven by RMS, capped), status "Speaking"; Muted = orb desaturated to `#6E7076`, status "Muted", mute button filled `#F2F2F4` with `#0E0F11` glyph; Interrupted = status "Interrupted" for 1.2 s then back to Listening (playback stops instantly on user speech — README). Pause = orb frozen at 1.0, status "Paused", caption hidden. Connecting = orb at 0.92 opacity, status "Connecting…". All states are text-first (status label always present) so Reduce Motion / VoiceOver never depend on the orb.

**G-18 — Message menu variants.** **Resolution:** (a) User bubble: Copy, Edit, Share… only. (b) Assistant reply when no read-aloud model: Read aloud row omitted. (c) Menu anchors to the tapped message, opens upward if <40% of screen remains below; Delete is separated by a hairline and coloured `#FF6961`; Delete confirms ("Delete this reply?") — no undo.

**G-19 — Offline.** **Resolution:** (a) Countdown: "Retrying in Ns" ticks each second; at 0 it shows "Retrying…" for up to 3 s, then restarts at 8 s. (b) Long error: banner text truncates to one line with ellipsis; full text in the accessibility label. (c) Queued count: if >1 queued, the bubble caption becomes "2 messages · Sends when homelab is back". (d) Queued bubbles keep opacity .75 and a 12 pt clock glyph; on reconnect they send in order with a single success haptic (§3.3).

**G-20 — Partial failure.** **Resolution:** the `R4-partial` notice is a template: icon tile (feature colour), title "Dictation isn't responding" / "Read aloud isn't responding" / "Images aren't responding" / "Live voice isn't responding", body "The mic is hidden until it's back. Chat works as normal." (verb adjusted per feature). One notice per feature, dismissible, re-shown only if the feature fails again after a successful background re-check. Chat is never blocked.

**G-21 — iPad.** **Resolution:** (a) Portrait: sidebar 320 pt, column max-width 680 pt centred, same as landscape. (b) Keyboard docked: composer stays in the 680 pt column, pinned above the keyboard (never floats over content). (c) Sidebar collapse: "Hide sidebar" (44 pt glass) collapses to a 44 pt rail? No — collapses fully; the top-left button becomes "Show sidebar" (same glyph). (d) Split-view drag: `NavigationSplitView` with `.navigationSplitViewStyle(.prominentDetail)`; sidebar width resizable 280–360 pt, default 320.

**Cross-cutting gaps (all screens):**
- **Landscape iPhone keyboard height:** the focused card is `safeAreaInset(edge: .bottom)` above the keyboard; the card's text area grows to max 5 lines then scrolls internally; the bottom row never wraps. In landscape the keyboard (~200 pt) leaves ~180 pt of content — the greeting collapses (home) / scroll position pins to the newest message (chat). Never let the card overlap the keyboard.
- **Long error messages:** every error string is one line, truncated, with the full text in the VoiceOver label and (where a Retry exists) in the banner's accessibility hint. No multi-line error blocks anywhere.
- **Multi-image / file attachment preview strip:** in the focused composer, attachments appear as a horizontal strip *above* the text area (inside the card, 8 pt gap): 56 pt thumbnails (images) / 56×56 `#26282C` tiles with file icon + 11 pt mono name (files), each with a 20 pt × badge top-right. Max 4 attachments; a 5th shows "4 attachments" and blocks further adds with a shake (§3.3). The strip scrolls horizontally; it never pushes the bottom row off-screen.
- **Empty chat (no messages, focused):** greeting stays at `top: 190` (model-menu board position) — do not centre it; the composer is the anchor.
- **Status line model name:** truncates at one line; if the model is unrenamed, show the raw ID truncated (never the full `qwen3-27b-instruct-2507-q4_k_m`).


---

## 2. Dark-First + Light Mode Semantic Color Table

Light mode is **not drawn** (README §Decisions R4: "Use system semantic colours so it works"). This section is therefore a *token mapping*, not a redesign: every dark token below keeps its role, size, radius, and glass recipe; only the hex values change. Build one token layer and both modes fall out of it. Do not hard-code a dark hex anywhere in a view.

### 2.1 How appearance is wired

- **Setting:** Settings › Appearance (G-09) — segmented control `Match iPhone / Dark / Light`, stored as `AppStorage("appearance")` with values `"system" | "dark" | "light"`. Applied at the app root only:
  ```swift
  // App root — the only place preferredColorScheme is set
  .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
  ```
  `Match iPhone` passes `nil` (system follows). Never set `preferredColorScheme` on a sub-view.
- **Tokens:** one struct, resolved from the environment — no view reads a raw hex:
  ```swift
  struct ThemeColors {
      let scheme: ColorScheme
      var background: Color { scheme == .dark ? Color(hex: 0x0E0F11) : Color(hex: 0xF7F7F8) }
      var groupedCard: Color { scheme == .dark ? Color(hex: 0x1C1D20) : Color(hex: 0xFFFFFF) }
      var sheet:      Color { scheme == .dark ? Color(hex: 0x18191C) : Color(hex: 0xF2F2F4) }
      var sheetCard:  Color { scheme == .dark ? Color(hex: 0x222327) : Color(hex: 0xFFFFFF) }
      var raisedFill: Color { scheme == .dark ? Color(hex: 0x26282C) : Color(hex: 0xEDEEF0) }
      var separator:  Color { scheme == .dark ? Color(hex: 0x2A2C31) : Color(hex: 0xD9DADE) }
      var textPrimary:   Color { scheme == .dark ? Color(hex: 0xF2F2F4) : Color(hex: 0x1C1D20) }
      var textSecondary: Color { scheme == .dark ? Color(hex: 0x9A9CA3) : Color(hex: 0x5A5C63) }
      var textTertiary:  Color { scheme == .dark ? Color(hex: 0x7C7E86) : Color(hex: 0x6E7076) }
      // …status, tiles, glass — see tables below
  }
  // In a view:
  @Environment(\.colorScheme) private var scheme
  private var theme: ThemeColors { ThemeColors(scheme: scheme) }
  ```
  (An asset-catalog `Any/Dark/Light` appearance set is an acceptable equivalent; pick one mechanism, not both.)
- **Glass clarity (iOS 27):** the clear↔tinted slider lives in Settings › Appearance on the iPhone, not in this app. The app's Appearance page shows the current value read-only (G-09) and must stay readable at *both* ends — see §4.1. Never draw your own blur to compensate; use `.glassEffect` / `GlassEffectContainer` and let the system tint.
- **Live voice stays dark in both modes.** `#050506` background, `#E9EAEE` orb, `#C7C8CD` captions in Light *and* Dark. Rationale: it is a full-screen, low-distraction surface; a light orb on white loses the amplitude read and the captions' contrast. This is the one surface exempt from the light mapping. (If David wants a light live-voice later, it is a single `liveVoiceBackground` token flip — nothing else depends on it.)

### 2.2 Surface tokens

| Token | Dark (board) | Light (this guide) | Used for |
|---|---|---|---|
| `background` | `#0E0F11` | `#F7F7F8` | Root, chat scroll view, home |
| `liveVoiceBackground` | `#050506` | `#050506` (unchanged) | Live voice only (§2.1) |
| `sidebarBackground` | `#16171A` | `#EDEEF0` | iPhone drawer, iPad sidebar |
| `groupedCard` | `#1C1D20` | `#FFFFFF` | Settings / Models / Family cards |
| `sheet` | `#18191C` | `#F2F2F4` | Sheet surface |
| `sheetCard` | `#222327` | `#FFFFFF` | Grouped cards inside sheets |
| `raisedFill` | `#26282C` | `#EDEEF0` | User bubble, chips, attachment tiles |
| `raisedFillAlpha` | `rgba(255,255,255,.08)` | `rgba(0,0,0,.05)` | Translucent raised fills over glass |
| `codeBlock` | `#17181B` | `#F2F2F4` | Code block body |
| `codeBlockBorder` | `#23252A` | `#D9DADE` | Code block border |
| `imageCard` | `#1B1D22` | `#FFFFFF` | Generated-image card |
| `searchField` | `#24262A` | `#FFFFFF` | Sidebar search field |
| `segmentedTrack` | `#24262A` (selected `#45474D`) | `#EDEEF0` (selected `#FFFFFF` + 1 pt `#D9DADE` border) | Everyone / Mine / Images |
| `switchTrackOff` | `#3A3C42` | `#D9DADE` | Switches (knob stays white in both) |
| `grabber` | `#4A4C52` | `#C7C8CD` | Sheet grabber |
| `separator` | `#2A2C31` | `#D9DADE` | Hairlines, card dividers |
| `hairlineOnGlass` | `rgba(255,255,255,.12)` | `rgba(0,0,0,.08)` | Glass border |
| `topHighlightOnGlass` | `rgba(255,255,255,.16)` | `rgba(255,255,255,.65)` | Glass inset top highlight |
| `glassShadow` | `rgba(0,0,0,.4)` | `rgba(0,0,0,.12)` | Floating-control shadow |
| `avatarOwner` | `#3A3C42` | `#D9DADE` | Owner avatar fill (glyph = primary text) |
| `focusRing` | `#F2F2F4` | `#1C1D20` | Focused field underline / Trust-switch ring uses `warning` instead |

### 2.3 Text tokens — and the tertiary trap

| Token | Dark | Light | Contrast on its surface (verified, §4.1) |
|---|---|---|---|
| `textPrimary` | `#F2F2F4` | `#1C1D20` | Dark 17.15:1 on `background`; Light 15.74:1 on `background` |
| `textSecondary` | `#9A9CA3` | `#5A5C63` | Dark 6.99:1 on `background`, 6.15:1 on `groupedCard`; Light 6.24:1 on `background`, 6.68:1 on white |
| `textTertiary` | `#7C7E86` | `#6E7076` | Dark 4.74:1 on `background` only; Light 4.62:1 on `background` only |

**Rule (both modes): `textTertiary` is for captions on `background` only — never on a card, sheet, or glass.** On dark `#1C1D20` it drops to 4.16:1 (fails 4.5:1); on light `#EDEEF0` it drops to 4.26:1. On cards use `textSecondary`. The board's `#8E9097` (model IDs, day labels) is a *secondary-on-card* value in dark — map it to `textSecondary` in light, not to tertiary. Mono IDs (11–13 pt) always use `textSecondary` in both modes.

### 2.4 Primary action — inverted in light

The primary action is always a solid pill/circle with a glyph; only the polarity flips.

| Token | Dark | Light |
|---|---|---|
| `primaryActionFill` | `#F2F2F4` | `#0E0F11` |
| `primaryActionGlyph` | `#0E0F11` | `#F2F2F4` |
| `primaryActionPressed` | `#D9DADE` | `#2A2C31` |
| `primaryActionDisabled` | `rgba(255,255,255,.25)` | `rgba(0,0,0,.18)` |

Contrast: 17.15:1 in both directions. Applies to Send, Live voice, Stop, Connect, Start chatting, dictation ✓/↑, Retry (34 pt), and the read-aloud play button (G-07). Never use a coloured primary action — status colours are for status, not actions.

### 2.5 Status colours

| Token | Dark | Light | Notes |
|---|---|---|---|
| `statusOk` | `#34C759` | `#067647` | Dots, checks. Light `#34C759` on `#F7F7F8` is only ~2.1:1 — never use the dark green as text in light. |
| `statusWarning` | `#E8A33D` | `#8A5A00` | Amber dots, "Fix", 45 s dictation timer. Light `#E8A33D` on white is ~2.2:1 — text uses `#8A5A00` (5.54:1). |
| `statusRecording` / end button | `#FF453A` | `#B42318` | Live-voice end button fill, recording dot. Light fill `#B42318` with white glyph (6.57:1). |
| `statusDestructiveText` | `#FF6961` | `#B42318` | Delete, inline errors. Dark 6.80:1 on `background`; light 6.14:1 on white. |
| `statusInfo` | `#7AA7FF` | `#1D4ED8` | Links / "Try another model" chevron accents only. Never a button fill. |
| `statusOkTint` | `#1F3A27` (bg) + `#7EE29A` (text) | `#E6F4EA` (bg) + `#067647` (text) | Join step-1, success banners |
| `statusWarningTint` | `#3A2E17` (bg) + `#F2C46B` (text) | `#FEF3C7` (bg) + `#8A5A00` (text) | Partial-failure notice (G-20) |
| `statusErrorTint` | `#3D1F1D` (bg) + `#FF8A80` (text) | `#FDECEA` (bg) + `#B42318` (text) | Test-failed, destructive confirm |

Status *dots* (8 pt) are exempt from the 4.5:1 text rule but must still be ≥3:1 against their surface and paired with text (never colour alone — see §4.2).

### 2.6 Model icon tiles — all six pairs, both modes

Dark pairs are the README table verbatim. Light pairs keep the same hue family, invert the polarity (pale tinted tile, dark saturated glyph), and all verify ≥5.3:1. The tile is a *filled* surface, not glass — it must stay legible when the chip sits on glass.

| Colour | Dark tile / glyph | Light tile / glyph | Light contrast |
|---|---|---|---|
| Gray | `#2A2C31` / `#C7C8CD` | `#EDEEF0` / `#3A3C42` | 9.50:1 |
| Purple | `#2E2547` / `#B79CFF` | `#EDE9F7` / `#5B3FBF` | 6.05:1 |
| Blue | `#1B2A44` / `#7AA7FF` | `#E3ECFF` / `#1D4ED8` | 5.65:1 |
| Teal | `#173B36` / `#5EE0B4` | `#DFF5EC` / `#0B6B4F` | 5.70:1 |
| Green | `#22361F` / `#8FD16A` | `#E6F4DC` / `#2F6B1F` | 5.65:1 |
| Orange | `#3B2A17` / `#F0A050` | `#FDEBD3` / `#9A4A00` | 5.37:1 |

Photo icons (G-11) are unchanged in both modes; the tile gets a 1 pt `separator` stroke in light so a pale photo does not vanish against a white card.

### 2.7 Glass in light

| Glass element | Dark | Light |
|---|---|---|
| Composer / top buttons / chips | `rgba(44,46,51,.55)` + system blur/saturate | `rgba(255,255,255,.55)` + system blur/saturate |
| Model menu | `rgba(40,42,47,.88)` | `rgba(255,255,255,.88)` |
| Message menu (denser variant) | `rgba(44,46,51,.9)` | `rgba(255,255,255,.92)` |
| Glass text | `textPrimary` / `textSecondary` | `textPrimary` / `textSecondary` — **but see §4.1: on clear glass in light, secondary is only safe over dimmed/tinted glass; default glass labels to `textPrimary`** |
| Glass glyphs (icon-only) | `#C7C8CD` | `#3A3C42` |

Do not hand-tune these in code: `.glassEffect(.regular)` inside a `GlassEffectContainer` produces them. The table exists so QA can verify the *result* on a device, not so a developer re-implements blur.

### 2.8 Light-mode specifics (no dark equivalent to copy)

- **User bubble:** `raisedFill` `#EDEEF0`, `textPrimary` glyph/text, radius 22 — same geometry as dark.
- **Dictation waveform:** live bars `textPrimary`, future bars `#C7C8CD` (light) / `#4A4C52` (dark); timer `textPrimary`, turns `statusWarning` at 45 s.
- **Code block:** `codeBlock` `#F2F2F4`, syntax colours must be re-checked on light (dark syntax palettes fail on `#F2F2F4`); use a light syntax theme, never invert the dark one.
- **Image-mode chip / read-aloud player:** glass per §2.7; progress track `rgba(0,0,0,.12)`, fill `textPrimary`.
- **Offline banner:** glass per §2.7; Retry is the inverted primary action (§2.4).
- **Avatar palette (family):** keep the dark hues as *fills* in both modes but pair with white glyphs in dark and `#1C1D20` glyphs on the pale light fills: e.g. amber `#E8A33D` (dark) / `#FEF3C7` + `#8A5A00` glyph (light); blue `#7AA7FF` / `#E3ECFF` + `#1D4ED8` glyph. Avatars are decorative + labelled by name in VoiceOver (§4.2) — colour is never the only identifier.


---

## 3. Motion & Haptics Choreography Spec

### 3.1 Principles

1. **One namespace per container.** All glass morphs in the composer area share one `GlassEffectContainer` + one `@Namespace`. The model menu, image chip, and read-aloud player live in the *same* container as the composer so they morph into it; the top-bar buttons use a second container (they never morph into the composer).
2. **Springs for morphs, eases for fades.** Geometry changes (idle↔card, button glyph, chip↔menu) use springs; opacity-only changes use `easeInOut`. Never animate a layout with a linear curve — it reads as a slide, not a morph.
3. **Interruptible.** Every morph is driven by state (`isFocused`, `isStreaming`, `selectedModel`), never by a timed sequence that cannot be reversed. Tapping away mid-morph reverses it.
4. **State is text-first.** The orb, caret, and chevron are redundant with a text label (G-17). Motion never carries information alone.
5. **Reduce Motion / Reduce Transparency** fallbacks are specified per animation in §3.5 — they are part of the spec, not an afterthought.

### 3.2 Spring & curve table

| Animation | Spec | SwiftUI |
|---|---|---|
| Idle composer → focused card | spring, response 0.38, damping 0.82 | `Animation.spring(response: 0.38, dampingFraction: 0.82)` |
| Focused card → idle | spring, response 0.32, damping 0.86 (slightly faster collapse) | `Animation.spring(response: 0.32, dampingFraction: 0.86)` |
| Solid button glyph morph (Live voice ↔ Send ↔ Stop) | spring, response 0.30, damping 0.80, with `matchedGeometryEffect` on the button body | same, on the `glassEffectID` |
| Model chip → model menu | spring, response 0.42, damping 0.84; menu scales 0.96→1.0 + fades in over the same spring | `matchedGeometryEffect` + `.opacity` |
| Image-mode chip appear / dismiss | spring, response 0.34, damping 0.84 | same |
| Dictation bar appear / collapse | spring, response 0.36, damping 0.84 | same |
| Waveform bar height | spring, response 0.22, damping 0.70, per-bar | `.animation(.spring(response: 0.22, dampingFraction: 0.70), value: heights)` |
| Sidebar slide-over (drag) | interactive spring, response 0.38, damping 0.86; velocity-aware settle | `DragGesture` + `withAnimation(.spring(...))` on release |
| Sidebar scrim fade | easeInOut 0.22 | `Animation.easeInOut(duration: 0.22)` |
| Sheet present / dismiss | system sheet spring (do not override) | `.sheet` default |
| Streaming caret pulse | easeInOut 0.45, alternate, 0.9 s cycle (board) | `.opacity` + `.repeatForever(autoreverses: true)` |
| Thinking chevron (continuous) | linear 1.2 s, repeat forever | `.rotationEffect` + `.linear(duration: 1.2).repeatForever(autoreverses: false)` |
| Thinking chevron (expand/collapse) | spring, response 0.30, damping 0.80, rotate 0°→90° | same |
| Live-voice orb breathing | easeInOut 1.2 s, alternate (board) — G-17 specifies 2.4 s cycle for Listening; use 2.4 s | `.scaleEffect` + `.repeatForever(autoreverses: true)` |
| Live-voice orb Speaking | driven by RMS amplitude, capped 1.12; update at 30 Hz, no spring (direct value) | `TimelineView` / audio callback → `@State scale` |
| Live-voice orb Thinking sheen | linear 3.6 s, repeat forever, 360° sweep | `.rotationEffect` + `.linear(duration: 3.6).repeatForever(autoreverses: false)` |
| Attachment strip add / remove | spring, response 0.30, damping 0.82 | same |
| Max-attachments shake | 0.35 s, ±6 pt, 3 oscillations | `offset` keyframes (Reduce Motion: static warning text only) |
| "Jump to latest" pill | spring, response 0.30, damping 0.84 | same |
| Offline countdown tick | none (text only, 1 s timer) | — |

### 3.3 Choreography sequences

#### 3.3.1 Idle composer ↔ focused card

```swift
@Namespace private var composerNS
@FocusState private var fieldFocused: Bool
@State private var isFocused: Bool = false

GlassEffectContainer(spacing: 12) {
    ZStack {
        // Idle row and focused card share the glass identity
        if isFocused {
            FocusedCard()
                .glassEffect(.regular, in: .rect(cornerRadius: 26))
                .glassEffectID("composer", in: composerNS)
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .bottom)))
        } else {
            IdleRow()
                .glassEffect(.regular, in: .rect(cornerRadius: 26))
                .glassEffectID("composer", in: composerNS)
        }
    }
}
.onChange(of: fieldFocused) { _, focused in
    withAnimation(focused ? .spring(response: 0.38, dampingFraction: 0.82)
                          : .spring(response: 0.32, dampingFraction: 0.86)) {
        isFocused = focused
    }
}
```

Rules: the text area grows to max 5 lines, then scrolls internally; the bottom row (`+` · chip · mic · solid button) never wraps (cross-cutting gap, §1.3). The card is a `safeAreaInset(edge: .bottom)` above the keyboard — never floating over content. On iPad the composer is always the focused card (G-21); the morph only runs on iPhone.

#### 3.3.2 Live Voice ↔ Send ↔ Stop (solid button)

One button, three glyphs, one `glassEffectID("solidButton", in: composerNS)`:

| State | Glyph | Fill |
|---|---|---|
| Field empty, live voice available | `mic` (Live voice) | primary action (§2.4) |
| Field empty, no live voice | hidden (idle row is `+` · field · mic only) | — |
| Field non-empty | `arrow.up` (Send) | primary action |
| Streaming / generating image | `stop.fill` (Stop) | primary action |

Morph: glyph crossfades + scales 0.85→1.0 over the 0.30 s spring; the button body itself does not resize (52 pt idle / 40 pt focused — the size change rides the composer morph in §3.3.1). Tapping Send while streaming is impossible (button is Stop). Stop is a single tap, no confirm.

#### 3.3.3 Model chip → keyboard dismiss → model menu

Sequence (do not open the menu while the keyboard is up — the board shows the menu at `bottom:166` with the keyboard down):

1. Chip tapped → `fieldFocused = false` (keyboard dismisses, 0.25 s system animation).
2. After keyboard dismissal begins (not after it finishes — wait ~120 ms), present the custom glass popover anchored to the chip: `GlassEffectContainer` + `matchedGeometryEffect(id: "modelChip", in: composerNS)` on the chip tile, menu spring 0.42/0.84 (§3.2).
3. Menu open: focus moves to the current-model row (§4.2). Selecting a row: selection haptic (§3.4), menu dismisses with the reverse spring, chip updates, keyboard stays down (user taps the field to resume).
4. Dismiss (scrim tap / swipe down / chip re-tap): reverse spring, no haptic.

The stock SwiftUI `Menu` is **not** used (README §Things to watch: it cannot do coloured tiles + two-line rows). Build the popover as a custom view in the same `GlassEffectContainer`.

#### 3.3.4 Image-mode chip

`+` menu → "Create image" → the "Create image ×" chip (38 pt) appears above the card with the 0.34 s spring; the model chip switches to the image model (same `glassEffectID` morph as §3.3.2). × exits image mode, restores the chat model chip, preserves the field text (G-05e). While generating, the solid button is Stop (§3.3.2) and the image card shows the spinner state (G-05a).

#### 3.3.5 Dictation bar + waveform

Mic tapped → composer collapses, dictation bar (64 pt, radius 32) morphs in (0.36 s spring). Waveform: 30 bars, 3 pt wide, heights 4–34 pt, live bars `textPrimary`, future bars muted (§2.8); heights update at 30 Hz from the mic RMS, each bar springing (0.22/0.70). Timer turns `statusWarning` at 45 s, auto-stops at 60 s into the ✓ state (G-16c). ✓ inserts (bar morphs to 52 pt "Transcribing…" pill, field shows partial text greyed), ↑ inserts *and* sends. × cancels. Endpoint 5xx: bar collapses, partial notice appears (G-20), mic hidden until background re-check succeeds (G-16d).

#### 3.3.6 Live-voice orb states

All on `#050506` (G-17, §2.1). Status label is always present; the orb is redundant:

| State | Orb | Status text |
|---|---|---|
| Connecting | 0.92 opacity, static | "Connecting…" |
| Listening | breathing scale 1.0↔1.06, 2.4 s | "Listening" |
| Thinking | hold 1.03, sheen sweep 3.6 s | "Thinking…" |
| Speaking | RMS-driven scale 1.0↔1.12 (capped) | "Speaking" |
| Muted | desaturated `#6E7076`, static | "Muted" (mute button filled primary) |
| Paused | frozen at 1.0, caption hidden | "Paused" |
| Interrupted | 1.2 s, then Listening | "Interrupted" (playback stops instantly on user speech) |

#### 3.3.7 iPhone slide-over sidebar drag

Custom drawer (not a stock pattern, README). Drag from the left edge or the sidebar button: `DragGesture` tracks `translation.width`; the drawer follows the finger 1:1 (no spring during the drag). On release: if `translation.width > 40` pt or horizontal velocity `> 300` pt/s, settle open with the 0.38/0.86 spring; otherwise spring back closed. Scrim fades 0.22 s easeInOut. The sidebar button toggles with the same spring. On iPad, `NavigationSplitView` (`.prominentDetail`, 280–360 pt, default 320) replaces the drawer entirely — no drag.

#### 3.3.8 Streaming caret & thinking chevron

- **Caret:** 9 pt `textPrimary` bar at the end of the streaming reply, opacity pulsing 0.9 s easeInOut alternate (board). On streaming error, the caret is replaced by the amber "Stopped — homelab cut the connection" line + Retry (G-06b).
- **Thinking chevron:** while thinking, the chevron rotates continuously (1.2 s linear, repeat forever) and the label reads "Thinking…". On completion, rotation stops at 0° and the label becomes "Thought for Ns"; tapping rotates 90° (0.30 s spring) to expand the reasoning text (G-06d).


### 3.4 Haptics — exact mapping

Prefer `.sensoryFeedback` (iOS 17+, declarative, tied to state changes). Use the UIKit generators only where a haptic must fire from non-SwiftUI code (audio callbacks, `URLSession` completion). Never fire haptics on scroll, on streaming tokens, or on every keystroke.

| Trigger | Feedback | SwiftUI form |
|---|---|---|
| Send message | light impact | `.sensoryFeedback(.impact(weight: .light), trigger: sendCount)` |
| Stop streaming / Stop image generation | medium impact | `.sensoryFeedback(.impact(weight: .medium), trigger: stopCount)` |
| Model selected in menu | selection | `.sensoryFeedback(.selection, trigger: selectedModelID)` |
| Chip / `+` / mic / top-bar button tapped | selection | `.sensoryFeedback(.selection, trigger: tapCount)` |
| Setup Connect succeeds ("Connected · 38 ms") | success | `.sensoryFeedback(.success, trigger: connected)` |
| Queued messages send on reconnect (once, not per message) | success | `.sensoryFeedback(.success, trigger: reconnected)` |
| Dictation started | light impact | `.sensoryFeedback(.impact(weight: .light), trigger: dictationStarted)` |
| Dictation ✓ insert / ↑ send | success | `.sensoryFeedback(.success, trigger: dictationInserted)` |
| Dictation "Didn't catch that" | warning | `.sensoryFeedback(.warning, trigger: dictationNoSpeech)` |
| Live voice started | medium impact | `.sensoryFeedback(.impact(weight: .medium), trigger: liveVoiceStarted)` |
| Live voice interrupted (user speech) | light impact | `.sensoryFeedback(.impact(weight: .light), trigger: interrupted)` |
| Live voice muted / unmuted | selection | `.sensoryFeedback(.selection, trigger: isMuted)` |
| Live voice ended | medium impact | `.sensoryFeedback(.impact(weight: .medium), trigger: liveVoiceEnded)` |
| Sidebar opened / closed | light impact | `.sensoryFeedback(.impact(weight: .light), trigger: sidebarOpen)` |
| Attachment added | light impact | `.sensoryFeedback(.impact(weight: .light), trigger: attachmentCount)` |
| 5th attachment blocked (max 4) | warning | `.sensoryFeedback(.warning, trigger: attachmentBlocked)` |
| Image generated | success | `.sensoryFeedback(.success, trigger: imageGenerated)` |
| Copy (message / code) | light impact | `.sensoryFeedback(.impact(weight: .light), trigger: copied)` |
| Delete confirmed | warning | `.sensoryFeedback(.warning, trigger: deleted)` |
| Connect / Test failed | error | `.sensoryFeedback(.error, trigger: connectFailed)` |
| Partial failure notice appears | warning | `.sensoryFeedback(.warning, trigger: featureDown)` |
| Read-aloud play / pause | selection | `.sensoryFeedback(.selection, trigger: isPlaying)` |

UIKit fallback (audio / network callbacks only):

```swift
// Send — light
UIImpactFeedbackGenerator(style: .light).prepared()
UIImpactFeedbackGenerator(style: .light).generate()
// Success — setup connected, dictation inserted
UINotificationFeedbackGenerator().notificationOccurred(.success)
// Error — connect / test failed
UINotificationFeedbackGenerator().notificationOccurred(.error)
// Selection — model change, chip taps
UISelectionFeedbackGenerator().selectionChanged()
```

Call `.prepared()` on the generator *before* the action that will fire it (e.g. on `onAppear` of the composer), not inside the tap handler. There is no in-app haptics toggle (README does not define one); the system Haptics setting governs. Do not add a toggle in Settings › Appearance.

### 3.5 Reduce Motion & Reduce Transparency fallbacks

Read both environments once, at the container level:

```swift
@Environment(\.accessibilityReduceMotion) private var reduceMotion
@Environment(\.accessibilityReduceTransparency) private var reduceTransparency
```

| Animation | Reduce Motion fallback | Reduce Transparency fallback |
|---|---|---|
| Idle ↔ card morph | Crossfade 0.15 s easeInOut, no scale | Solid `groupedCard` fill, no glass |
| Solid-button glyph morph | Instant glyph swap | Solid `primaryActionFill` (already solid) |
| Chip → menu | Fade in 0.15 s, no scale | Solid `rgba(255,255,255,.92)` / dark `rgba(44,46,51,.92)` menu |
| Sidebar drag | Push (slide without overshoot) or crossfade; drag still works, settle is instant | Solid `sidebarBackground` drawer, no scrim blur |
| Caret pulse | Static caret, full opacity | — |
| Thinking chevron | Static chevron; label "Thinking…" carries the state | — |
| Orb breathing / sheen / RMS pulse | Static orb at 1.0; status text carries the state (G-17) | Orb unchanged (it is not glass) |
| Waveform | Static bars at last height; timer + label carry the state | Bar (already solid) |
| Shake (max attachments) | No shake; show "4 attachments" text | — |
| All springs | Replace with `Animation.easeInOut(duration: 0.15)` or instant | — |

Reduce Transparency rule for *all* glass: swap `.glassEffect` for a solid fill (`groupedCard` for composer/chips, `sheet` for menus) with a 1 pt `separator` border. Text on glass always uses `textPrimary` when Reduce Transparency is on (secondary-on-glass is only safe on tinted glass, §4.1). These fallbacks must be tested with both toggles on in Settings › Accessibility — not assumed.

---

## 4. Accessibility & Contrast Blueprint

### 4.1 Contrast verification — dark, light, and the iOS 27 glass slider

WCAG 2.2 AA: normal text ≥4.5:1, large text (≥18 pt, or ≥14 pt bold) ≥3:1, UI components / dots ≥3:1. All ratios below were computed from the hex values in §2 (relative luminance, WCAG formula).

**Dark mode (verified):**

| Pair | Ratio | Verdict |
|---|---|---|
| `#F2F2F4` on `#0E0F11` | 17.15:1 | ✅ |
| `#9A9CA3` on `#0E0F11` | 6.99:1 | ✅ |
| `#7C7E86` on `#0E0F11` | 4.74:1 | ✅ (background only) |
| `#7C7E86` on `#1C1D20` | 4.16:1 | ❌ — use secondary on cards (§2.3) |
| `#FF6961` on `#0E0F11` | 6.80:1 | ✅ |
| `#E8A33D` on `#0E0F11` | 8.89:1 | ✅ |
| `#34C759` on `#0E0F11` | 8.64:1 | ✅ |
| All 6 tile glyphs on their dark tiles | 6.02–8.36:1 | ✅ |

**Light mode (verified):**

| Pair | Ratio | Verdict |
|---|---|---|
| `#1C1D20` on `#F7F7F8` | 15.74:1 | ✅ |
| `#5A5C63` on `#F7F7F8` | 6.24:1 | ✅ |
| `#6E7076` on `#F7F7F8` | 4.62:1 | ✅ (background only) |
| `#6E7076` on `#EDEEF0` | 4.26:1 | ❌ — use secondary on cards (§2.3) |
| `#B42318` on `#FFFFFF` | 6.57:1 | ✅ |
| `#8A5A00` on `#F7F7F8` | 5.54:1 | ✅ |
| `#067647` on `#F7F7F8` | 5.32:1 | ✅ |
| All 6 tile glyphs on their light tiles | 5.37–9.50:1 | ✅ |

**Glass clear vs tinted (iOS 27 slider) — the worst case is clear glass over a bright surface.** At the *clear* end, glass is mostly the content behind it: a white photo or a `#FFFFFF` card behind the composer makes `textSecondary` (`#9A9CA3` dark / `#5A5C63` light) fall below 4.5:1. At the *tinted* end, glass is mostly its own fill and secondary passes. Rules that hold at both ends:

1. **Glass labels use `textPrimary` by default** (composer placeholder, chip name, banner text, menu row titles). Secondary on glass only for captions ≥13 pt *and* only when the glass is tinted or Reduce Transparency is on (solid fill).
2. **Glass glyphs** (icon-only buttons) use `#C7C8CD` (dark) / `#3A3C42` (light) — ≥3:1 against both clear-over-white and tinted glass.
3. **Never put secondary text on clear glass over a generated image** (the image card sits directly behind the composer in image mode). The image-mode chip and "Jump to latest" pill use `textPrimary`.
4. **Test both ends on a device:** set the iOS 27 glass slider to fully clear, open a chat with a bright generated image, and check the composer + chip; then fully tinted and re-check. A simulator screenshot at the default slider position proves nothing.

### 4.2 VoiceOver focus flow & custom actions

**Labels (verbatim from the canvas — do not paraphrase):** "Model: Qwen3 Coder. Change model", "Dictate", "Send", "Start live voice", "Cancel dictation", "Stop and put the words in the message box", "Stop and send", "Mute microphone", "End live voice", "Pause", "Search chats", "New chat", "Close sidebar", "Settings", "Copy code", "Hide sidebar", "Retry", "Retrying in 8 s". Every icon-only button gets a label; every decorative element (orb, waveform, avatars) is `accessibilityHidden(true)` or labelled by its text equivalent.

**Focus order (per surface):**

| Surface | Focus order on appear |
|---|---|
| Home | Greeting → status line → idle composer field |
| Focused composer | Text field → `+` → model chip → mic → solid button |
| Model menu | Current-model row first, then rows in order, then footer rows ("Edit names and icons", "Voice, dictation and images") |
| Sidebar | Search → New chat → Family library → filter segmented → day groups (newest first) → homelab status → account/Settings |
| Dictation bar | × Cancel → waveform (labelled "Listening · Whisper Turbo, 0:12") → ✓ Insert → ↑ Send now |
| Live voice | Status label → captions → Mute → Pause → End |
| Message menu | First action (Copy) → remaining actions in board order → Delete last |

**Custom actions** (`.accessibilityAction(named:)` / `accessibilityAction`): expose the long-press menu as VoiceOver actions on the message itself, so VoiceOver users never need the gesture:

- **Assistant reply:** Copy, Select text, Read aloud (only when a read-aloud model exists, G-18b), Share…, Regenerate, Try another model, Branch into new chat, Delete.
- **User bubble:** Copy, Edit, Share… (no Regenerate — G-06c).
- **Model chip:** "Change model" (opens menu), "Edit names and icons" (opens Settings › Models).
- **Dictation bar:** Cancel, Insert, Send now.
- **Live voice:** Mute / Unmute, Pause / Resume, End, "Interrupt" (announces that speaking interrupts playback).
- **Sidebar row:** Open chat, "Mark as private" (owner only), Delete.

**Rotor:** expose chat messages, sidebar day groups, and model rows as rotor entries (headings) via `accessibilityRotor` where supported; the fallback is the heading + custom-action pattern above. Streaming announcements: post `UIAccessibility.post(notification: .announcement, argument:)` only on state changes ("Reply finished", "homelab isn't answering", "Transcribing…"), never per token. The offline banner's full error text goes in the accessibility label (G-19b) — the visible text is truncated to one line.

### 4.3 Dynamic Type — what scales freely, what caps

Map every size to a text style (README §Visual system); never hard-code a point size for text. Use `@ScaledMetric` for the few fixed-but-scaling metrics (chip height, tile size).

| Element | Style | Scales freely to AX5? | Cap / behaviour |
|---|---|---|---|
| Message body | `.body` (17/25) | ✅ | Reflows; user bubble max-width 280/460 pt holds |
| Greeting | `.title` (30 semibold) | ✅ to AX3, then caps | At AX4–AX5 the greeting wraps to 2 lines and the home layout scrolls; never shrink below `.title` |
| Large title | `.largeTitle` (34) | ✅ | — |
| Sheet title | `.title2` (22) | ✅ | — |
| Rows | `.callout` (16) | ✅ | Row height grows; 44 pt minimum target preserved |
| Secondary | `.subheadline` (15) | ✅ | Truncates at one line in status lines only |
| Captions | `.footnote` (13) | ✅ to AX3, then caps | At AX4+ captions use `.subheadline` instead of shrinking |
| Model IDs / code | SF Mono 11–13 | ❌ caps at AX3 | Truncate at one line (chip 190 pt, menu rows); code block scrolls horizontally, never wraps |
| Chip (36 pt) | — | ❌ | Height grows via `@ScaledMetric` to 44 pt max; name truncates, tile stays 26 pt |
| Icon tiles (26/32/64 pt) | — | ❌ fixed | Tiles never scale; glyph stays centred |
| Orb (160 pt) | — | ❌ fixed | Status text scales; orb stays 160 pt |
| Dictation timer / waveform | — | ❌ | Timer uses `.footnote` (caps at AX3); waveform bars fixed |
| Touch targets | — | ✅ | ≥44 pt at *every* content size; bottom row never wraps (card grows instead) |

Implementation rules: `.font(.body)` not `.font(.system(size: 17))`; `.minimumScaleFactor(0.8)` + `.lineLimit(1)` on chip and status lines; `.fixedSize(horizontal: false, vertical: true)` on text that must wrap; check `contentSizeCategory` only for the greeting/home scroll decision — do not branch on it elsewhere. Test at AX1, AX3, and AX5 with VoiceOver on: no clipped text, no overlapping bottom row, no unreachable controls.


---

## 5. Open Decisions Summary for David

Nothing in this section blocks coding. Each decision has a **recommended default** that is already baked into the spec above, a one-line reason, and the exact place to flip it. Build with the defaults; change them when David says so. (Sources: README §Name and app icon, §Open questions; `R5-names.dc.html`, `R5-icons.dc.html`, `R5-dither.dc.html`, `Icon.dc.html`, `icons/dither/make.py`.)

### 5.1 App name

| Candidate | Evidence | Verdict |
|---|---|---|
| **Homestead** | `R5-names`: "No AI chat app found by this name"; subtitle "Private AI from your homelab" | ✅ **Recommended** |
| Porch | `R5-names`: "No AI chat app found by this name"; subtitle "Your AI, kept at home" | Strong second — pairs with the porch-light icon |
| Local AI Chat | `R5-names`: "Several apps already use this name" | ❌ Working name only (repo name) |
| Hearth | `R5-names`: "Taken by a local AI chat app" | ❌ Do not use |

**Default to build with:** display name **"Homestead"**, App Store subtitle **"Private AI from your homelab"** (30 characters max, as drawn). Keep the bundle ID / repo name `local-ai-chat` unchanged until David confirms — renaming the bundle ID later is a one-line Info.plist change, renaming the display name is a string. **Flip cost:** `CFBundleDisplayName` + the home greeting's app reference only. No code depends on the name.

### 5.2 App icon direction

| Direction | Source | Notes |
|---|---|---|
| **Lantern (dithered)** | `R5-dither`: 64 px grid, 8×8 Bayer ordered dither, six-tone warm palette (`#1B120B → #FBE7A1` in `make.py`) | ✅ **Recommended primary** — reads at 60 px, warm, on-brand with "homelab" |
| One-bit (dithered) | `R5-dither`: two tones (`#1B120B`, `#F2C14E`) | Recommended for the **tinted** appearance (simplest flat glyph) |
| Porch light (vector) | `Icon.dc.html` `porch` variant | Strong second; pairs with the name "Porch" |
| Glass | `Icon.dc.html` `glass` variant | Matches Quiet Glass exactly; best dark-mode variant |
| Pencil / Chalk / Clay | `Icon.dc.html` | Hand-drawn feel; pencil/chalk need grain handling in Icon Composer |

**Default to build with:** **Lantern** for light + dark appearances, **One-bit** for tinted, **Glass** as the dark-mode variant if Icon Composer needs a separate dark asset. Build with Icon Composer; keep a simple flat version of the glyph for tinted/clear styles (README). **Flip cost:** replace the icon asset set only — `icons/dither/make.py` regenerates all seven dithered candidates (`python3 make.py out`). Until David picks, ship the placeholder icon (README) — do not block the build on this.

### 5.3 "Allow private chats" — default ON

**Recommended default: ON.** Private chats are the privacy promise of the app ("Your chats go to homelab and your iCloud. Nowhere else."), and the owner can turn it off in Family library in one tap. Defaulting it off would hide a headline feature behind a setting nobody finds. **Where it lives:** a single `allowPrivateChats` flag on the shared library record (owner's private database, zone-wide `CKShare` — README §Family library); private chats themselves go in the second, unshared zone. **Flip cost:** one switch default in the Family library screen (G-12) + the private-zone creation gate. No schema change.

### 5.4 Who can edit model names and icons — owner only

**Recommended default: owner only.** Model display settings live in the family library (README §Models), so everyone *sees* the same names and icons — but editing is gated to the library owner (the `CKShare` owner). Family members editing names/icons would churn the shared library and break the "one library, one look" promise. **Where it lives:** the model editor (G-11) checks `isLibraryOwner` (from the `CKShare` participant role) and disables Save with the banner "Only the library owner can change names and icons." **Flip cost:** relax the gate to "Chat permission holders" — one condition in the editor; the stored data model does not change.

### 5.5 Read aloud / live voice voices — per-person

**Recommended default: per-person voice preference, library-wide model list.** Which *model* can read aloud / do live voice is a capability fact (shared, from `/v1/models` + overrides). Which *voice* a person hears is a personal preference — stored per-device (`UserDefaults` / Keychain-adjacent, never synced, like API keys). This matches the README's "never shared" rule for per-device secrets and avoids one family member's voice choice overriding another's. **Where it lives:** voice picker in Settings › Voice and dictation, keyed by device, not by library record. **Flip cost:** move the voice preference into the shared library record — one storage change, no UI change.

### 5.6 Start coding now — defaults checklist

| Decision | Default baked in | Flip point |
|---|---|---|
| App name | "Homestead" / "Private AI from your homelab" | `CFBundleDisplayName` |
| App icon | Lantern (light/dark) + One-bit (tinted) | Icon asset set; `icons/dither/make.py` |
| Private chats | ON | Family library switch default |
| Model name/icon editing | Owner only | `isLibraryOwner` gate in model editor |
| Voice preference | Per-person (per-device) | Settings › Voice and dictation storage |
| Appearance | Match iPhone (system) | Settings › Appearance segmented control |
| Glass clarity | Follows iPhone (read-only display) | Settings › Appearance (G-09) |
| Live voice surface | Always dark `#050506` | `liveVoiceBackground` token (§2.1) |

**Residual open items (not David decisions, do not block):** Core Data vs `CKSyncEngine` for the family library (README §Family library — decide before the model layer); stock `Menu` vs custom popover for the model menu (this guide resolves it: custom, §3.3.3); SF Symbol for the default robot icon (README §Models — check in the SF Symbols app, custom SF-style symbol if none fits).

