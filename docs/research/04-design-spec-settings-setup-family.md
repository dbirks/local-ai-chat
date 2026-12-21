# Design specification — settings, setup, family sharing & connection states

## 0. Scope, sources, and interpretation

This is an implementation specification for Screens **8, 9, 10, 11, 12, 13, 14, 15, 19, and 20**. The authoritative sources are `design/handoff/README.md` and the ten canvas files listed below; the corresponding rendered boards were also inspected:

| Screen | Canvas | Rendered board |
|---|---|---|
| 8 — Sidebar | `design/handoff/canvas/R3-sidebar.dc.html` | `design/handoff/screens/r3-model-edit-sidebar-family-join.png` |
| 9 — Settings | `design/handoff/canvas/R3-settings.dc.html` | `design/handoff/screens/r3-focused-modelmenu-settings-models.png` |
| 10 — Models | `design/handoff/canvas/R3-models.dc.html` | `design/handoff/screens/r3-focused-modelmenu-settings-models.png` |
| 11 — Edit model | `design/handoff/canvas/R3-model-edit.dc.html` | `design/handoff/screens/r3-model-edit-sidebar-family-join.png` |
| 12 — Family library | `design/handoff/canvas/R3-family.dc.html` | `design/handoff/screens/r3-model-edit-sidebar-family-join.png` |
| 13 — Join | `design/handoff/canvas/R3-join.dc.html` | `design/handoff/screens/r3-model-edit-sidebar-family-join.png` |
| 14 — First-run connect | `design/handoff/canvas/R4-setup.dc.html` | `design/handoff/screens/r4-setup-found-dictation-voice.png` |
| 15 — First-run found | `design/handoff/canvas/R4-found.dc.html` | `design/handoff/screens/r4-setup-found-dictation-voice.png` |
| 19 — Offline | `design/handoff/canvas/R4-offline.dc.html` | `design/handoff/screens/r4-msgmenu-offline-partial.png` |
| 20 — One feature down | `design/handoff/canvas/R4-partial.dc.html` | `design/handoff/screens/r4-msgmenu-offline-partial.png` |

**Source convention.** Canvas dimensions are 390 × 844 points at the design reference size. HTML `px` values below are therefore specified as SwiftUI points. The canvas uses Inter and JetBrains Mono only as stand-ins; the app must use SF Pro and SF Mono. Rendered board labels are not product copy. Strings below are verbatim canvas copy unless explicitly marked **proposed implementation copy**. Behavior required by the handoff but absent from a static board is identified rather than silently presented as drawn design.

### Global visual tokens

| Token | Value / SwiftUI mapping |
|---|---|
| Background | `#0E0F11`; use semantic colors so light mode also works |
| Sidebar background | `#16171A` |
| Grouped card | `#1C1D20`, radius 16 |
| Sheet card | `#222327`, radius 16 |
| Sheet background | `#18191C`, top corner radius 34 |
| Raised fill / user bubble | `#26282C` or `rgba(255,255,255,.08)` |
| Search / top glass fill | `#24262A`; glass controls use `.glassEffect` / `GlassEffectContainer`, not a hand-drawn blur |
| Separator | `#2A2C31`; editor separator is `#2C2E33` |
| Primary text | `#F2F2F4` |
| Secondary text | `#9A9CA3` or `#A6A8AE` |
| Tertiary text | `#7C7E86` or `#8E9097` |
| Unselected segmented text | `#C7C8CD` |
| Selected segment | Background `#45474D`, text `#F2F2F4` |
| Primary action | Background `#F2F2F4`, glyph/text `#0E0F11` |
| OK / connected | `#34C759` |
| Warning / unreachable | `#E8A33D` |
| Destructive text | `#FF6961` |
| Recording / end | `#FF453A` (not a target screen, but part of the shared token set) |
| Type | Message/body `.body` (17/25); large title `.largeTitle` (34); empty greeting `.title` (30 semibold); sheet title `.title2` (22); rows `.callout` (16); secondary `.subheadline` (15); captions `.footnote` (13); model IDs/code SF Mono 11–13 |
| Touch targets | At least 44 × 44 pt. A 36 pt visual gear/dismiss button gets a 44 pt hit area; do not shrink the accessible target to its drawn circle |
| Cards / rows | Grouped cards 16 pt radius; standard list rows 50–54 pt; editor rows 46 pt and the Hidden summary row 46 pt are explicit exceptions |
| Icon tiles | 32 pt in model lists (radius about 9); 30 pt in Settings/found capability rows (radius 8); 64 pt in the model editor (radius 18); 26 pt in composer chips |
| Sheets / floating controls | Sheet radius 34; glass top buttons 44 pt circles; composer 52 pt high, radius 26; chips 36 pt |

### Icon color pairs

| Color name | Tile background | Glyph / swatch |
|---|---|---|
| Gray | `#2A2C31` | `#C7C8CD` |
| Purple | `#2E2547` | `#B79CFF` |
| Blue | `#1B2A44` | `#7AA7FF` |
| Teal | `#173B36` | `#5EE0B4` |
| Green | `#22361F` | `#8FD16A` |
| Orange | `#3B2A17` | `#F0A050` |

### Shared accessibility rules

- Every icon-only control needs an accessible label; use the exact labels inventoried in each screen section. Decorative SVGs/SF Symbols must be hidden from VoiceOver.
- Use Dynamic Type throughout. Do not hard-code the canvas's font metrics as maximum heights; allow rows to grow while preserving the reference-size minimums.
- Text contrast must be at least 4.5:1. Respect Reduce Transparency and Reduce Motion. Status must also be conveyed by text, not color alone.
- The canvas files contain **no explicit accessibility hint attributes** (`aria-describedby` or equivalent). Thus there are no canvas-supplied hints to copy. Visible secondary text should be included in the accessible description where useful. Any additional hint below is marked proposed, not canvas-approved.
- Segmented controls use a radio-group semantic and expose selected state; switches expose on/off value. Banner/status regions use a polite live region, but do not announce every backoff tick.

## 1. Screen 8 — Sidebar

**Source:** `R3-sidebar.dc.html`; rendered board `r3-model-edit-sidebar-family-join.png`.

### Layout hierarchy and navigation

Use a custom iPhone drawer, not a stock sidebar: a 322 pt-wide navigation panel over the chat screen, with the chat panel beginning at x = 322 and a left corner radius of 40. Add a `rgba(0,0,0,.4)` scrim behind the drawer. The drawer has 58 pt top padding, 12 pt left padding, 10 pt right padding, and 34 pt bottom padding. On iPad, the related handoff rule is an always-visible 320 pt sidebar in `NavigationSplitView`; do not use the iPhone drawer there.

The panel is a vertical stack:

1. Search field and New chat button.
2. Family library summary card.
3. Everyone / Mine / Images segmented filter.
4. Scrollable chat groups.
5. Fixed bottom connection status and account/settings row.

