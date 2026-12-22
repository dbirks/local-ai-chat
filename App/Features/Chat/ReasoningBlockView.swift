import Foundation
import SwiftUI
import LACModels

/// Plain-text reasoning behind a quiet, collapsible disclosure.
@MainActor
public struct ReasoningBlockView: View {
    public let reasoning: String
    public let duration: Double?
    public let isStreaming: Bool

    @State private var isExpanded = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(reasoning: String, duration: Double? = nil, isStreaming: Bool = false) {
        self.reasoning = reasoning
        self.duration = duration
        self.isStreaming = isStreaming
    }

    public init(message: ChatMessage) {
        self.init(
            reasoning: message.reasoningContent ?? "",
            duration: message.reasoningDurationSeconds,
            isStreaming: message.status == .streaming
        )
    }

    public init(
        content: String,
        durationSeconds: Double? = nil,
        isStreaming: Bool = false
    ) {
        self.init(reasoning: content, duration: durationSeconds, isStreaming: isStreaming)
    }

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }
    private var title: String {
        if isStreaming { return "Thinking…" }
        guard let duration, duration.isFinite else { return "Thought" }
        let seconds = max(0, Int(duration.rounded()))
        return "Thought for \(seconds)s"
    }

    public var body: some View {
        if reasoning.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Button(action: { isExpanded.toggle() }) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(Typography.secondary.weight(.medium))
                            .foregroundStyle(theme.textSecondary)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.textTertiary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(minHeight: GlassTokens.minimumTouchTarget)
                .accessibilityLabel(title)
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("reasoning-disclosure")

                if isExpanded {
                    Text(reasoning)
                        .font(Typography.body)
                        .foregroundStyle(theme.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(14)
            .background(theme.groupedCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(theme.separator, lineWidth: 1)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isExpanded)
            .accessibilityIdentifier("reasoning-block")
        }
    }
}
