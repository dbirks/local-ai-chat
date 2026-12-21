# Self-hosted iOS chat client: design handoff

Last updated: 2026-12-21 (after design round 5). Owner: David. Repo: `dbirks/local-ai-chat`. Status: **app design approved**, ready to build; **name and app icon still open** (see [Name and app icon](#name-and-app-icon-round-5-open)). This folder lives at `design/handoff/`. Keep it in sync with the claude.ai "dev" project doc `claude/ios-chat-client-design-handoff.md`.

The original brief is [`docs/DESIGN_BRIEF.md`](../../docs/DESIGN_BRIEF.md). Where this file is more specific, this file wins.

This is the brief for the coding agent. It says what David decided, what each screen shows and does, the rules behind the adaptive composer, how family sharing works, the visual tokens, and what to watch out for while building. It is a design handoff, not an implementation plan.

## Start here

1. Open the design canvas and click through it in **Play**: https://claude.ai/artifact/JJ6vFuqwD5KhTEHV4rHChc. It has five pages, one per round. **Rounds 3 and 4 are the target design**; round 2 holds a few screens that still apply (listed below); round 1 is history; round 5 is name and icon exploration. If you can't open the canvas, the pictures in `screens/` show every board.
2. Read [Decisions](#decisions), then [Screens](#screens).
3. For exact colours, sizes and copy, read the canvas source in `canvas/` (an HTML-like design format). Use it as reference only; don't import it. The canvas uses Inter as a stand-in because SF Pro can't load there. **The app uses the system font (SF Pro / SF Mono).**
4. Start from [Build order](#build-order).

## Decisions

- **R1:** three directions drawn: A Quiet Glass (dark, minimal), B Home Base (light, list-first), C Reader (black, serif). **A chosen.** Reader was rejected.
- **R2:**
  - The model moves off the top bar. Tap "Ask anything" and the composer opens into a card with a **model chip** underneath, like the Claude and ChatGPT apps.
  - Image mode is a **chip floating above the composer**.
  - The sidebar is designed.
  - Per-chat and per-space sharing was drawn, then **replaced in R3**.
- **R3:**
  - **One family library**: share the whole library with family through iCloud, and everyone sees every chat.
  - **Models settings**: every model from `/v1/models` gets an editable **display name**, an **icon** (default: a robot), a colour, and capability overrides.
  - The model chip shows icon plus display name.
- **R4:**
  - New screens: first-run setup, dictation, live voice, long-press menu, offline and partial-failure states, iPad.
  - **The word "Tailscale" doesn't appear in the UI.** Assume the server is reachable. The one exception is a quiet hint on the setup screen ("Works over Tailscale or your home network…").
  - **Light mode isn't designed.** Use system semantic colours so it works; the setting lives in Settings › Appearance ("Match iPhone").

## Platform

- **SwiftUI, iOS 26 or later**, iPhone and iPad. iOS 27 is current.
- **Liquid Glass only on floating controls** (top buttons, composer, chips, banners, menus), never on the conversation itself. Use the system glass (`.glassEffect`, `GlassEffectContainer`) and don't draw your own blur.
  - iOS 27 lets people set how clear or tinted the glass is with a slider in Settings › Appearance, so check that text on glass stays readable at both ends.
- Open source friendly. **No analytics or telemetry, ever.** No servers of ours in the middle: data goes only to the user's server and their iCloud.

## Backend contract

One base URL (an OpenAI-compatible gateway such as LiteLLM, LocalAI or a reverse proxy), with an optional API key, optional custom headers, and an optional per-address "trust self-signed certificate" setting.

| Feature | Endpoint | Required |
|---|---|---|
| Model list | `GET /v1/models` (+ optional `GET /model/info` for capabilities) | yes |
| Chat, vision | `POST /v1/chat/completions` (SSE streaming, Markdown, code, reasoning blocks) | yes |
| Dictation | `POST /v1/audio/transcriptions` | no |
| Read aloud | `POST /v1/audio/speech` | no |
| Live voice | `/v1/realtime` (WebSocket) | no |
| Images | `POST /v1/images/generations` | no |

**Capability detection:**
1. Classify each model from `/model/info` when the server provides it.
2. Otherwise guess from the ID (`whisper*` → dictation, `kokoro*`/`tts*` → read aloud, `flux*`/`sd*` → images, `*embed*` → Hidden).
3. The user can override anything in Settings › Models.

**A feature's controls appear only when a model for it exists and its endpoint answers. Never show disabled or dead buttons.**

## Screens

Board names are the canvas file names. "Final" means build this.

| # | Screen | Board(s) | Notes |
|---|---|---|---|
| 1 | New chat (empty) | `R2-home` | Sidebar button top left. Greeting plus a server/model status line. Optional "Pick up where you left off" card. Idle composer. |
| 2 | Composer focused | `R3-focused` | Card: text on top; bottom row **+ · model chip · mic · send**. Keyboard up. |
| 3 | Model menu | `R3-modelmenu` | Opened from the chip; the keyboard goes down. Rows: icon tile, display name, raw ID in small mono, a check on the current model. Footer: "Edit names and icons", "Voice, dictation and images". |
| 4 | Voice/dictation/images models | `A-models` (round 1) | Sheet with the chat list plus one row per other model type. Still valid as the target of "Voice, dictation and images". |
| 5 | Image mode | `R2-image` | "Create image ×" chip above the card; the model chip switches to the image model. The generated image is inline, with Save and Share. |
| 6 | Streaming reply | `A-chat` (round 1) | Collapsible "Thought for 14s", code block with copy, pulsing caret. The solid button becomes **Stop** while streaming. |
| 7 | Read aloud | `B-chat` (round 1), pattern only | A small player (play/pause, progress, ×) sits above the composer. Restyle it in Quiet Glass dark. |
| 8 | Sidebar | `R3-sidebar` | Search plus new chat; a "Family library" row with avatars → Family settings; Everyone / Mine / Images filter; chats by day, each with the starter's avatar; homelab status; account row with a gear → Settings. |
| 9 | Settings | `R3-settings` | Groups: homelab (Server, Models, Voice and dictation, Images), Sharing (Family library), App (Appearance, Privacy). |
| 10 | Settings › Models | `R3-models` | Grouped as Chat / Voice and images / Hidden; a refresh button re-reads `/v1/models`. |
| 11 | Edit a model | `R3-model-edit` | Name field, read-only ID, 9 icons plus "Choose a photo", 6 colours, switches for Vision / Tools / Reasoning (each labelled "Set by you" or "Found on homelab"), "Hide from the model menu". |
| 12 | Family library | `R3-family` | People with reachability status; "Fix" for anyone who can't reach the server; "Others can: Chat / Only read"; "Allow private chats"; "Stop sharing the library". |
| 13 | Joining (invitee) | `R3-join` | 1 Joined on iCloud ✓ · 2 Reach homelab [Test] · 3 Connect (address came with the invite, add a key if given). Read-only until connected. |
| 14 | First run: connect | `R4-setup` | Name, address, optional API key, Add a header, Trust a self-signed certificate, Connect. |
| 15 | First run: found | `R4-found` | "Connected · 38 ms", the features found, suggested display names (Edit), Start chatting. |
| 16 | Dictation | `R4-dictation` | × cancel · waveform · timer · ✓ insert into the field · ↑ send now. Label "Listening · Whisper Turbo". |
| 17 | Live voice | `R4-voice` | Full screen. Orb; status label (Listening / Thinking / Speaking); live captions; "Just start talking to interrupt"; mute, red end, pause; Transcript returns to the chat. |
| 18 | Long-press a reply | `R4-msgmenu` | Copy, Select text, Read aloud, Share · Regenerate, Try another model ›, Branch into new chat · Delete. |
| 19 | Server not answering | `R4-offline` | Glass banner "homelab isn't answering · Retrying in 8 s · Retry". Typing still works; queued messages say "Sends when homelab is back". Mic and live voice hide. |
| 20 | One feature down | `R4-partial` | The mic disappears; a dismissible notice explains it; chat works as normal. |
| 21 | iPad landscape | `R4-ipad` | Sidebar always open (320 pt), chat in a centred 680 pt column, the composer always shown as the open card. |

**Superseded, don't build:** round 1 B and C; `R2-share`, `R2-shared`, `R2-join`, and Spaces in `R2-sidebar` (replaced by the family library); `R2-modelmenu`, `R2-focused` (replaced by R3).

## The composer

The idle composer is one line. Focused, it becomes a card. Controls appear only for features the server has.

| Server has | Idle | Focused |
|---|---|---|
| Chat only | field | field + **model chip** + Send (appears only when there's text) |
| + Dictation | mic inside the field | mic in the bottom row, next to Send |
| + Images or vision | **+** circle on the left (menu: Create image, Photo, File) | + in the bottom row |
| + Live voice | solid button = **Live voice** when the field is empty | the same solid button morphs to **Send** as soon as there's text |
| Everything | + · field (mic) · solid button | + · chip · mic · solid button |

- **Never more than three things in the idle row.**
- With only one chat model, the chip shows its name but no menu.
- While a reply streams, the solid button is **Stop**.
- Image mode: a "Create image ×" chip above the card, and the model chip shows the image model.
- Long display names truncate inside the chip (max about 190 pt). The chip always leads with the icon tile.

## Models: display names and icons

- Stored per raw model ID:
  - `displayName`
  - `icon`: one of robot, sparkle, eye, code, bolt, leaf, cube, mountain, flame, or a photo
  - `color`: gray, purple, blue, teal, green, orange
  - capability overrides (vision, tools, reasoning)
  - `hidden`
- **Defaults:**
  - A model nobody has renamed shows its raw ID and the gray robot icon.
  - The first-run screen suggests names by tidying the ID, e.g. `qwen3-27b-instruct-2507-q4_k_m` → "Qwen3 27B". Drop the quantisation and date suffixes and title-case the family.
- These settings live **in the family library**, so everyone sees the same names and icons.
- Icon tile colour pairs (tile background / glyph):

| Colour | Background | Glyph |
|---|---|---|
| Gray | `#2A2C31` | `#C7C8CD` |
| Purple | `#2E2547` | `#B79CFF` |
| Blue | `#1B2A44` | `#7AA7FF` |
| Teal | `#173B36` | `#5EE0B4` |
| Green | `#22361F` | `#8FD16A` |
| Orange | `#3B2A17` | `#F0A050` |

- Glyphs should be **SF Symbols**. Likely matches, to check in the SF Symbols app: `sparkles`, `eye`, `chevron.left.forwardslash.chevron.right`, `bolt`, `leaf`, `cube`, `mountain.2`, `flame`, `camera`. If there's no good robot symbol, make a custom SF-style symbol for the default.

## Family library (iCloud sharing)

What David wants: **one library shared with the family**. Everyone sees every chat and image and can keep chatting. Optionally, people can have private chats.

How it maps to CloudKit:
- Put all library data in **one custom record zone** in the owner's private database, and share it with a **zone-wide `CKShare`** (`CKShare(recordZoneID:)`). Participants see it in their shared database.
- **Private chats** go in a second, unshared zone in each person's own private database.
- **SwiftData + CloudKit doesn't support sharing** (it is private-database only, and WWDC26 added nothing). Use **Core Data with `NSPersistentCloudKitContainer`** (private and shared stores) or **`CKSyncEngine`** with your own local store. Decide this before writing the model layer.
- Shared: chats, messages, images, model display settings, the server's **address and name**.
- **Never shared or synced:** API keys and custom header values. Keep them in the Keychain on each device. Each participant enters their own key if the server needs one.
- Invites use the system sharing sheet (`UICloudSharingController` or the SwiftUI equivalent). The owner manages people and permissions ("Chat" = read-write, "Only read" = read-only).
- Participants can read as soon as they accept the invite. Sending needs a working connection to the server, which is why joining has the Reach and Connect steps.
- Developer-forum threads report CloudKit sharing bugs on iOS 26 (invites not opening apps, empty owner names). **Test invite acceptance on real devices with two Apple IDs early.**

## Connection and error states

| State | What the user sees |
|---|---|
| Server unreachable | Glass banner under the top bar with Retry and an automatic retry countdown. Composer works; messages queue and show "Sends when homelab is back". Hide mic, live voice and image mode. |
| One feature failing (e.g. transcription 5xx or timeout) | Hide that feature's control; show a one-time dismissible notice; everything else works. Check again in the background and bring the control back silently. |
| Self-signed certificate rejected | On the setup screen, an inline error offering the "Trust a self-signed certificate" switch. |
| Invitee can't reach the server | Their "Reach homelab" step stays open; the owner sees an amber dot and "Fix" in Family library. |

## Visual system (dark; light via semantic colours)

| Token | Value |
|---|---|
| Background | `#0E0F11` (live voice `#050506`) |
| Grouped card | `#1C1D20` · in sheets `#222327` · sheet `#18191C` |
| Raised fill (user bubble, chips) | `#26282C` / `rgba(255,255,255,.08)` |
| Separator | `#2A2C31` |
| Text | primary `#F2F2F4`, secondary `#9A9CA3`/`#A6A8AE`, tertiary `#7C7E86`/`#8E9097` |
| Primary action | white button `#F2F2F4` with `#0E0F11` glyph (Send, Live voice, Connect) |
| Status | ok `#34C759`, warning `#E8A33D`, recording/end `#FF453A`, destructive text `#FF6961` |
| Avatars | owner `#3A3C42`; others get a colour each (e.g. `#E8A33D`, `#7AA7FF`) |

- **Type (map to Dynamic Type):**
  - Message body 17/25 → `.body`
  - Large titles 34 → `.largeTitle`
  - Empty-state greeting 30 semibold → `.title`
  - Sheet title 22 → `.title2`
  - Rows 16 → `.callout`
  - Secondary 15 → `.subheadline`
  - Captions 13 → `.footnote`
  - Model IDs and code: SF Mono, 11–13
- **Sizes:**
  - Touch targets ≥ 44 pt; top glass buttons are 44 pt circles
  - Idle composer 52 pt tall, radius 26; solid button 52 pt
  - Focused card radius 26
  - Chip 36 pt; icon tile 26 pt in the chip, 32 pt in lists, 64 pt in the editor (radius about 28%)
  - Sheet corner radius 34; grouped cards 16; list rows 50–54 pt
- **Motion:**
  - Idle → card and voice ↔ send morph with glass morphing (`GlassEffectContainer`, matched geometry)
  - Streaming caret pulse, recording dot, voice orb "breathing"
  - **Respect Reduce Motion** (no pulsing; show state as text)
- **Haptics:** light on send, selection on model change, success when setup connects.

## Copy rules

- Don't say "Tailscale" in the UI except the one setup hint. Say "homelab" (the server's name), "reach", "connected".
- Plain verbs: "Create image", "Try another model", "Branch into new chat", "Sends when homelab is back".
- Privacy line used in Settings: "Your chats go to homelab and your iCloud. Nowhere else."

## Things to watch while building

- **Model menu:** the stock SwiftUI `Menu` may not show coloured icon tiles or two-line rows as drawn. Check early. If it can't, use a custom glass popover anchored to the chip.
- **Sidebar:** the slide-over drawer on iPhone is custom (ChatGPT-style), not a stock pattern. On iPad, use `NavigationSplitView` with the sidebar always visible.
- **Keyboard and streaming:** keep the newest content pinned above the composer while streaming, unless the user has scrolled up; if they have, show a "jump to latest" button. The composer card sits on top of the keyboard.
- **Dictation:** `/v1/audio/transcriptions` isn't streaming. After ✓ or ↑, show a short "Transcribing…" state in the field.
- **Live voice:** connect over WebSocket, use full-duplex audio with echo cancellation, and stop playback immediately when the user starts talking.
- **VPN:** iOS runs one VPN at a time. Someone whose phone is already on another VPN loses Tailscale while it's on; the Reach step's **Test** button is how they find out.
- **Self-signed certificates:** trust them only for the configured host, and pin the certificate after the user accepts it.
- **Accessibility:** VoiceOver labels on every icon-only button (the canvas source has them), Dynamic Type everywhere, text contrast ≥ 4.5:1, Reduce Transparency/Motion respected.

## Build order

1. App shell, setup screens (14, 15), Settings › Server; model list and capability detection against a **fake OpenAI-compatible server** (a small local mock) and then the real homelab.
2. Chat: streaming, Markdown, code, reasoning blocks; the composer in all states; model chip and menu; Models settings and editor.
3. Sidebar, search, iPad split view.
4. Optional features: dictation, read aloud, images, live voice; plus the error states.
5. Family library: decide Core Data vs CKSyncEngine, the zone-wide share, joining, private chats. Test with two Apple IDs.
6. TestFlight on David's phone; review the motion on a real device.

## Name and app icon (round 5, open)

**Nothing is chosen yet.** Use "Local AI Chat" (the repo name) as the working display name, and use a placeholder icon until David picks one.

- **Names explored:**
  - Homestead and Porch: no AI chat app found under either name.
  - Local AI Chat: several App Store apps already use this exact name.
  - Hearth: taken by an on-device local AI chat app.
- **Icon directions (vector):** pencil on paper, chalk on slate, clay, porch light, glass. They're drawn in `canvas/Icon.dc.html`, and the board is `canvas/R5-icons.dc.html`.
- **Icon directions (dithered, warm yellows):** lantern, lit window, harvest moon, sunset bubble, one-bit, candle, fields.
  - The 1024 px PNGs are in `icons/dither/`, and `icons/dither/make.py` regenerates them (64 px grid, 8×8 Bayer ordered dither, six-tone warm palette; one-bit uses two tones). Run `python3 make.py out`; it needs numpy and Pillow.
  - The board is `canvas/R5-dither.dc.html`.
- **When an icon is chosen:** the final set needs the 1024 px light icon plus dark and tinted versions (iOS 26 icon appearances). Build it with Icon Composer, and keep a simple flat version of the glyph for the tinted and clear styles.

## Open questions for David

- Is "Allow private chats" on by default?
- Does anyone besides the owner get to edit model names and icons?
- Should read aloud and live voice voices be per-person or library-wide?

## Files in this folder

| Path | What it is |
|---|---|
| `README.md` | This handoff. |
| `canvas/*.dc.html`, `canvas/canvas.json` | Canvas source for rounds 1–5. Board names match the Screens table. Reference only. |
| `screens/*.png` | Pictures of every board. They were rendered in a sandbox without SF Pro, so text shows in a stand-in font, and the grey labels are board names, not part of the design. File names say which boards each picture holds. |
| `icons/dither/` | The seven dithered icon candidates (1024 px PNG) and `make.py`, which generates them. |
