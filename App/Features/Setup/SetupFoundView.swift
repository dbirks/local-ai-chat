import SwiftUI
import LACModels
import LANetworking
import LAFeatureState

/// The ready screen shown after discovery succeeds. Capability chips and model
/// suggestions are derived from the discovery summary, never from a static list
/// of features that the server may not provide.
@MainActor
public struct SetupFoundView: View {
    @Bindable var store: SetupStore
    private let onFinished: () -> Void

    @State private var isStarting = false
    @State private var startError: String?

    @Environment(\.colorScheme) private var colorScheme

    public init(store: SetupStore, onFinished: @escaping () -> Void) {
        self.store = store
        self.onFinished = onFinished
    }

    private var theme: ThemeColors {
        ThemeColors.resolved(for: colorScheme)
    }

    private var summary: DiscoverySummary? {
        store.discoverySummary
    }

    private var latencyMs: Int {
        summary?.latencyMs ?? 0
    }

    private var detectedCapabilities: Set<ModelCapability> {
        var capabilities: Set<ModelCapability> = []
        for model in (summary?.models ?? []) where !model.detectedCapabilities.contains(.hidden) {
            capabilities.formUnion(model.detectedCapabilities)
        }
        return capabilities
    }

    private var capabilityChips: [CapabilityChip] {
        let detected = detectedCapabilities
        var chips: [CapabilityChip] = []

        if detected.contains(.chat) {
            chips.append(CapabilityChip(title: "Chat", symbol: "message", color: .gray))
        }
        if detected.contains(.vision) {
            chips.append(CapabilityChip(title: "Vision", symbol: "eye", color: .teal))
        }
        if detected.contains(.dictation) {
            chips.append(CapabilityChip(title: "Dictation", symbol: "mic", color: .blue))
        }
        if detected.contains(.speech) {
            chips.append(CapabilityChip(title: "Read aloud", symbol: "speaker.wave.2", color: .blue))
        }
        if detected.contains(.realtime) {
            chips.append(CapabilityChip(title: "Live voice", symbol: "waveform", color: .teal))
        }
        if detected.contains(.imageGeneration) {
            chips.append(CapabilityChip(title: "Images", symbol: "photo", color: .orange))
        }
        return chips
    }

    private var suggestedModels: [ModelDescriptor] {
        guard let summary else { return [] }
        return summary.models.filter { model in
            !model.detectedCapabilities.contains(.hidden)
                && model.detectedCapabilities.contains(.chat)
        }
    }