Navigation: New chat opens Screen 1; a chat opens that conversation; Family library opens Screen 12; the homelab status row and gear open Settings (Screen 9). Close sidebar dismisses the drawer.

### Exact visible copy

| Element | Copy |
|---|---|
| Search placeholder | `Search everyone’s chats` |
| Family card title / subtitle | `Family library` / `Everyone sees every chat` |
| Filter labels | `Everyone`, `Mine`, `Images` |
| Day headings | `Today`, `Yesterday` |
| Today chats | `Systemd unit for llama-server`; `Dinners for next week`; `Science fair volcano ideas`; `Rack diagram for the blog` |
| Yesterday chats | `Spanish practice, ordering food`; `WSL2 disk keeps growing` |
| Connection status | `homelab` / `Connected · 10 models` |
| Account | `David` / `Library owner · iCloud` |

The first chat row is selected in the board with `rgba(255,255,255,.07)`. Other rows are transparent. Row titles truncate with an ellipsis rather than wrapping.

### Dimensions, colors, and avatars

- Search and New chat are 40 pt high; both have radius 20 and background `#24262A`. Search has a 17 pt magnifier in `#9A9CA3`; New chat has an 18 pt pencil-and-square glyph in `#F2F2F4`.
- The family card has a 12 pt top margin, minimum height 54, radius 12, background `#1E1F23`, 12 pt horizontal padding, and 10 pt gaps. Its title is 15 pt semibold; its subtitle is 12 pt `#9A9CA3`; its chevron is 14 pt `#7C7E86`.
- The family card shows three overlapping 26 pt avatars in D → S → A order, with the shared 11 pt corner radius (visually near-circle). Each has a 2 pt `#1E1F23` border and subsequent avatars overlap by 9 pt.
- The filter container has a 12 pt top margin, 2 pt padding, radius 11, background `#24262A`, and 2 pt gaps. Each segment is 30 pt high with radius 9. Everyone is selected; Mine and Images are unselected.
- Section labels are 13 pt `#8E9097`, with 14 pt top margin and 2 pt bottom margin. Chat rows have minimum height 44, 12 pt horizontal padding, 10 pt gap, and radius 12.
- Chat avatars are 22 pt circles with 10 pt bold initials. Owner/David uses background `#3A3C42` and glyph `#F2F2F4`; Sam uses `#E8A33D` with `#2A1800`; Alex uses `#7AA7FF` with `#08204A`.
- The bottom area has a 1 pt `#26282C` top border, 8 pt top padding, and 4 pt gaps. The connection dot is 8 pt green `#34C759` with 6 pt horizontal margins. The account avatar is 30 pt; the gear is a 36 pt visual circle with a 20 pt glyph and a 44 pt hit area.

### Filtering, grouping, and private chats

- Everyone shows all chats visible to the current participant. Mine shows only chats started by the current account. Images shows chats containing images, including generated images. Search applies within the selected filter and matches chat titles case-insensitively.
- Group by chat activity date: `Today`, `Yesterday`, then `Previous 7 Days` for the preceding seven days. For older chats, use `Previous 30 Days` and then `Older` (these older headings are **proposed implementation copy**, not drawn in the canvas). Sort each group newest first and omit empty groups.
- When private chats are enabled, a private chat gets a small `lock.fill` badge beside its title and the accessible label `Private chat` (**proposed implementation copy**; the sidebar canvas does not draw this badge). Private chats remain in the participant's own unshared iCloud zone.

### Exact accessibility labels / roles

| Canvas label or role | Element |
|---|---|
| `Close sidebar` | Dimmed chat area / close affordance |
| `Chats` | Navigation landmark |
| `Search chats` | Search text field |
| `New chat` | New-chat icon button |
| `Show chats from` | Filter radio group |
| `Settings` | Gear button |

The filter buttons expose `Everyone`, `Mine`, and `Images` as their accessible names and selected state. A proposed hint for New chat is `Starts a new chat`; it is not present in the canvas.

## 2. Screen 9 — Settings

**Source:** `R3-settings.dc.html`; rendered board `r3-focused-modelmenu-settings-models.png`.

### Layout hierarchy

Use a navigation screen with a custom 44 pt circular Back button at the upper left, followed by the 34/41 pt bold `Settings` large title (tracking −0.4 pt). Below it is a status line, then three grouped-card sections. A `Form` with custom section backgrounds and row insets is suitable; if stock List separators differ, use custom card rows to preserve the drawing.

The outer padding is 58 pt top, 16 pt horizontal, and 34 pt bottom. Cards use radius 16 and background `#1C1D20`. Rows have minimum height 50, 14 pt horizontal padding, 12 pt gaps, and 16 pt text. Separators are 1 pt `#2A2C31` and inset 56 pt from the left.

### Exact copy and row values

| Section / row | Leading label | Trailing value or detail |
|---|---|---|
| Status | green 7 pt dot + `homelab · connected` | — |
| homelab / Server | `Server` | `homelab.tail1a2b.ts.net` |
| homelab / Models | `Models` | `10 · 4 renamed` + chevron |
| homelab / Voice and dictation | `Voice and dictation` | `Whisper · Kokoro` |
| homelab / Images | `Images` | `Flux Schnell` |
| Sharing / Family library | `Family library` | `Shared with Sam and Alex` + chevron |
| App / Appearance | `Appearance` | `Match iPhone` |
| App / Privacy | `Privacy` | `No analytics, ever` |
| Privacy footer | `Your chats go to homelab and your iCloud. Nowhere else.` | 13/18 pt `#8E9097` |

Section labels are `homelab` (represented by the status line above the first card), `Sharing`, and `App`; labels are 13 pt `#8E9097`, with 18 pt top margin and 6 pt bottom margin, except the status line which is directly above the first card.

Each row has a 30 pt icon tile with radius 8 and a 17 pt glyph. Server is blue `#1B2A44` / `#7AA7FF`; Models is purple `#2E2547` / `#B79CFF`; Voice and dictation is teal `#173B36` / `#5EE0B4`; Images is orange `#3B2A17` / `#F0A050`; Family library is `#2B2417` / `#E8A33D`; Appearance and Privacy are gray `#2A2C31` / `#C7C8CD`. Trailing values are 15 pt `#9A9CA3`, truncated at a maximum width of 150 pt. The Family library row is 56 pt high and has a two-line title/subtitle.

Navigation: Server opens Settings › Server; Models opens Screen 10; Voice and dictation and Images open the model-type sheet; Family library opens Screen 12; Appearance and Privacy open their respective detail screens. Back returns to Screen 8.

### Accessibility

- Back button: exact label `Back`.
- Rows expose their visible title and trailing value as the accessible description; disclosure rows also expose “opens” as a proposed hint, not canvas copy.
- The green status dot is decorative. The text `homelab · connected` is the accessible status.

