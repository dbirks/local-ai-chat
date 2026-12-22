import Foundation
import SwiftUI
import LAAudio

/// Compact floating read-aloud controls. The parent chat column positions this
/// above the composer; the view itself only owns the player and its controls.
@MainActor
public struct ReadAloudMiniPlayerView: View {
    let readAloud: ReadAloudCoordinator

    @Environment(\.colorScheme) private var colorScheme
    @State private var scrubPosition = 0.0
    @State private var isScrubbing = false

    public init(readAloud: ReadAloudCoordinator) {
        self.readAloud = readAloud
    }

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }
    private var state: ReadAloudState { readAloud.state }

    private var isPlaying: Bool {
        if case .playing = state { return true }
        return false
    }

    private var isLoading: Bool {
        if case .loading = state { return true }
        return false
    }

    private var failureMessage: String? {
        if case .failed(let message) = state { return message }
        return nil
    }

    private var progress: Double {
        switch state {
        case .playing(_, let progress, _), .paused(_, let progress, _):
            return max(0, progress)
        case .idle, .loading, .failed:
            return 0
        }
    }

    private var duration: Double {
        switch state {
        case .playing(_, _, let duration), .paused(_, _, let duration):
            return max(0, duration)
        case .idle, .loading, .failed:
            return 0
        }
    }

    private var statusText: String {
        switch state {
        case .idle:
            return ""
        case .loading:
            return "Loading audio…"
        case .playing:
            return "Reading aloud"
        case .paused:
            return "Paused"
        case .failed:
            return "Read aloud failed"
        }
    }

    private var detailText: String {
        failureMessage ?? readAloud.activeMessagePreview
    }

    private var timeText: String {
        "\(formatTime(progress)) / \(formatTime(duration))"
    }

    private var playPauseLabel: String {
        switch state {
        case .idle, .paused:
            return "Play"
        case .playing:
            return "Pause"
        case .loading:
            return "Loading audio"
        case .failed:
            return "Retry read aloud"
        }
    }

    public var body: some View {
        Group {
            if readAloud.isVisible {
                playerContent
            } else {
                EmptyView()
            }
        }
    }

    private var playerContent: some View {
        HStack(spacing: 10) {
            playPauseButton

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(statusText)
                        .font(Typography.caption.weight(.semibold))
                        .foregroundStyle(theme.textPrimary)
                    Spacer(minLength: 4)
                    Text(timeText)
                        .font(Typography.caption)
                        .foregroundStyle(theme.textSecondary)
                        .monospacedDigit()
                }

                Text(detailText)
                    .font(Typography.caption)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityIdentifier("read-aloud-message-preview")

                progressSlider
            }

            dismissButton
        }
        .padding(.leading, 6)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
        .quietGlassSurface(in: .capsule, interactive: true)
        .accessibilityIdentifier("read-aloud-mini-player")
    }

    private var playPauseButton: some View {
        Button {
            Task { @MainActor in await readAloud.togglePlayPause() }
        } label: {
            Group {
                if isLoading {
                    ProgressView()
                        .tint(theme.primaryActionGlyph)
                        .frame(width: 20, height: 20)
                } else {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3.weight(.semibold))
                }
            }
            .frame(width: 40, height: 40)
            .background(theme.primaryActionFill, in: .circle)
            .foregroundStyle(theme.primaryActionGlyph)
        }
        .buttonStyle(.plain)
        .frame(width: GlassTokens.minimumTouchTarget, height: GlassTokens.minimumTouchTarget)
        .disabled(isLoading)
        .accessibilityLabel(playPauseLabel)
        .accessibilityIdentifier("read-aloud-play-pause")
    }

    private var dismissButton: some View {
        Button {
            Task { @MainActor in await readAloud.dismiss() }
        } label: {
            Text("×")
                .font(.title3.weight(.medium))
                .foregroundStyle(theme.textSecondary)
                .frame(width: GlassTokens.minimumTouchTarget, height: GlassTokens.minimumTouchTarget)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(width: GlassTokens.minimumTouchTarget, height: GlassTokens.minimumTouchTarget)
        .accessibilityLabel("Dismiss audio player")
        .accessibilityIdentifier("dismiss-read-aloud")
    }

    private var progressSlider: some View {
        Slider(
            value: Binding(
                get: { isScrubbing ? scrubPosition : progress },
                set: { scrubPosition = $0 }
            ),
            in: 0...max(duration, 0.001),
            onEditingChanged: { editing in
                if editing {
                    scrubPosition = progress
                    isScrubbing = true
                } else {
                    let target = scrubPosition
                    Task { @MainActor in
                        await readAloud.seek(to: target)
                        scrubPosition = target
                        isScrubbing = false
                    }
                }
            }
        )
        .tint(theme.primaryActionFill)
        .frame(height: 20)
        .disabled(isLoading || duration <= 0 || failureMessage != nil)
        .accessibilityLabel("Read aloud progress")
        .accessibilityValue("\(formatTime(progress)) of \(formatTime(duration))")
        .accessibilityIdentifier("read-aloud-progress")
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let wholeSeconds = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", wholeSeconds / 60, wholeSeconds % 60)
    }
}
