import Foundation
import SwiftUI
import LACModels
import LAFeatureState

/// The conversation reading surface. The composer is hosted by its parent;
/// this view only owns the empty state, message list, and floating jump control.
@MainActor
public struct ChatTimelineView: View {
    public let coordinator: AppCoordinator
    public let onReadAloud: ((ChatMessage) -> Void)?
    public let onOpenImage: ((ChatMessage) -> Void)?

    @State private var scrollPosition = ScrollPosition(idType: UUID.self)
    @State private var isUserInteracting = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        coordinator: AppCoordinator,
        onReadAloud: ((ChatMessage) -> Void)? = nil,
        onOpenImage: ((ChatMessage) -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.onReadAloud = onReadAloud
        self.onOpenImage = onOpenImage
    }

    private var chat: ChatSessionStore { coordinator.chatSessionStore }
    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }

    public var body: some View {
        Group {
            if chat.messages.isEmpty {
                EmptyHomeView(coordinator: coordinator)
            } else {
                timelineScrollView
            }
        }
        .onChange(of: chat.activeConversation?.id) { _, newID in
            chat.scrollToLatest()
            isUserInteracting = false
            guard let newID, let lastMessage = chat.messages.last,
                  lastMessage.conversationID == newID else { return }
            scrollPosition.scrollTo(id: lastMessage.id, anchor: .bottom)
        }
    }

    private var timelineScrollView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(chat.messages) { message in
                    MessageRowView(
                        coordinator: coordinator,
                        message: message,
                        onReadAloud: onReadAloud,
                        onOpenImage: onOpenImage
                    )
                    .id(message.id)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 20)
            .padding(.vertical, 24)
        }
        .defaultScrollAnchor(.bottom)
        .scrollPosition($scrollPosition, anchor: .bottom)
        .scrollDismissesKeyboard(.interactively)
        .onScrollPhaseChange { _, phase in
            isUserInteracting = phase == .tracking || phase == .interacting
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.visibleRect.maxY
                >= geometry.contentSize.height
                - geometry.contentInsets.bottom
                - 48
        } action: { _, isAtBottom in
            if isAtBottom {
                chat.scrollToLatest()
                isUserInteracting = false
            } else if isUserInteracting {
                // Only a deliberate scroll away from the bottom unpins the
                // timeline; content growth while following does not.
                chat.updateScrollPosition(isScrolledUp: true)
            }
        }
        .onChange(of: chat.messages.last?.id) { _, newID in
            guard let newID, !chat.isUserScrolledUp else { return }
            scrollPosition.scrollTo(id: newID, anchor: .bottom)
        }
        .overlay(alignment: .bottom) {
            if chat.isUserScrolledUp {
                jumpToLatestButton
            }
        }
        .background(theme.background)
        .accessibilityIdentifier("chat-timeline")
    }

    private var jumpToLatestButton: some View {
        Button {
            chat.scrollToLatest()
            if let lastMessage = chat.messages.last {
                withAnimation(reduceMotion ? nil : .snappy) {
                    scrollPosition.scrollTo(id: lastMessage.id, anchor: .bottom)
                }
            }
        } label: {
            Label("Jump to latest", systemImage: "arrow.down")
                .font(Typography.secondary.weight(.semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
        .quietGlassSurface(in: .capsule, interactive: true)
        .padding(.bottom, 12)
        .accessibilityIdentifier("jump-to-latest")
    }
}