## 3. Screen 10 — Settings › Models

**Source:** `R3-models.dc.html`; rendered board `r3-focused-modelmenu-settings-models.png`.

### Header and layout

Use a grouped List/Form with a custom header and a 34/41 pt bold `Models` title with tracking −0.4 pt. The Back button and Refresh button are on the same row: each is a 44 pt circle, background `#24262A`, with a 1 pt `rgba(255,255,255,.1)` border. The subtitle is `10 found on homelab · checked just now` at 14 pt `#9A9CA3`.

The content uses section labels `Chat` and `Voice and images`, followed by a separate Hidden summary card. Cards have radius 16 and background `#1C1D20`. Model rows have minimum height 52, 14 pt horizontal padding, 12 pt gaps, and a 1 pt `#2A2C31` bottom separator. The Hidden card has a 16 pt top margin and a 46 pt row (an explicit exception to the usual 50–54 pt rows).

### Exact model rows

Each row contains a 32 pt icon tile (radius 9), a two-line text stack, and either a chevron or a kind label. The primary name is 16 pt; the raw ID is SF Mono 11 pt `#8E9097`, truncated with an ellipsis.

**Chat**

| Display name / primary text | Raw ID / secondary text | Icon and color |
|---|---|---|
| `Qwen3 27B` | `qwen3-27b-instruct-2507-q4_k_m` | sparkle, purple |
| `Qwen3 Coder` | `qwen3-coder-30b-a3b-instruct-q5_k_m` | code, orange |
| `Gemma 3 27B` | `gemma-3-27b-it-qat-q4_0` | eye, teal |
| `Llama 3.3 70B` | `llama-3.3-70b-instruct-iq3_xxs` | leaf, green |
| `mistral-small-3.2-24b-instruct-2506-q4_k_m` | `Tap to name it` | robot, gray |

The last row is an unrenamed model: its primary text is the raw ID and its secondary text is `Tap to name it`. The canvas data object accidentally swaps the name/ID values for this row; the rendered board and the handoff default rule establish the intended display above. Do not propagate that data-object swap into the app.

**Voice and images**

| Display name | Raw ID | Trailing kind | Icon and color |
|---|---|---|---|
| `Whisper Turbo` | `whisper-large-v3-turbo` | `Dictation` | microphone, blue |
| `Kokoro` | `kokoro-82m-v1.0` | `Read aloud` | speaker, blue |
| `Ultravox` | `ultravox-v0_5-llama-3_1-8b` | `Live voice` | waveform, teal |
| `Flux Schnell` | `flux.1-schnell-q8_0` | `Images` | image, orange |

The trailing kind labels are 13 pt `#9A9CA3`. Chat rows have a 14 pt disclosure chevron. Media rows in the canvas do not show a chevron, but they are still editable model rows.

**Hidden summary**

The card contains `Hidden` on the left, `1 embedding model` in 15 pt `#9A9CA3`, and a disclosure chevron. Tapping it opens the hidden-model list/editor; the canvas does not draw that destination.

### Grouping and refresh behavior

- Use the raw model ID as the stable identity. Chat models belong in `Chat`; models selected for dictation, read aloud, live voice, or image generation belong in `Voice and images`; embedding models and other non-chat/non-media models belong in `Hidden`. A model with multiple capabilities may appear in each applicable group. Summary counts count unique raw IDs, not row occurrences.
- Detection uses `/model/info` when available. Without metadata, use the handoff heuristics: `whisper*` → dictation, `kokoro*` / `tts*` → read aloud, `flux*` / `sd*` → images, and `*embed*` → Hidden. Capability overrides are stored per raw ID and take precedence over detection.
- The Refresh button and pull-to-refresh (`.refreshable`) invoke the same refresh operation. It performs `GET /v1/models`, then optionally `GET /model/info` for capabilities. Do not run concurrent refreshes; show progress while one is in flight.
- On success, reconcile added/removed models without discarding overrides, update the `checked just now` subtitle, and recompute groups. New models default to their raw ID, gray robot, and no overrides. Removed models are not shown, but their stored settings may be retained for a later reappearance.
- If optional `/model/info` fails, retain the model list and use ID heuristics. If `/v1/models` fails, retain the last good list and show an error; the canvas does not specify that error's copy. Never show a dead feature control merely because detection failed.
- `Hide from the model menu` does not remove a model from this settings list. It only removes it from the chat model menu; the Hidden group is a separate classification for embedding/non-chat models.

### Accessibility

Exact labels: `Back to Settings` for Back and `Refresh model list` for Refresh. Each model row exposes display name, raw ID, and (for media) kind. A proposed refresh hint is `Fetches models and capabilities from homelab`; it is not drawn in the canvas.

## 4. Screen 11 — Edit a model

**Source:** `R3-model-edit.dc.html`; rendered board `r3-model-edit-sidebar-family-join.png`.

### Sheet hierarchy

Present as a sheet beginning at y = 56 with a 34 pt top corner radius, sheet background `#18191C`, 16 pt horizontal padding, 8 pt top padding, and 34 pt bottom padding. Behind it, the canvas has a 30 pt-high `#1C1D20` strip at y = 46 with 34 pt top corner radius and opacity .6. The canvas shows a 36 × 5 pt grabber with radius 3 and color `#4A4C52`; behind the sheet is a dimmed chat screen. Use a custom header rather than a stock navigation bar:

- Header height 44 pt, with a 4 pt top margin.
- Left: `Cancel`, 17 pt `#C7C8CD`.
- Center: `Edit model`, 17 pt semibold `#F2F2F4`.
- Right: `Save`, 17 pt semibold `#F2F2F4`.

Below the header is a centered preview: a 64 pt icon tile with radius 18, an 8 pt gap, and the display name at 18 pt semibold. The example is a blue bolt tile (`#1B2A44` / `#7AA7FF`) and `Mistral Small 3.2`.

Lay out the sheet body as a `Form` with custom section cards, and use draft state for the entire sheet. Its properties are `displayName`, `icon`, `color`, `vision`, `tools`, `reasoning`, and `hidden`; the three capability properties are optional booleans so “not overridden” remains distinguishable from an explicit false. Cancel discards all changes; Save commits the draft and returns to the previous Models or onboarding screen. When launched from Screen 15, Cancel/Save returns to Screen 15 rather than forcing the user into Settings.

### Name and raw ID card

The card background is `#222327`, radius 16. Rows have minimum height 46, 14 pt horizontal padding, 12 pt gaps, 16 pt text, and 1 pt `#2C2E33` separators. The first row has a 64 pt-wide label `Name` in 15 pt `#9A9CA3` and an editable 16 pt Display Name field. The second has label `ID` and a read-only raw ID in SF Mono 12 pt `#A6A8AE`, truncated with an ellipsis.

