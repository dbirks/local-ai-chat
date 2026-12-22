import Foundation
import SwiftUI
import Textual
import LACModels

/// Renders stable Markdown blocks and a throttled streaming tail.
@MainActor
public struct MessageBodyView: View {
    private let messageID: UUID?
    private let markdown: String
    private let streaming: Bool

    @State private var buffer: StreamingMarkdownBuffer
    @State private var requestedMarkdown: String
    @State private var requestedStreaming: Bool
    @State private var updateRevision = 0
    @State private var caretOpacity = 1.0

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(message: ChatMessage) {
        let isStreaming = message.status == .streaming
        self.messageID = message.id
        self.markdown = message.content
        self.streaming = isStreaming
        _buffer = State(
            initialValue: StreamingMarkdownBuffer(
                markdown: message.content,
                isStreaming: isStreaming
            )
        )
        _requestedMarkdown = State(initialValue: message.content)
        _requestedStreaming = State(initialValue: isStreaming)
    }

    public init(markdown: String, isStreaming: Bool = false) {
        self.messageID = nil
        self.markdown = markdown
        self.streaming = isStreaming
        _buffer = State(
            initialValue: StreamingMarkdownBuffer(
                markdown: markdown,
                isStreaming: isStreaming
            )
        )
        _requestedMarkdown = State(initialValue: markdown)
        _requestedStreaming = State(initialValue: isStreaming)
    }

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(buffer.blocks) { block in
                MessageBlockView(block: block, theme: theme)
                    .id(block.id)
            }
            if streaming {
                Circle()
                    .fill(theme.textPrimary)
                    .frame(width: 9, height: 9)
                    .opacity(caretOpacity)
                    .animation(
                        reduceMotion ? nil : .easeInOut(duration: 0.45),
                        value: caretOpacity
                    )
                    .accessibilityHidden(true)
            }
        }
        .font(Typography.messageBody)
        .foregroundStyle(theme.textPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: updateRevision) {
            guard updateRevision > 0 else { return }
            // Coalesce bursts of SSE deltas; the previous task is cancelled by
            // SwiftUI when the revision changes. Terminal updates render at once.
            if requestedStreaming {
                try? await Task.sleep(for: .milliseconds(40))
            }
            guard !Task.isCancelled else { return }
            buffer.update(
                markdown: requestedMarkdown,
                isStreaming: requestedStreaming
            )
        }
        .task(id: "\(streaming)-\(reduceMotion)") {
            guard streaming, !reduceMotion else {
                caretOpacity = 1
                return
            }
            while !Task.isCancelled {
                caretOpacity = 0.35
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                caretOpacity = 1
                try? await Task.sleep(for: .milliseconds(450))
            }
        }
        .onChange(of: markdown) { _, newValue in
            requestUpdate(markdown: newValue, streaming: streaming)
        }
        .onChange(of: streaming) { _, newValue in
            requestUpdate(markdown: markdown, streaming: newValue)
        }
        .onChange(of: messageID) { _, _ in
            resetBuffer()
        }
        .onChange(of: reduceMotion) { _, _ in
            caretOpacity = 1
        }
        .accessibilityIdentifier("message-body")
    }

    private func requestUpdate(markdown: String, streaming: Bool) {
        requestedMarkdown = markdown
        requestedStreaming = streaming
        updateRevision += 1
    }

    private func resetBuffer() {
        buffer = StreamingMarkdownBuffer(markdown: markdown, isStreaming: streaming)
        requestedMarkdown = markdown
        requestedStreaming = streaming
        updateRevision += 1
    }
}

@MainActor
private struct MessageBlockView: View {
    let block: StreamingMarkdownBuffer.Block
    let theme: ThemeColors

    var body: some View {
        if block.isCode {
            CodeBlockView(
                code: block.code ?? "",
                language: block.language,
                isStreaming: block.isStreaming
            )
        } else {
            StructuredText(markdown: block.renderMarkdown)
                .textual.structuredTextStyle(.gitHub)
                .textual.overflowMode(.wrap)
                .font(Typography.messageBody)
                .foregroundStyle(theme.textPrimary)
                .textual.textSelection(.enabled)
        }
    }
}
