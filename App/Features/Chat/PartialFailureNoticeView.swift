import SwiftUI
import LACModels

/// One-time, dismissible Quiet Glass notice shown when a single optional
/// modality (dictation, read aloud, images, live voice) is down while chat
/// keeps working (research §10, Screen 20). The affected control is hidden;
/// this notice explains why and reassures the user.
public struct PartialFailureNoticeView: View {
    public init(
        modality: FeatureModality,
        serverName: String,
        onDismiss: @escaping () -> Void
    ) {
        self.modality = modality
        self.serverName = serverName
        self.onDismiss = onDismiss
    }

    private let modality: FeatureModality
    private let serverName: String
    private let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }

    private var title: String {
        switch modality {
        case .dictation: "Dictation isn't responding"
        case .speech: "Read aloud isn't responding"
        case .imageGeneration: "Images aren't responding"
        case .realtime: "Live voice isn't responding"
        case .chat, .vision: "A feature isn't responding"
        }
    }

    private var bodyText: String {
        switch modality {
        case .dictation: "The mic is hidden until it's back. Chat works as normal."
        case .speech: "Listen controls are hidden until it's back. Chat works as normal."
        case .imageGeneration: "Image creation is hidden until it's back. Chat works as normal."
        case .realtime: "Live voice is hidden until it's back. Chat works as normal."
        case .chat, .vision: "This feature is hidden until it's back. Chat works as normal."
        }
    }

    private var symbolName: String {
        switch modality {
        case .dictation: "mic.slash"
        case .speech: "speaker.slash"
        case .imageGeneration: "photo"
        case .realtime: "waveform"
        case .chat, .vision: "exclamationmark.triangle"
        }
    }

    public var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.statusWarningTintBackground)
                .frame(width: 30, height: 30)
                .overlay {
                    Image(systemName: symbolName)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.statusWarning)
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                Text(bodyText)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textTertiary)
            }

            Spacer(minLength: 8)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel("Dismiss notice")
        }
        .padding(.vertical, 10)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .quietGlassSurface(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("\(title). \(bodyText) Server: \(serverName).")
        .accessibilityIdentifier("partial-failure-notice")
    }
}

#Preview {
    ZStack {
        ThemeColors.resolved(for: .dark).background.ignoresSafeArea()
        VStack(spacing: 16) {
            PartialFailureNoticeView(
                modality: .dictation,
                serverName: "homelab",
                onDismiss: {}
            )
            PartialFailureNoticeView(
                modality: .realtime,
                serverName: "homelab",
                onDismiss: {}
            )
        }
        .padding(.horizontal, 16)
    }
    .preferredColorScheme(.dark)
}
