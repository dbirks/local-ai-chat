import SwiftUI

/// A compact-width slide-over drawer. The edge gesture is deliberately a narrow
/// overlay so it does not compete with the conversation's vertical scrolling;
/// once open, a horizontal drag on the drawer's right edge closes it again.
@MainActor
public struct PhoneDrawerContainerView<Sidebar: View, MainContent: View>: View {
    @Binding private var isOpen: Bool

    private let sidebar: Sidebar
    private let content: MainContent

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var dragOffset: CGFloat = 0
    @State private var isDragging = false

    public init(
        isOpen: Binding<Bool>,
        @ViewBuilder sidebar: () -> Sidebar,
        @ViewBuilder content: () -> MainContent
    ) {
        self._isOpen = isOpen
        self.sidebar = sidebar()
        self.content = content()
    }

    public var body: some View {
        GeometryReader { proxy in
            let drawerWidth = min(proxy.size.width * 0.82, 320)
            let restingOffset = isOpen ? 0 : -drawerWidth
            let offset = restingOffset + dragOffset
            let progress: CGFloat = drawerWidth == 0
                ? 0
                : max(0, min(1, 1 + offset / drawerWidth))

            ZStack(alignment: .leading) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(
                        RoundedRectangle(
                            cornerRadius: progress * 36,
                            style: .continuous
                        )
                    )

                if isOpen || progress > 0.001 {
                    Button(action: closeDrawer) {
                        Color.black
                            .opacity(Double(0.4 * progress))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close sidebar")
                    .accessibilityIdentifier("drawer-backdrop")
                }

                ZStack(alignment: .trailing) {
                    sidebar
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if isOpen {
                        // Keep row swipe-to-delete and vertical list
                        // scrolling independent of the drawer gesture.
                        Color.clear
                            .frame(width: 28)
                            .frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .gesture(closeGesture(drawerWidth: drawerWidth))
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: drawerWidth)
                .frame(maxHeight: .infinity)
                .offset(x: offset)
                .clipShape(Rectangle())
                .shadow(
                    color: .black.opacity(Double(0.25 * progress)),
                    radius: 24,
                    y: 10
                )
                .accessibilityIdentifier("phone-drawer")

                if !isOpen {
                    Color.clear
                        .frame(width: 28)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(openGesture(drawerWidth: drawerWidth))
                        .accessibilityHidden(true)
                }
            }
            .animation(springAnimation, value: isOpen)
            .onChange(of: isOpen) { _, _ in
                dragOffset = 0
                isDragging = false
            }
        }
    }

    private var springAnimation: Animation? {
        reduceMotion
            ? nil
            : .spring(response: 0.34, dampingFraction: 0.84, blendDuration: 0.18)
    }

    private func openGesture(drawerWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard !isOpen,
                      abs(value.translation.width) > abs(value.translation.height),
                      value.translation.width > 0 else { return }
                isDragging = true
                dragOffset = min(drawerWidth, max(0, value.translation.width))
            }
            .onEnded { value in
                guard isDragging else { return }
                let projectedWidth = value.predictedEndTranslation.width
                finishDrag(shouldOpen: projectedWidth > drawerWidth * 0.35)
            }
    }

    private func closeGesture(drawerWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard isOpen,
                      abs(value.translation.width) > abs(value.translation.height),
                      value.translation.width < 0 else { return }
                isDragging = true
                dragOffset = max(-drawerWidth, min(0, value.translation.width))
            }
            .onEnded { value in
                guard isDragging else { return }
                let projectedWidth = value.predictedEndTranslation.width
                finishDrag(shouldOpen: projectedWidth > -drawerWidth * 0.35)
            }
    }

    private func finishDrag(shouldOpen: Bool) {
        withAnimation(springAnimation) {
            isOpen = shouldOpen
            dragOffset = 0
            isDragging = false
        }
    }

    private func closeDrawer() {
        guard isOpen else { return }
        withAnimation(springAnimation) {
            isOpen = false
            dragOffset = 0
        }
    }
}