The example values are `Mistral Small 3.2` and `mistral-small-3.2-24b-instruct-2506-q4_k_m`. The raw ID is never editable. Make the ID row copyable (for example, a tap action with a clipboard confirmation); the canvas does not draw a separate copy button. Trimming the display name is allowed; an empty display name clears the custom name and falls back to the raw ID.

### Icon and color picker

Section labels are 13 pt `#8E9097`, with 14 pt top margin and 6 pt bottom margin. The icon/color card has `#222327` background, radius 16, 10 pt padding, and 10 pt gaps.

The icon grid has five equal columns and 8 pt gaps, producing two rows. Each preset cell is 46 pt high with radius 12. Unselected cells use background `#2A2C31` and glyph `#C7C8CD`; the selected example uses background `#1B2A44`, glyph `#7AA7FF`, and a 2 pt `#7AA7FF` ring. The ten cells, in order, are:

1. `Robot (default)` — custom SF-style robot symbol.
2. `Sparkle` — likely `sparkles`.
3. `Eye` — `eye`.
4. `Code` — `chevron.left.forwardslash.chevron.right`.
5. `Bolt` — `bolt`.
6. `Leaf` — `leaf`.
7. `Cube` — `cube`.
8. `Mountain` — `mountain.2`.
9. `Flame` — `flame`.
10. `Choose a photo` — camera/photo glyph.

The color row contains six 32 pt circular swatches with `space-between` layout and 6 pt horizontal padding. Labels and swatch colors are Gray `#C7C8CD`, Purple `#B79CFF`, Blue `#7AA7FF`, Teal `#5EE0B4`, Green `#8FD16A`, and Orange `#F0A050`. The selected Blue swatch has a 3 pt `#222327` inner ring and a 2 pt `#F2F2F4` outer ring. Selecting a color updates the tile preview and subsequent icon selection styling.

`Choose a photo` opens `PhotosPicker` (`PhotosPickerItem`, image matching). Center-crop to a square, downsample to a bounded image (recommended 1,024 × 1,024), and JPEG-compress (recommended quality 0.8). Store the resulting compressed `Data` in the shared model settings, not a temporary Photos asset URL, so the icon can sync through CloudKit. The crop and compression limits are engineering recommendations; the canvas does not specify them.

### Capability overrides and provenance

The `What it can do` card uses the same 46 pt rows and separators. Each capability row has a title and, where applicable, a 12 pt provenance badge in `#8E9097`; the trailing switch is 48 × 29 pt with radius 15 and a 25 pt white knob. ON is `#34C759`; OFF is `#3A3C42`.

| Row | Canvas state | Provenance shown in canvas |
|---|---|---|
| `Vision` | ON | `Set by you` |
| `Tools` | ON | `Found on homelab` |
| `Reasoning` | OFF | No badge drawn |
| `Hide from the model menu` | OFF | Independent Boolean, not a capability |

Implement the same provenance model for all three capabilities: `Found on homelab` when the value comes from detection/heuristics, and `Set by you` when an override exists. If detection has no value, use a proposed `Not detected` badge. When an override exists, provide a secondary `Reset to detected` action (proposed copy; not drawn) which clears only that override and immediately recomputes its badge and switch value. Resetting one capability must not reset the others.

### Accessibility

Exact labels: `Display name`; radio groups `Icon` and `Color`; preset labels `Robot (default)`, `Sparkle`, `Eye`, `Code`, `Bolt`, `Leaf`, `Cube`, `Mountain`, `Flame`, `Choose a photo`; color labels `Gray`, `Purple`, `Blue`, `Teal`, `Green`, `Orange`; switches `Vision`, `Tools`, `Reasoning`, and `Hide from the model menu`. Cancel, Save, and the visible row titles use their visible text. A proposed ID-copy label is `Copy model ID`; it is not in the canvas.

## 5. Screen 12 — Family library management

**Source:** `R3-family.dc.html`; rendered board `r3-model-edit-sidebar-family-join.png`.

### Layout and exact copy

Use a navigation screen with a `Form` containing custom section cards, a 44 pt circular Back button, a 34/41 pt bold `Family library` title with tracking −0.4 pt, and a 15/21 pt `#A6A8AE` introduction. Outer padding is 58 pt top, 16 pt horizontal, and 34 pt bottom.

The introduction is:

> Everyone here sees every chat and image, and can keep chatting on homelab. It all syncs through your iCloud.

The `People` section label is 13 pt `#8E9097`, with 16 pt top margin and 6 pt bottom margin. Its card has radius 16, background `#1C1D20`, and rows with minimum height 54, 8 pt vertical padding, 14 pt horizontal padding, 12 pt gaps, and 1 pt `#2A2C31` separators.

| Person / row | Title | Status or action |
|---|---|---|
| You | `You` | `Owner` in 14 pt `#9A9CA3` |
| Sam | `Sam` | green 7 pt dot + `Connected to homelab` |
| Alex | `Alex` | amber 7 pt dot + `Can read, can’t reach homelab`; white `Fix` button |
| Invite | `Invite someone` | plus glyph in a 34 pt circular `#2A2C31` avatar |

People avatars are 34 pt circles with 14 pt bold initials. You/David uses `#3A3C42` / `#F2F2F4`; Sam uses `#E8A33D` / `#2A1800`; Alex uses `#7AA7FF` / `#08204A`. The Fix button is 32 pt high, radius 16, background `#F2F2F4`, text `#0E0F11`, 14 pt semibold, and 12 pt horizontal padding. Give it a 44 pt hit area despite the drawn height.

Below People is an `Others can` row with a segmented control 190 pt wide. The container has 2 pt padding, radius 11, background `#24262A`, and 2 pt gaps; segments are 30 pt high with radius 9. The exact labels are `Chat` (selected) and `Only read` (unselected). Chat means read-write; Only read means read-only. Changing the selection updates the shared participant's permission.

The private-chats card has a 16 pt top margin, 12 pt vertical and 14 pt horizontal padding, radius 16, and background `#1C1D20`. Its exact copy is:

- `Allow private chats`
- `Anyone can start a chat only they see. It stays in their own iCloud.`

The switch is ON in the drawing, 48 × 29 pt, radius 15, green `#34C759`, with a 25 pt white knob. The footer is 13/18 pt `#8E9097`:

> Your API key and server settings never leave your devices.

The destructive button is 48 pt high, radius 16, background `#1C1D20`, left-aligned with 14 pt padding, and text `Stop sharing the library` in 16 pt `#FF6961`.

### Management behavior and security

