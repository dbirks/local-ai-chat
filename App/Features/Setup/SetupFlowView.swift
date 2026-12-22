import SwiftUI
import LAFeatureState

/// The first-run flow: connect, review what was found, then finish setup.
/// The store remains the source of truth so a failed connection never advances.
@MainActor
public struct SetupFlowView: View {
    @Bindable var store: SetupStore
    private let onFinished: () -> Void

    @State private var hasFinished = false

    public init(store: SetupStore, onFinished: @escaping () -> Void) {
        self.store = store
        self.onFinished = onFinished
    }

    private func finish() {
        guard !hasFinished else { return }
        hasFinished = true
        onFinished()
    }

    public var body: some View {
        NavigationStack {
            Group {
                switch store.step {
                case .connect:
                    SetupConnectView(store: store)
                case .found:
                    SetupFoundView(store: store, onFinished: finish)
                case .complete:
                    // The caller normally replaces this flow from onFinished.
                    // Keep the completed state empty rather than showing a
                    // second, actionable setup screen during that transition.
                    EmptyView()
                }
            }
        }
        .onChange(of: store.step) { _, step in
            if step == .complete {
                finish()
            }
        }
    }
}

/// A crisp, high-contrast primary action shared by setup and server settings.
/// It deliberately uses the theme's semantic polarity instead of a fixed dark
/// fill so the same action remains legible in light mode.
struct SetupPrimaryAction: View {
    let title: String
    let loadingTitle: String
    let isLoading: Bool
    let isDisabled: Bool
    let identifier: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    init(
        title: String,
        loadingTitle: String,
        isLoading: Bool = false,
        isDisabled: Bool = false,
        identifier: String = "",
        action: @escaping () -> Void
    ) {
        self.title = title
        self.loadingTitle = loadingTitle
        self.isLoading = isLoading
        self.isDisabled = isDisabled
        self.identifier = identifier
        self.action = action
    }

    private var theme: ThemeColors {
        ThemeColors.resolved(for: colorScheme)
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isLoading {
                    ProgressView()
                        .tint(theme.primaryActionForeground)
                }
                Text(isLoading ? loadingTitle : title)
                    .font(Typography.rowTitle.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(theme.primaryActionBackground, in: Capsule())
            .foregroundStyle(theme.primaryActionForeground)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled || isLoading)
        .opacity((isDisabled || isLoading) ? 0.55 : 1)
        .accessibilityIdentifier(identifier)
    }
}
