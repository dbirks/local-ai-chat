import SwiftUI
import UIKit

/// A fenced code block with the chrome owned by the app rather than Textual.
@MainActor
public struct CodeBlockView: View {
    public let code: String
    public let language: String?
    public let isStreaming: Bool

    @State private var copied = false
    @Environment(\.colorScheme) private var colorScheme

    public init(code: String, language: String? = nil, isStreaming: Bool = false) {
        self.code = code
        self.language = language
        self.isStreaming = isStreaming
    }

    public init(code: String, language: String? = nil, streaming: Bool) {
        self.init(code: code, language: language, isStreaming: streaming)
    }

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }
    private var displayedLanguage: String {
        guard let language, !language.trimmingCharacters(in: .whitespaces).isEmpty else {
            return "code"
        }
        return language
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(displayedLanguage)
                    .font(Typography.caption)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Button(action: copyCode) {
                    Label(
                        copied ? "Copied" : "Copy",
                        systemImage: copied ? "checkmark" : "doc.on.doc"
                    )
                    .font(Typography.caption.weight(.semibold))
                    .foregroundStyle(theme.textSecondary)
                }
                .frame(minWidth: GlassTokens.minimumTouchTarget, minHeight: GlassTokens.minimumTouchTarget)
                .accessibilityIdentifier("copy-code")
                .accessibilityLabel(copied ? "Copied" : "Copy code")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)

            Divider()
                .foregroundStyle(theme.codeBlockBorder)

            ScrollView(.horizontal) {
                Text(code)
                    .font(Typography.monoFootnote)
                    .foregroundStyle(theme.textPrimary)
                    .fixedSize(horizontal: true, vertical: false)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
            }
            .frame(maxWidth: .infinity)
            .scrollIndicators(.hidden)
        }
        .background(theme.codeBlock, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(theme.codeBlockBorder, lineWidth: 1)
        }
        .accessibilityIdentifier("code-block")
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            copied = false
        }
        .onChange(of: code) { _, _ in
            copied = false
        }
    }

    private func copyCode() {
        UIPasteboard.general.string = code
        copied = true
    }
}