- Invite someone opens the system sharing sheet (`UICloudSharingController` or the SwiftUI equivalent) for the zone-wide share. Never include API keys or custom header values in the invite.
- Fix opens a member-specific remediation sheet. Reuse the invitee's Reach/Test and Connect steps from Screen 13 so the owner can see what the participant must do; the canvas does not define this sheet's copy. A proposed title is `Fix Alex’s connection`, and a proposed explanation is `Test the homelab connection on Alex’s device.` Do not ask the owner to enter or reveal Alex's API key.
- Stop sharing the library requires a confirmation before revoking the share. Proposed confirmation copy (not drawn): title `Stop sharing the library?`, message `Everyone will lose access to the shared library. Private chats stay in their own iCloud.`, destructive action `Stop sharing`, and cancel action `Cancel`.
- Shared library data includes chats, messages, images, model display settings, and the server name/address needed by participants. API keys and custom header values remain in each device's Keychain and are never shared or synced. Private chats use a second, unshared zone in each participant's own private database.
- The handoff requires Core Data with `NSPersistentCloudKitContainer` or `CKSyncEngine` for shared storage; SwiftData + CloudKit sharing is not the chosen implementation path.

**Source conflict requiring a product decision:** the drawn footer says server settings never leave devices, while the handoff's sharing section explicitly includes the server address and name in shared data. Enforce the stricter security rule—never share keys or header values—but have the design owner reconcile that footer before release.

**Open defaults:** the canvas shows Allow private chats ON, but the handoff lists its default as an open question. Do not hard-code ON without a product decision. The handoff also leaves whether non-owners may edit model names/icons open; owner-only editing is the conservative default until decided.

### Accessibility

Exact labels: `Back to Settings`, radio group `Permission`, and switch `Allow private chats`. The permission buttons expose `Chat` and `Only read` with selected state. Fix, Invite someone, and Stop sharing the library use their visible text. The reachability dot is decorative; the status sentence is the accessible information.

## 6. Screen 13 — Invitee join flow

**Source:** `R3-join.dc.html`; rendered board `r3-model-edit-sidebar-family-join.png`.

### Layout and exact copy

Use a full-screen `VStack` with a centered header, 92 pt top padding, 20 pt horizontal padding, and 34 pt bottom padding. The home icon is a 64 pt tile with radius 18, background `#2B2417`, and glyph `#E8A33D`.

The title is `Join David’s library` at 26/32 pt bold with tracking −0.3 pt. The introduction is 15/21 pt `#A6A8AE`:

> Every chat and image he and the family keep, synced through iCloud. 48 chats so far.

The checklist card has a 28 pt top margin, radius 18, and background `#1A1B1E`. Each step has 14 pt padding and 12 pt gaps. Number badges are 26 pt circles with radius 13 and 13 pt bold text. Separators are 1 pt `#26282C`, inset 52 pt from the left.

| Step | Badge | Title | Explanation / action |
|---|---|---|---|
| 1 | green check on `#1F3A27` | `Joined on iCloud` | `You can read everything now.` |
| 2 | `2` on `#2A2C31` | `Reach homelab` | `This iPhone needs to be able to reach it.` + white `Test` button |
| 3 | `3` on `#2A2C31` | `Connect` | `The address came with the invite. Add a key if David gave you one.` |

In compact checklist form, the steps are `1 Joined on iCloud ✓` → `2 Reach homelab [Test]` → `3 Connect`.

Step titles are 16 pt semibold; step 3's title is `#C7C8CD`. Explanations are 14/19 pt; steps 1 and 2 use `#A6A8AE`, while step 3 uses `#8E9097`. Test is 32 pt high, radius 16, background `#F2F2F4`, text `#0E0F11`, 14 pt semibold, and 12 pt horizontal padding.

The footer is 13/18 pt `#8E9097`:

> Until you’re connected you can read but not send. Private chats you start stay in your own iCloud.

At the bottom are a 52 pt-high, radius-26 primary button `Open the library`, and a 44 pt-high transparent button `Not now` in 16 pt `#C7C8CD`.

### Join state machine and read-only behavior

1. Accepting the iCloud invite completes step 1. The participant can read immediately, but sending remains disabled.
2. Test starts a reachability check for the address supplied with the invite. While testing, keep the step open and show progress; on failure, keep step 2 open and show the connection error. The owner then sees an amber reachability dot and Fix.
3. A successful test completes step 2 and enables the Connect action. Connect uses the invite's address and an optional participant-entered key; it performs the actual connection/model check before enabling sending.
4. Until Connect succeeds, show a read-only banner in the library as well as the footer explanation. Proposed banner copy (not drawn): title `Read only until connected`, message `You can read everything now. Sending is unavailable.` Open the library remains available in this state.
5. After Connect succeeds, mark step 3 complete, hide the read-only banner, enable sending, and open the shared library. Not now dismisses the join flow without changing the invite.

The address came with the invite; do not ask the participant to invent it. API keys and custom header values are entered locally and never copied into the shared library.

### Accessibility

The completed check has exact label `Done`. Test, Connect, Open the library, and Not now use their visible text. The checklist should expose each step's number, title, explanation, and completion state as a group; do not rely on the green check color alone.

## 7. Screen 14 — First run: connect

**Source:** `R4-setup.dc.html`; rendered board `r4-setup-found-dictation-voice.png`.

### Layout hierarchy and exact copy

Use a scrollable full-screen `Form` so the keyboard and Dynamic Type do not clip the CTA. Outer padding is 92 pt top, 16 pt horizontal, and 34 pt bottom. The header is centered with a 64 pt server tile (radius 18, background `#1B2A44`, glyph `#7AA7FF`), a 12 pt gap, and the title `Connect your server` at 28/34 pt bold with tracking −0.3 pt. The subtitle is 15/21 pt `#A6A8AE`:

> Any OpenAI-compatible address works. Your chats go only to it and your iCloud.

The first card has a 24 pt top margin. Cards have radius 16 and background `#1C1D20`; rows have minimum height 52, 14 pt horizontal padding, 12 pt gaps, 16 pt text, and 1 pt `#2A2C31` separators. Field labels are 15 pt `#9A9CA3` with a fixed width of 78 pt.

| Field / row | Visible label | Value or trailing text |
|---|---|---|
| Server name | `Name` | `homelab` |
| Server address | `Address` | `https://homelab:4000` in SF Mono 14 pt |
| API key | `API key` | masked password field; trailing `Optional` in 13 pt `#8E9097` |
| Add header | `Add a header` | `For proxies that need one` in 13 pt `#8E9097` |
| Certificate trust | `Trust a self-signed certificate` | `Only for this address`; OFF switch |

The canvas's API-key value is a masked dummy value, not a credential to reuse. The API key field uses secure text entry and the exact accessible label `API key, optional`.

Map the form to a SwiftUI draft with `serverName`, `baseURL`, `apiKey`, `customHeaders`, and `trustSelfSigned` properties: Server Name (`serverName`), Base URL (`baseURL`), API Key (`apiKey`), Custom Headers (`customHeaders`), and Trust self-signed certificate (`trustSelfSigned`). `serverName` corresponds to the visible Name field, and `baseURL` corresponds to the visible Address field.

