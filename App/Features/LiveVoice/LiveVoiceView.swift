import SwiftUI
import LAAudio
import LAFeatureState

/// Focused full-screen live voice surface. It deliberately resolves the dark
/// theme locally so a light app appearance can never wash out the voice canvas.
public struct LiveVoiceView: View {
    @Bindable var voice: LiveVoiceCoordinator
    public let onDismissToTranscript: () -> Void

    private var theme: ThemeColors { ThemeColors.resolved(for: .dark) }

    public init(
        voice: LiveVoiceCoordinator,
        onDismissToTranscript: @escaping () -> Void
    ) {
        _voice = Bindable(wrappedValue: voice)
        self.onDismissToTranscript = onDismissToTranscript
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar

            Spacer(minLength: 8)

            VoiceOrbView(
                phase: presentationPhase,
                orbAmplitude: voice.orbAmplitude
            )

            statusLabel
                .padding(.top, 20)

            captionArea
                .padding(.top, 12)

            if shouldShowInterruptHint {
                Text("Just start talking to interrupt")
                    .font(Typography.caption)
                    .foregroundStyle(theme.textTertiary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 12)
                    .accessibilityIdentifier("live-voice-interrupt-hint")
            }

            Spacer(minLength: 12)

            controls
                .padding(.bottom, 20)
        }
        .padding(.horizontal, 28)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.liveVoiceBackground.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .accessibilityIdentifier("live-voice-screen")
    }

    private var topBar: some View {
        HStack {
            Spacer(minLength: 0)
            Button(action: dismissToTranscript) {
                Label("Transcript", systemImage: "text.alignleft")
                    .font(Typography.secondary.weight(.medium))
                    .foregroundStyle(theme.textPrimary)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 40)
                    .quietGlassSurface(in: .capsule, interactive: true)
            }
            .buttonStyle(.plain)
            .frame(minHeight: GlassTokens.minimumTouchTarget)
            .accessibilityLabel("Show transcript")
            .accessibilityIdentifier("live-voice-transcript")
        }
        .frame(height: 44)
    }

    private var statusLabel: some View {
        Text(statusText)
            .font(Typography.secondary.weight(.semibold))
            .foregroundStyle(theme.textPrimary)
            .multilineTextAlignment(.center)
            .accessibilityIdentifier("live-voice-status")
    }

    @ViewBuilder
    private var captionArea: some View {
        if !voice.isPaused {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !voice.liveUserCaption.isEmpty {
                        caption(role: "You", text: voice.liveUserCaption)
                    }
                    if !voice.liveAssistantCaption.isEmpty {
                        caption(role: "Assistant", text: voice.liveAssistantCaption)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 124)
            .accessibilityIdentifier("live-voice-captions")
        }

        if let errorMessage = voice.errorMessage {
            Text(errorMessage)
                .font(Typography.caption)
                .foregroundStyle(theme.statusErrorTintForeground)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.top, 8)
                .accessibilityIdentifier("live-voice-error")
        }
    }

    private func caption(role: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(role)
                .font(Typography.caption.weight(.semibold))
                .foregroundStyle(theme.textTertiary)
            Text(text)
                .font(Typography.title2.weight(.regular))
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var isFailed: Bool {
        if case .failed = voice.phase { return true }
        return false
    }

    private var shouldShowInterruptHint: Bool {
        !voice.isPaused && voice.phase != .ended && !isFailed
    }

    private var presentationPhase: LiveVoicePhase {
        if voice.phase == .ended || isFailed { return voice.phase }
        if voice.isPaused { return .paused }
        if voice.isMuted { return .muted }
        return voice.phase
    }

    private var statusText: String {
        if isFailed { return "Voice unavailable" }
        if voice.phase == .ended { return "Ended" }
        if voice.isPaused || voice.phase == .paused { return "Paused" }
        if voice.isMuted || voice.phase == .muted { return "Muted" }
        switch voice.phase {
        case .connecting:
            return "Connecting…"
        case .listening:
            return "Listening"
        case .thinking:
            return "Thinking"
        case .speaking:
            return "Speaking"
        case .muted:
            return "Muted"
        case .paused:
            return "Paused"
        case .ended:
            return "Ended"
        case .failed(_):
            return "Voice unavailable"
        }
    }

    private var controls: some View {
        HStack(spacing: 28) {
            muteButton
            endButton
            pauseButton
        }
        .frame(maxWidth: .infinity)
    }

    private var muteButton: some View {
        let filled = voice.isMuted
        return Button {
            Task { @MainActor in await voice.toggleMute() }
        } label: {
            Image(systemName: filled ? "mic.slash" : "mic")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(filled ? theme.primaryActionForeground : theme.textPrimary)
                .frame(width: 64, height: 64)
                .background(filled ? theme.primaryActionBackground : Color.clear, in: Circle())
                .quietGlassSurface(in: Circle(), interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(width: 64, height: 64)
        .accessibilityLabel(filled ? "Unmute microphone" : "Mute microphone")
        .accessibilityIdentifier("live-voice-mute")
    }

    private var endButton: some View {
        Button {
            Task { @MainActor in
                await voice.endSession()
                onDismissToTranscript()
            }
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 72, height: 72)
                .background(theme.statusRecording, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(width: 72, height: 72)
        .accessibilityLabel("End live voice")
        .accessibilityIdentifier("live-voice-end")
    }

    private var pauseButton: some View {
        Button {
            Task { @MainActor in await voice.togglePause() }
        } label: {
            Image(systemName: voice.isPaused ? "play" : "pause")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(theme.textPrimary)
                .frame(width: 64, height: 64)
                .quietGlassSurface(in: Circle(), interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(width: 64, height: 64)
        .accessibilityLabel(voice.isPaused ? "Resume" : "Pause")
        .accessibilityIdentifier("live-voice-pause")
    }

    private func dismissToTranscript() {
        Task { @MainActor in await voice.endSession() }
        onDismissToTranscript()
    }
}
