import Foundation
import SwiftUI
import LAAudio

/// Quiet Glass dictation controls. The normal composer is replaced by this
/// view while `dictation.isPresented` is true.
@MainActor
public struct DictationBarView: View {
    let dictation: DictationCoordinator
    let onInsert: (String) -> Void
    let onSendNow: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var recordingDotOpacity: Double = 1

    public init(
        dictation: DictationCoordinator,
        onInsert: @escaping (String) -> Void,
        onSendNow: @escaping (String) -> Void
    ) {
        self.dictation = dictation
        self.onInsert = onInsert
        self.onSendNow = onSendNow
    }

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }

    private var isRecording: Bool {
        if case .recording = dictation.phase { return true }
        return false
    }

    private var isTranscribing: Bool { dictation.phase == .transcribing }

    private var isFailed: Bool {
        if case .failed = dictation.phase { return true }
        return false
    }

    private var shouldPulse: Bool { isRecording && !reduceMotion }

    private var statusText: String {
        switch dictation.phase {
        case .recording:
            let name = dictation.modelDisplayName.isEmpty
                ? "Dictation"
                : dictation.modelDisplayName
            return "Listening · \(name)"
        case .transcribing:
            return "Transcribing…"
        case .failed:
            return "Dictation failed"
        case .idle:
            return ""
        }
    }

    private var failureMessage: String? {
        if case let .failed(message) = dictation.phase { return message }
        return nil
    }

    private var elapsedText: String { Self.formatTime(dictation.elapsed) }

    public var body: some View {
        Group {
            if dictation.isPresented {
                VStack(spacing: 10) {
                    statusRow
                    dictationPanel
                    footer
                }
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("dictation-bar")
            } else {
                EmptyView()
            }
        }
        .task(id: shouldPulse) {
            guard shouldPulse else {
                recordingDotOpacity = 1
                return
            }
            while !Task.isCancelled {
                recordingDotOpacity = 0.35
                do {
                    try await Task.sleep(nanoseconds: 400_000_000)
                } catch {
                    break
                }
                recordingDotOpacity = 1
                do {
                    try await Task.sleep(nanoseconds: 400_000_000)
                } catch {
                    break
                }
            }
        }
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(isFailed ? theme.destructiveText : theme.statusRecording)
                .frame(width: 8, height: 8)
                .opacity(isRecording ? recordingDotOpacity : 1)
                .animation(
                    shouldPulse ? .easeInOut(duration: 0.2) : nil,
                    value: recordingDotOpacity
                )

            Text(statusText)
                .font(Typography.caption)
                .foregroundStyle(isFailed ? theme.destructiveText : theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(statusText)
    }

    private var dictationPanel: some View {
        HStack(spacing: 8) {
            cancelButton
            waveform

            Text(elapsedText)
                .font(.system(.subheadline, design: .monospaced))
                .fontWeight(.medium)
                .foregroundStyle(theme.textSecondary)
                .monospacedDigit()

            if isTranscribing {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(theme.textSecondary)
                    .frame(width: 46, height: 46)
                    .accessibilityLabel("Transcribing dictation")
            } else if isFailed {
                retryButton
            } else {
                insertButton
                sendNowButton
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 64)
        .quietGlassSurface(in: .capsule, interactive: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Dictation")
    }

    private var footer: some View {
        Group {
            if isTranscribing {
                Text("Transcribing your dictation…")
            } else if let failureMessage {
                Text(failureMessage)
            } else {
                Text("✓ to edit the text first · ↑ to send it now")
            }
        }
        .font(Typography.caption)
        .foregroundStyle(isFailed ? theme.destructiveText : theme.textTertiary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private var cancelButton: some View {
        circleButton(
            systemName: "xmark",
            label: "Cancel dictation",
            foreground: theme.textSecondary,
            background: theme.raisedFillAlpha
        ) {
            Task { @MainActor in await dictation.cancel() }
        }
    }

    private var insertButton: some View {
        circleButton(
            systemName: "checkmark",
            label: "Stop and put the words in the message box",
            foreground: theme.textPrimary,
            background: theme.raisedFillAlpha
        ) {
            Task { @MainActor in
                if let text = await dictation.confirmInsert() {
                    onInsert(text)
                }
            }
        }
    }

    private var sendNowButton: some View {
        circleButton(
            systemName: "arrow.up",
            label: "Stop and send",
            foreground: theme.primaryActionGlyph,
            background: theme.primaryActionFill,
            symbolSize: 20
        ) {
            Task { @MainActor in
                if let text = await dictation.confirmSendNow() {
                    onSendNow(text)
                }
            }
        }
    }

    private var retryButton: some View {
        circleButton(
            systemName: "arrow.clockwise",
            label: "Retry dictation",
            foreground: theme.textPrimary,
            background: theme.raisedFillAlpha
        ) {
            Task { @MainActor in await dictation.start() }
        }
    }

    private func circleButton(
        systemName: String,
        label: String,
        foreground: Color,
        background: Color,
        symbolSize: CGFloat = 18,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: symbolSize, weight: .semibold))
                .foregroundStyle(foreground)
                .frame(width: 46, height: 46)
                .background(background, in: .circle)
        }
        .buttonStyle(.plain)
        .frame(width: 46, height: 46)
        .contentShape(Circle())
        .accessibilityLabel(label)
    }

    /// Canvas keeps the waveform decorative and avoids 28 VoiceOver elements.
    private var waveform: some View {
        let levels = dictation.waveformLevels
        let fallback = Self.fallbackHeights
        let activeColor = theme.textPrimary
        let inactiveColor = theme.grabber

        return Canvas { context, size in
            let count = 28
            let gap: CGFloat = 3
            let preferredBarWidth: CGFloat = 3
            let totalWidth = CGFloat(count) * preferredBarWidth
                + CGFloat(count - 1) * gap
            guard size.width > 0, size.height > 0 else { return }

            let scale = min(1, size.width / totalWidth)
            let barWidth = preferredBarWidth * scale
            let actualGap = gap * scale
            let contentWidth = CGFloat(count) * barWidth
                + CGFloat(count - 1) * actualGap
            let startX = (size.width - contentWidth) / 2

            for index in 0..<count {
                let level = CGFloat(index < levels.count ? levels[index] : 0)
                let baseHeight = fallback[index]
                let height = min(
                    size.height,
                    max(4, baseHeight + level * (34 - baseHeight))
                )
                let rect = CGRect(
                    x: startX + CGFloat(index) * (barWidth + actualGap),
                    y: (size.height - height) / 2,
                    width: barWidth,
                    height: height
                )
                let color = index < 20 ? activeColor : inactiveColor
                context.fill(
                    Path(roundedRect: rect, cornerRadius: min(1.5, barWidth / 2)),
                    with: .color(color)
                )
            }
        }
        .frame(height: 36)
        .accessibilityHidden(true)
    }

    private static let fallbackHeights: [CGFloat] = [
        6, 10, 18, 26, 14, 8, 20, 30, 22, 12, 6, 16, 28,
        34, 24, 14, 10, 18, 12, 6, 4, 4, 4, 4, 4, 4, 4, 4
    ]

    private static func formatTime(_ interval: TimeInterval) -> String {
        guard interval.isFinite, interval > 0 else { return "0:00" }
        let totalSeconds = Int(interval.rounded(.down))
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}