The second card has a 12 pt top margin. Add a header has a plus glyph and a bottom separator. The trust row has 8 pt vertical padding. Its switch is 48 × 29 pt, radius 15, OFF background `#3A3C42`, with a 25 pt white knob.

The quiet setup hint is 13/18 pt `#8E9097`, with a 12 pt top margin and 8 pt horizontal margin:

> Works over Tailscale or your home network, wherever this iPhone can already reach the server.

This is the **only** permitted product-UI occurrence of that network vendor name. Do not put it in any other screen, error, server name, accessibility label, or footer.

The bottom CTA is a 52 pt-high, radius-26 primary button with text `Connect`, background `#F2F2F4`, and text `#0E0F11`.

### Expandable custom headers

The canvas draws only the collapsed `Add a header` row. Tapping it expands an inline key/value list beneath that row, preserving the rest of the form:

- Each entry has `Header key` and `Header value` text fields (proposed field labels/placeholders; not drawn), a remove button, and an add-another-entry action.
- Require a nonempty, valid HTTP field name; reject colons, CR/LF, and duplicate names. Reject CR/LF in values. Trim surrounding whitespace from names and values without changing meaningful internal whitespace.
- Store header values in the Keychain, never in the shared library, logs, or CloudKit records. Header names may be stored with the connection configuration, but values must remain device-local.
- Collapsing the section preserves the entries. Cancel/Back discards a first-run draft; there is no accidental network request while editing.

### Validation and URL normalization

Validate on Connect and on field blur; do not rewrite the URL on every keystroke. Show inline errors on Screen 14 and keep the draft intact.

1. Trim the server name and require a nonempty name. Trim the address and require a valid absolute HTTP or HTTPS URL with a host. An explicit `http://` or `https://` scheme is preserved; if no scheme is present, prepend `https://`.
2. Reject URL userinfo, query, and fragment components. Preserve an explicit port and any path prefix. Normalize only on blur/Connect so the user's typing is not disturbed.
3. Remove trailing `/` characters. If the resulting path ends in `/v1`, remove that suffix and remove any new trailing `/`. Thus `homelab:4000` becomes `https://homelab:4000`, `https://homelab:4000/` becomes `https://homelab:4000`, and `https://homelab:4000/v1/` becomes `https://homelab:4000`. A path such as `/api/v1/` becomes `/api`; do not remove `/v1` from the middle of a path.
4. Construct endpoints by appending `/v1/models`, `/v1/chat/completions`, and the other required paths to the normalized base. Do not append a second `/v1` when the user already supplied one.
5. Require a valid API key only when the server response says it is required. Optional keys and headers may be empty. A malformed header or invalid URL prevents Connect until corrected.

### Self-signed certificate error recovery

A certificate rejection is an inline setup error, not an automatic trust decision and not a transition to Screen 15. Preserve all fields and show the existing `Trust a self-signed certificate` switch together with a certificate-review disclosure.

- Show the rejected host and the certificate's full SHA-256 fingerprint in SF Mono, grouped as colon-separated uppercase hexadecimal bytes. Proposed error copy (not drawn): title `The certificate isn’t trusted`, message `Review its fingerprint before trusting it.`, and action `Review fingerprint`.
- Trust is explicit and per normalized origin (scheme, host, and port), never global. After the user accepts, pin that certificate fingerprint in the Keychain and retry the connection. A changed fingerprint invalidates the pin and requires a new review.
- If the user declines or cancels, remain on Screen 14 with the error and the untrusted connection state. Never disable certificate validation silently.

### Accessibility

Exact labels: `Server name`, `Server address`, `API key, optional`, and `Trust a self-signed certificate`. The Add a header row and Connect button use their visible text. The trust switch exposes its on/off value and the `Only for this address` explanation. Proposed header-field labels are `Header key` and `Header value`; they are not canvas copy.

## 8. Screen 15 — First run: found

**Source:** `R4-found.dc.html`; rendered board `r4-setup-found-dictation-voice.png`.

### Header and capability summary

Use a scrollable screen with 78 pt top padding, 16 pt horizontal padding, and 34 pt bottom padding, plus a fixed bottom CTA. The header starts with a 16 pt green check and the exact status `Connected · 38 ms` in 14 pt semibold `#34C759`. The title is `homelab is ready` at 28/34 pt bold with tracking −0.3 pt. The subtitle is 15/21 pt `#A6A8AE`:

> Here’s what it offers. Only these show up in the app.

The capability card has a 18 pt top margin, radius 16, and background `#1C1D20`. Rows have minimum height 50, 14 pt horizontal padding, 12 pt gaps, and 1 pt `#2A2C31` separators. Each row has a 30 pt icon tile (radius 8), a two-line stack, and a green 18 pt check with exact accessible label `Found`.

| Capability | Detail | Icon / colors |
|---|---|---|
| `Chat` | `5 models` | chat bubble, gray `#2A2C31` / `#C7C8CD` |
| `Dictation` | `whisper-large-v3-turbo` | microphone, blue |
| `Read aloud` | `kokoro-82m-v1.0` | speaker, blue |
| `Live voice` | `ultravox-v0_5-llama-3_1-8b` | waveform, teal |
| `Images` | `flux.1-schnell-q8_0` | image, orange |

The details are SF Mono 11 pt `#8E9097`. Latency is measured from the connection request start to the successful model-list response and formatted as `Connected · <n> ms`; `38 ms` is the board's example, not a fixed value. Only capabilities whose model exists and whose endpoint answers are shown.

The approved canvas draws full-width capability rows, **not pill-shaped chips**. For pixel-exact Screen 15, keep those rows. If a separate pill summary is requested, use compact wrapping pills with the same icon/color pairs and labels (`Chat`, `Dictation`, `Read aloud`, `Live voice`, `Images`), but treat that as an unapproved variation rather than silently replacing the drawn layout.

### Suggested names and CTA

The `Suggested names` label is 13 pt `#8E9097`, with 16 pt top margin and 6 pt bottom margin. Its card uses the same row styling. Each row has a 30 pt icon tile, a 16 pt semibold suggested name, an SF Mono 11 pt raw ID, and an `Edit` action in 15 pt `#C7C8CD` with 8 pt vertical and 2 pt horizontal padding.

| Suggested name | Raw ID | Icon / color |
|---|---|---|
| `Qwen3 27B` | `qwen3-27b-instruct-2507-q4_k_m` | sparkle, purple |
| `Qwen3 Coder` | `qwen3-coder-30b-a3b-instruct-q5_k_m` | code, orange |
| `Gemma 3 27B` | `gemma-3-27b-it-qat-q4_0` | eye, teal |

The footer is 13/18 pt `#8E9097`:

