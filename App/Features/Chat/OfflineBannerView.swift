import SwiftUI

/// Floating Quiet Glass banner shown while the homelab server is unreachable
/// (research §9, Screen 19). The conversation and composer stay interactive
/// underneath; this banner reports connection state and offers a manual retry.
///
/// The banner is a polite status region: the initial failure and retry result
/// are announced, but countdown ticks do not interrupt VoiceOver.
public struct OfflineBannerView: View {
    public init(
        serverName: String,
        retryInSeconds: Int?,
        isRetrying: Bool,
        queuedCount: Int,
        onRetry: @escaping () -> Void
    ) {
        self.serverName = serverName
        self.retryInSeconds = retryInSeconds
        self.isRetrying = isRetrying
        self.queuedCount = queuedCount
        self.onRetry = onRetry
    }

    private let serverName: String
    private let retryInSeconds: Int?
    private let isRetrying: Bool
    private let queuedCount: Int
    private let onRetry: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }

    private var statusLine: String {
        if isRetrying {
            return "Reconnecting to \(serverName)…"
        }
        if let retryInSeconds {
            return "\(serverName) isn't answering · Retrying in \(retryInSeconds) s"
        }
        return "\(serverName) isn't answering"
    }

    private var queuedLine: String? {
        guard queuedCount > 0 else { return nil }
        return queuedCount == 1
            ? "1 message queued"
            : "\(queuedCount) messages queued"
    }

    public var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(theme.statusWarning)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(statusLine)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                if let queuedLine {
                    Text(queuedLine)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.textTertiary)
                }
            }

            Spacer(minLength: 8)

            Button(action: onRetry) {
                Text("Retry")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.textSecondary)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
            }
            .buttonStyle(.plain)
            .quietGlassSurface(
                in: RoundedRectangle(cornerRadius: 17, style: .continuous),
                interactive: true
            )
            .disabled(isRetrying)
            .opacity(isRetrying ? 0.5 : 1)
            .accessibilityHint("Tries the homelab connection now")
        }
        .padding(.vertical, 10)
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .quietGlassSurface(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("offline-banner")
    }
}

#Preview {
    ZStack {
        ThemeColors.resolved(for: .dark).background.ignoresSafeArea()
        VStack(spacing: 16) {
            OfflineBannerView(
                serverName: "homelab",
                retryInSeconds: 8,
                isRetrying: false,
                queuedCount: 3,
                onRetry: {}
            )
            OfflineBannerView(
                serverName: "homelab",
                retryInSeconds: nil,
                isRetrying: true,
                queuedCount: 0,
                onRetry: {}
            )
            OfflineBannerView(
                serverName: "homelab",
                retryInSeconds: nil,
                isRetrying: false,
                queuedCount: 1,
                onRetry: {}
            )
        }
        .padding(.horizontal, 16)
    }
    .preferredColorScheme(.dark)
}