    private var hasChatModel: Bool {
        summary?.models.contains { model in
            !model.detectedCapabilities.contains(.hidden)
                && model.detectedCapabilities.contains(.chat)
        } == true
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header

                if !capabilityChips.isEmpty {
                    LazyVGrid(
                        columns: [
                            GridItem(.adaptive(minimum: 112), spacing: 8)
                        ],
                        spacing: 8
                    ) {
                        ForEach(capabilityChips) { chip in
                            capabilityChip(chip)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Suggested names")
                        .font(Typography.caption)
                        .foregroundStyle(theme.textSecondary)

                    if suggestedModels.isEmpty {
                        Text("No chat models were detected.")
                            .font(Typography.secondary)
                            .foregroundStyle(theme.textSecondary)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                theme.groupedCard,
                                in: RoundedRectangle(
                                    cornerRadius: GlassTokens.cardCornerRadius,
                                    style: .continuous
                                )
                            )
                    } else {
                        suggestedNamesCard
                    }
                }

                if !hasChatModel {
                    Text("Connect a chat model before starting.")
                        .font(Typography.caption)
                        .foregroundStyle(theme.textSecondary)
                }

                if let message = startError ?? store.errorMessage {
                    Text(message)
                        .font(Typography.secondary)
                        .foregroundStyle(theme.statusWarning)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            theme.statusWarningTintBackground,
                            in: RoundedRectangle(
                                cornerRadius: GlassTokens.cardCornerRadius,
                                style: .continuous
                            )
                        )
                }

                SetupPrimaryAction(
                    title: "Start chatting",
                    loadingTitle: "Starting…",
                    isLoading: isStarting,
                    isDisabled: !hasChatModel,
                    identifier: "setup-start-chatting-button",
                    action: {
                        Task { @MainActor in await startChatting() }
                    }
                )
                .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            .padding(.top, 24)
            .padding(.bottom, 34)
        }
        .background(theme.background)
        .accessibilityIdentifier("setup-found")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .accessibilityHidden(true)
                Text("Connected · \(latencyMs) ms")
            }
            .font(Typography.secondary.weight(.semibold))
            .foregroundStyle(theme.statusOK)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(theme.statusOkTintBackground, in: Capsule())

            Text("\(store.serverName) is ready")
                .font(Typography.title)
                .foregroundStyle(theme.textPrimary)

            Text("Here’s what it offers. Only these show up in the app.")
                .font(Typography.secondary)
                .foregroundStyle(theme.textSecondary)
        }
    }

    @ViewBuilder
    private func capabilityChip(_ chip: CapabilityChip) -> some View {
        let pair = theme.tilePair(for: chip.color)
        HStack(spacing: 6) {
            Image(systemName: chip.symbol)
                .font(Typography.caption.weight(.semibold))
                .accessibilityHidden(true)
            Text(chip.title)
                .font(Typography.caption.weight(.semibold))
        }
        .foregroundStyle(pair.foreground)
        .padding(.horizontal, 10)
        .frame(minHeight: GlassTokens.chipHeight)
        .background(pair.background, in: Capsule())
    }

    private var suggestedNamesCard: some View {
        VStack(spacing: 0) {
            ForEach(suggestedModels) { model in
                HStack(spacing: 12) {
                    ModelIconTile(
                        icon: icon(for: model),
                        color: color(for: model),
                        size: GlassTokens.tileSizeRow
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayName(for: model))
                            .font(Typography.rowTitle.weight(.semibold))
                            .foregroundStyle(theme.textPrimary)
                        Text(model.id)
                            .font(Typography.modelID)
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 8)
                    Image(systemName: "checkmark")
                        .foregroundStyle(theme.statusOK)
                        .accessibilityLabel("Found")
                }
                .padding(.vertical, 10)

                if model.id != suggestedModels.last?.id {
                    Divider()
                        .background(theme.separator)
                }
            }
        }
        .padding(.horizontal, 14)
        .background(
            theme.groupedCard,
            in: RoundedRectangle(
                cornerRadius: GlassTokens.cardCornerRadius,
                style: .continuous
            )
        )
    }

    private func displayName(for model: ModelDescriptor) -> String {
        if let suggested = summary?.suggestedDisplayNames[model.id],
           !suggested.isEmpty {
            return suggested
        }
        return ModelNameTidier.tidy(model.id)
    }

    private func icon(for model: ModelDescriptor) -> ModelIcon {
        let capabilities = model.detectedCapabilities
        if capabilities.contains(.imageGeneration) {
            return .sparkle
        }
        if capabilities.contains(.dictation)
            || capabilities.contains(.speech)
            || capabilities.contains(.realtime) {
            return .bolt
        }
        if capabilities.contains(.vision) {
            return .eye
        }
        return .robot
    }

    private func color(for model: ModelDescriptor) -> ModelTileColor {
        let capabilities = model.detectedCapabilities
        if capabilities.contains(.imageGeneration) {
            return .orange
        }
        if capabilities.contains(.dictation) || capabilities.contains(.speech) {
            return .blue
        }
        if capabilities.contains(.realtime) || capabilities.contains(.vision) {
            return .teal
        }
        return .purple
    }

    private func startChatting() async {
        guard !isStarting else { return }
        guard hasChatModel else {
            startError = "Connect a chat model before starting."
            return
        }

        isStarting = true
        startError = nil
        defer { isStarting = false }

        await store.completeSetup()
        if store.step == .complete {
            onFinished()
        } else {
            startError = store.errorMessage ?? "Setup could not be completed."
        }
    }

    private struct CapabilityChip: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let color: ModelTileColor

        init(title: String, symbol: String, color: ModelTileColor) {
            self.id = title
            self.title = title
            self.symbol = symbol
            self.color = color
        }
    }
}