> + 2 more. Change any name or icon later in Settings › Models.

The bottom CTA is a 52 pt-high, radius-26 primary button labeled `Start chatting`. Edit opens Screen 11 with the selected raw ID and returns here on Save/Cancel. Start chatting opens Screen 1 with the connected server and selected chat model. Play a success haptic when the connection first succeeds.

Suggestion generation tidies the raw ID: remove quantization and date suffixes, title-case the family, and retain useful size/model information. An unrenamed model otherwise shows its raw ID and gray robot default. At least one visible chat model is required to enable Start chatting; if none exists, keep the user on Screen 15 and show a proposed explanation rather than opening a dead chat screen.

### Accessibility

Each capability check has exact label `Found`; the connection status is text, not just a green check. Edit buttons should expose `Edit <display name>` as a proposed accessibility label so multiple Edit buttons are unambiguous. Start chatting uses its visible text.

## 9. Screen 19 — Server not answering

**Source:** `R4-offline.dc.html`; rendered board `r4-msgmenu-offline-partial.png`.

### Chat layout and glass banner

Keep the conversation and composer interactive. Use a `ZStack` with the chat content underneath and floating top controls/banner above it. Top Chats and New chat buttons are 44 pt glass circles at 58 pt from the top, 16 pt from the left/right. The offline banner is at 114 pt from the top and 16 pt from the left/right.

The canvas glass treatment is background `rgba(44,46,51,.55)`, 24 pt blur, 170% saturation, a 1 pt `rgba(255,255,255,.12)` border, an inset top highlight `rgba(255,255,255,.16)`, and a shadow with 10 pt vertical offset, 30 pt blur, and `rgba(0,0,0,.4)`. In SwiftUI use the system glass (`.glassEffect` inside `GlassEffectContainer`) and respect Reduce Transparency rather than reproducing a custom blur.

The banner has radius 20, padding 10 pt top/bottom, 14 pt left, 8 pt right, and 12 pt gaps. It contains:

- A 22 pt amber `#E8A33D` cloud/moon glyph.
- Title `homelab isn’t answering` at 15 pt semibold.
- Subtitle `Retrying in 8 s` at 13 pt `#9A9CA3`.
- A 34 pt-high, radius-17 primary `Retry` button with 14 pt horizontal padding and 14 pt semibold text.

The banner has `role="status"` semantics. Announce the initial failure and retry result politely; do not interrupt VoiceOver with every countdown update.

### Queued message and composer

The example conversation is positioned at 240 pt from the top with 20 pt horizontal insets and uses 17/25 pt text. The assistant text is `…so with sparse mode on, Windows reclaims trimmed space on its own.` in `#C7C8CD`. The right-aligned user bubble `Does that work on Windows 10 too?` has a maximum width of 280 pt, background `#26282C`, radius 22, padding 10 pt vertical and 16 pt horizontal, and opacity .75. Below it, the queued-message badge is a 13 pt clock glyph plus the exact status `Sends when homelab is back` in `#9A9CA3`; the canvas does not draw a filled badge background.

The bottom composer is 34 pt above the bottom safe area, with 12 pt horizontal margins and 8 pt gaps. It contains a 52 pt glass Attach circle and a 52 pt-high, radius-26 glass field with placeholder `Write now, it’ll send later` in 17 pt `#7C7E86`. Typing and composing remain enabled. The generic Attach control may remain only for file attachments that can be queued; remove Create image/Photo/image-mode entries while offline. If attachments cannot be queued, hide Attach as well rather than showing a dead button.

Hide mic, live-voice, and image-generation controls cleanly while the server is unreachable. Do not leave disabled placeholders. Restore them only after the connection and relevant endpoint health checks succeed.

### Retry, queue, and exponential backoff

Use a persistent local outbox for messages composed while offline. Show `Sends when homelab is back` on each queued message. Preserve order and avoid duplicate sends when Retry and automatic retry race; use request identifiers/idempotency where the backend supports them.

The automatic retry schedule is exponential with a capped delay. A concrete implementation default is 1, 2, 4, 8, 16, 32, then 60 seconds maximum (the canvas shows an 8-second countdown but does not prescribe the full schedule). Display a whole-second countdown such as `Retrying in 8 s`. At zero, start a new attempt; manual Retry starts immediately and resets the schedule. While a request is in flight, the proposed button state is `Retrying…`.

State transitions:

- `healthy` → request failure → `unreachable`: show the banner and hide affected controls.
- `unreachable` → countdown/manual Retry → `retrying`: keep the composer and queue available.
- Successful health check → `healthy`: hide the banner, restore eligible controls, and flush the queue in order.
- Failed attempt → remain offline, increase the backoff, and keep messages queued.

A single feature failure must not put the whole app into this offline state; use Screen 20 instead.

### Accessibility

Exact labels: `Chats`, `New chat`, and `Attach`. Retry uses its visible text. The banner is a status region with title, countdown, and Retry action. Proposed Retry hint: `Tries the homelab connection now`; it is not canvas copy.

## 10. Screen 20 — One feature down

**Source:** `R4-partial.dc.html`; rendered board `r4-msgmenu-offline-partial.png`.

### Layout and exact copy

Keep the normal chat screen and show only the failing feature's notice. The Chats glass button is a 44 pt circle at 58 pt from the top and 16 pt from the left. The empty-state greeting is `What’s on your mind?` at 30/36 pt semibold with tracking −0.5 pt, positioned at 300 pt from the top and centered in a 32 pt horizontal inset. Below it is an 8 pt green dot and `homelab · Qwen3 27B` in 14 pt `#9A9CA3`.

The notice is a glass card at 100 pt above the bottom, 16 pt from the left/right, with radius 18, padding 10 pt top/bottom, 14 pt left, 6 pt right, and 12 pt gaps. Its icon tile is 30 pt with radius 8, background `#3A2A17`, and amber `#E8A33D` microphone-slash glyph. Exact copy:

- Title: `Dictation isn’t responding`
- Body: `The mic is hidden until it’s back. Chat works as normal.`
- Dismiss button: a 36 pt visual transparent circle with a 16 pt × glyph and exact accessible label `Dismiss`; use a 44 pt hit area.

The body is 13/18 pt `#9A9CA3`; the title is 15 pt semibold. The notice has `role="status"` semantics.

The composer remains at 34 pt above the bottom with 12 pt horizontal margins and 8 pt gaps:

- A 52 pt glass `Attach or create` circle.
- A 52 pt-high, radius-26 glass field with placeholder `Ask anything`.
- A 52 pt white primary live-voice button with exact accessible label `Start live voice`.

The dictation microphone is absent, but live voice remains available because it is a different feature. Chat, text input, and live voice continue to work.

### Partial-failure recovery rules

