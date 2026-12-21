# Design Brief: Self-Hosted Native Mobile AI Chat Client

## 1. Goal & Problem Statement
Design a clean, minimal, native-feeling mobile AI chat app that connects to a user's self-hosted, OpenAI-compatible AI stack over Tailscale.
- **What's broken today:** Self-hosted web apps (like Open WebUI or LibreChat) feel awkward as PWAs—sluggish scroll physics, cramped composers, and non-native interaction patterns.
- **What we want:** Everyday "ChatGPT-app-like" ergonomics—fast, calm, predictable, and uncluttered—built specifically for private self-hosted infrastructure rather than cloud subscriptions.

## 2. Platform & Aesthetic Direction
- **Primary target:** iOS first (with optional cross-platform parity later).
- **Stack is open:** Explore this primarily against native iOS Human Interface Guidelines (including iOS 26+ Liquid Glass principles—keeping glass effects on floating controls/navigation rather than the content layer), while keeping the layout and UX architecture framework-agnostic so it could be implemented in SwiftUI, React Native, or another native-feeling stack.
- **License / Ethos:** Open-source-friendly, zero telemetry/analytics, zero middleman/cloud servers.

## 3. Backend Contract (Single Entry Endpoint over Tailscale)
The app talks to **one unified base URL** (e.g., behind a gateway like LiteLLM, LocalAI, or a reverse proxy exposed via Tailscale Serve HTTPS, with optional API key / custom HTTP headers and graceful handling of local/self-signed TLS certs).

Standardized endpoints (only **chat** + **model list** are mandatory; everything else is optional):
- **Discovery:** `GET /v1/models` (plus optional `GET /model/info` for capability metadata, with manual per-model capability overrides when a server doesn't advertise metadata)
- **Chat & Vision:** `POST /v1/chat/completions` (SSE streaming, Markdown, code blocks, collapsible reasoning/thinking blocks)
- **Speech-to-Text (Mic button):** `POST /v1/audio/transcriptions`
- **Text-to-Speech (Listen button):** `POST /v1/audio/speech`
- **Realtime Voice-in / Voice-out:** `/v1/realtime` (WebSocket / WebRTC)
- **Image Generation:** `POST /v1/images/generations` (optional `/v1/images/edits` later)

## 4. Core Product & UX Requirements
1. **Strict Progressive Disclosure (Key Differentiator):**
   - Every non-text capability (STT dictation, TTS playback, Realtime voice mode, Image generation) is **optional**.
   - Controls should **only appear** when the corresponding capability/model is configured or detected on the connected server—never show dead, disabled, or cluttered buttons for unconfigured features.
2. **One Profile, Independent Model Pickers:**
   - All modalities live under a single server connection, but the user can assign separate default models per modality: Chat, STT (transcription), TTS (plus voice ID), Realtime, and Image Generation.
3. **Uncluttered, Text-First Composer:**
   - Baseline text chat must feel effortless: instant launch into a fresh chat, rock-solid keyboard + scroll-to-bottom behavior during streaming, copy/regenerate/edit, attachments (images/files) when vision is available, and clean collapsible thinking/reasoning blocks.
4. **Seamless Multimodal Transitions:**
   - **Dictation (STT):** Clear tap-to-record state, live waveform/timer, cancel vs. confirm, and a choice between inserting text into the composer to edit or sending directly.
   - **Read-Aloud (TTS):** Lightweight per-message listen control and an unobtrusive mini playback control (play/pause/dismiss) that doesn't hijack the screen.
   - **Realtime Voice:** Dedicated, unmistakable button (when enabled) that transitions smoothly into a focused full-duplex voice view with clear listening/thinking/speaking states, interruption handling, and easy return to the text transcript.
   - **Image Generation:** Native inline prompt toggle or mode inside the composer, clean loading skeleton, full-screen image preview/save/share, and ability to keep chatting around generated images.
5. **Homelab-Aware Connection States:**
   - Clear, non-intrusive feedback when Tailscale is disconnected, the home server is asleep/unreachable, or a single modality endpoint (e.g., Whisper) fails while chat still works.

## 5. Existing Reference Point
- **OpenClient LLM** (open-source SwiftUI app, AGPL-3.0, iOS 26+ Liquid Glass) already covers most of these endpoints technically (chat, STT, TTS, image generation, independent Realtime model selection, `/model/info` detection, manual capability overrides, custom HTTP headers).
- **Design opportunity:** Rethink the information architecture, composer minimalism, capability-driven progressive disclosure, and voice/image transitions to feel noticeably simpler, calmer, and better crafted.

## 6. Design Deliverables Requested
Please propose:
1. **App structure & navigation model** (screens, sheets, drawers, where model/modality selection lives without bloating the main chat screen).
2. **Adaptive composer states** — sketch/specify how the input bar transforms cleanly across:
   - Text-only
   - Text + STT
   - Text + STT + Image Gen
   - Text + Realtime
   - All modalities enabled simultaneously
3. **Key interaction flows & state transitions** for STT dictation, TTS playback, Realtime voice mode, inline image generation, and first-run single-endpoint setup (including capability auto-detection + manual overrides).
4. **Visual hierarchy, typography, and motion cues** (including dark/light mode and subtle streaming/audio feedback).
5. **SwiftUI vs. cross-platform notes** — flag any design decisions that are effortless in native SwiftUI (e.g., iOS 26 Liquid Glass materials, sheets, haptics) versus ones that need care if built in React Native or another stack.