On a transcription timeout/5xx (or the equivalent failure for another optional feature), mark only that feature unhealthy and hide only its control. Show one dismissible notice for that failure incident. Do not show the whole-server offline banner and do not remove unrelated controls.

Run a background health check against the failing feature's endpoint. When it recovers, restore the control silently; do not repeatedly show the notice or require a manual retry. Dismissal hides the notice for that incident, not the feature's health state. If the same feature fails again after recovery, a new incident may produce a new notice.

The same rule applies to read aloud, live voice, images, or vision: hide just the affected button and explain that chat still works. Never show a disabled/dead control.

### Accessibility

Exact labels: `Chats`, `Dismiss`, `Attach or create`, and `Start live voice`. The notice is a polite status region containing the title and explanation. The green status dot is decorative; `homelab · Qwen3 27B` conveys the connection/model state.

## 11. First-run onboarding state machine (Screens 14 → 15 → 1)

The onboarding flow has one connection draft and one ready screen. A failed connection never advances to Screen 15.

| State | Screen / UI | Event and guard | Next state / side effect |
|---|---|---|---|
| `setupIdle` | Screen 14, populated draft | Connect with empty/invalid name, address, URL, or headers | Remain `setupInvalid`; show inline field errors; no request |
| `setupInvalid` | Screen 14 with inline errors | Correct fields and Connect | Revalidate and normalize; enter `connecting` when valid |
| `connecting` | Screen 14 with Connect disabled/progress | Start request | `GET /v1/models` using the normalized base URL, local key, and local headers; start a monotonic latency timer |
| `certificateReview` | Screen 14, inline certificate error and fingerprint review | User declines/cancels | Remain on setup with the draft and error; do not trust the certificate |
| `certificateReview` | Same | User explicitly enables trust after reviewing the fingerprint | Pin SHA-256 for the normalized origin in Keychain; retry the request |
| `connecting` | Request in flight | `/v1/models` fails for a non-certificate reason | Return to `setupIdle`/`setupInvalid` with an inline connection error; preserve draft |
| `connecting` | Request in flight | `/v1/models` succeeds | Stop latency timer; fetch optional `/model/info`; classify models; save non-secret configuration and model display settings; play success haptic; enter `ready` |
| `ready` | Screen 15, `Connected · <actual latency> ms`, capabilities, suggested names | Edit a suggested model | Enter `editingModel` with that raw ID and a draft |
| `editingModel` | Screen 11 sheet | Save | Commit draft to the raw ID; return to `ready` |
| `editingModel` | Screen 11 sheet | Cancel | Discard draft; return to `ready` |
| `ready` | Screen 15 | Start chatting, with at least one visible chat model | Enter `chat` (Screen 1), using the connected server and selected model |
| `ready` | Screen 15 | Start chatting with no visible chat model | Remain `ready`; show the proposed no-chat-model explanation |

The connection is considered ready only after the model list succeeds. Optional capability metadata failure does not block readiness; use the documented ID heuristics and allow manual overrides. The actual latency replaces the board's `38 ms` example. Capability rows/pills and composer controls are generated from detected and overridden capabilities, never from a hard-coded feature list.

### Normalization acceptance examples

| Input | Stored base URL |
|---|---|
| `homelab:4000` | `https://homelab:4000` |
| `https://homelab:4000/` | `https://homelab:4000` |
| `https://homelab:4000/v1` | `https://homelab:4000` |
| `https://homelab:4000/v1/` | `https://homelab:4000` |
| `https://homelab:4000/api/v1/` | `https://homelab:4000/api` |

After normalization, `/v1/models` is requested exactly once at the resulting base. Certificate trust is associated with the normalized origin, not with every address on the device.

## 12. Source gaps and acceptance checklist

### Static-board gaps (not to be mistaken for approved visual copy)

| Area | What the canvas does / does not show | Required treatment |
|---|---|---|
| Custom headers | Only collapsed Add a header row | Inline key/value editor; proposed labels are identified in Screen 14 |
| Certificate failure | Only the trust switch | Inline error, fingerprint preview, explicit per-origin pinning |
| Model ID copying / reset | Read-only ID and provenance badges; no copy/reset controls | Tap-to-copy ID; per-capability Reset to detected action |
| Photo icon | Choose a photo preset only | PhotosPicker, square crop, bounded compression, shared compressed Data |
| Sidebar private chats | No lock badge | Add lock badge and `Private chat` accessibility label when enabled |
| Older chat groups | Only Today and Yesterday | Proposed Previous 7 Days / Previous 30 Days / Older buckets |
| Family Fix | Fix button only | Member-specific remediation sheet using Screen 13 steps |
| Stop sharing | Destructive button only | Confirmation before revocation |
| Invitee read-only state | Footer explanation and Open the library | Add read-only banner until Connect succeeds |
| Screen 15 summaries | Full-width rows, not pills | Keep rows for pixel-exact implementation; pills require design approval |
| Offline retry schedule | One 8-second example | Implement exponential backoff with a cap; exact schedule is an engineering default |

### Cross-check before implementation is accepted

- [ ] Render all ten screens at 390 × 844 and compare hierarchy, copy, colors, radii, row minimums, avatars, dots, and icon tiles against the canvas and rendered boards.
- [ ] Verify the exact copy, including curly apostrophes, middle dots, the `Settings › Models` footer, and the single permitted setup-hint occurrence of the network vendor name.
- [ ] Verify every icon-only control against the accessibility inventory and test Dynamic Type, Reduce Transparency, Reduce Motion, and VoiceOver selected/off/on states.
- [ ] Test every URL normalization example, malformed URLs/headers, certificate rejection, fingerprint change, and per-origin trust persistence.
- [ ] Test `/v1/models` refresh, optional `/model/info` failure, ID heuristics, overrides, grouping, hidden-menu behavior, and preservation of raw-ID settings.
- [ ] Test photo picking/cropping/compression and confirm no temporary Photos URL or secret is written to CloudKit.
- [ ] Test invite acceptance, read-only joining, reach failure/Fix, Connect, permission changes, private-chat isolation, and stop-sharing confirmation with two real Apple IDs.
- [ ] Test offline queue ordering, manual/automatic retry, backoff countdown, control restoration, and single-feature recovery without a whole-server banner.

### Known source issues to resolve with the design owner

1. `R3-models.dc.html` swaps the last chat model's name and ID in its data object; use the rendered/raw-ID behavior documented in Screen 10.
2. The Family library footer's broad server-settings privacy wording conflicts with the handoff's shared server name/address rule; reconcile the wording without weakening key/header secrecy.
3. Allow-private-chats default and non-owner model-edit permission remain open questions in the handoff; the drawings are examples, not permission to hard-code those decisions.
4. The editor canvas omits a Reasoning provenance badge and does not draw reset-to-detected UI; implement the provenance/reset behavior consistently and obtain approval for any new visible copy.

