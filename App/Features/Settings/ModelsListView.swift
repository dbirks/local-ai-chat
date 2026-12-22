import Foundation
import SwiftUI
import UIKit
import LACModels
import LAFeatureState
import LAPersistence

@MainActor
public struct ModelsListView: View {
    let coordinator: AppCoordinator

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    @Environment(\.colorScheme) private var colorScheme

    private var store: ModelsSettingsStore {
        coordinator.modelsSettingsStore
    }

    private var theme: ThemeColors {
        ThemeColors.resolved(for: colorScheme)
    }

    private var serverName: String {
        coordinator.serverProfile?.name ?? coordinator.setup.serverName
    }

    public var body: some View {
        List {
            Section(header: Text("Chat")) {
                modelRows(store.chatModels)
            }

            Section(header: Text("Voice and images")) {
                modelRows(store.voiceAndImageModels)
            }

            Section(header: Text("Hidden"), footer: hiddenFooter) {
                modelRows(store.hiddenModels)
            }
        }
        .listStyle(.insetGrouped)
        .quietSettingsListBackground()
        .accessibilityIdentifier("settings-models")
        .navigationTitle("Models")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: refresh) {
                    if store.isRefreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .accessibilityLabel("Refresh model list")
                .accessibilityHint("Fetches models and capabilities from \(serverName)")
                .disabled(store.isRefreshing)
            }
        }
        .refreshable {
            await store.refreshModels()
        }
    }

    @ViewBuilder
    private func modelRows(_ models: [ResolvedModel]) -> some View {
        let sortedModels = models.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }

        if sortedModels.isEmpty {
            Text("No models in this group")
                .font(Typography.secondary)
                .foregroundStyle(theme.textSecondary)
                .frame(minHeight: 52, alignment: .leading)
                .listRowBackground(theme.groupedCard)
        } else {
            ForEach(sortedModels, id: \.id) { model in
                NavigationLink {
                    ModelEditorView(coordinator: coordinator, modelID: model.id)
                } label: {
                    ModelListRow(model: model)
                }
                .listRowBackground(theme.groupedCard)
            }
        }
    }

    @ViewBuilder
    private var hiddenFooter: some View {
        if let message = store.errorMessage {
            Text(message)
                .font(Typography.caption)
                .foregroundStyle(theme.destructiveText)
        }
    }

    private func refresh() {
        Task {
            await store.refreshModels()
        }
    }
}

@MainActor
struct ModelListRow: View {
    let model: ResolvedModel

    @Environment(\.colorScheme) private var colorScheme

    private var theme: ThemeColors {
        ThemeColors.resolved(for: colorScheme)
    }

    private var capabilities: [ModelCapability] {
        let effective = model.effectiveCapabilities
        return [.vision, .tools, .reasoning].filter { effective.contains($0) }
    }

    private var accessibilityText: String {
        var text = "\(model.displayName), \(model.id)"
        if !capabilities.isEmpty {
            text += ", " + capabilities.map(\.rawValue).joined(separator: ", ")
        }
        return text
    }

    public var body: some View {
        HStack(spacing: 12) {
            ResolvedModelIconTile(model: model, size: GlassTokens.tileSizeRow)

            VStack(alignment: .leading, spacing: 3) {
                Text(model.displayName)
                    .font(Typography.rowTitle)
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                Text(model.id)
                    .font(Typography.modelID)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            if !capabilities.isEmpty {
                HStack(spacing: 5) {
                    ForEach(capabilities, id: \.self) { capability in
                        ModelCapabilityBadge(systemName: symbol(for: capability))
                    }
                }
            }

            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(theme.textSecondary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 52, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private func symbol(for capability: ModelCapability) -> String {
        switch capability {
        case .vision:
            return "eye"
        case .tools:
            return "wrench.and.screwdriver"
        case .reasoning:
            return "sparkles"
        default:
            return "circle"
        }
    }
}

struct ModelCapabilityBadge: View {
    let systemName: String

    @Environment(\.colorScheme) private var colorScheme

    public var body: some View {
        let theme = ThemeColors.resolved(for: colorScheme)
        return Image(systemName: systemName)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(theme.textSecondary)
            .frame(width: 24, height: 24)
            .background(Circle().fill(theme.raisedFill))
            .accessibilityHidden(true)
    }
}

/// Loads a model's persisted photo without putting UIKit images in the core
/// model contracts. The asset ID remains the only photo reference in CloudKit.
@MainActor
struct ResolvedModelIconTile: View {
    let model: ResolvedModel
    let size: CGFloat

    @State private var photoData: Data?
    @State private var loadedAssetID: String?

    public var body: some View {
        ModelIconTile(
            icon: model.icon,
            color: model.color,
            photoImage: photoData.flatMap { UIImage(data: $0) },
            size: size
        )
        .task(id: model.icon) {
            await loadPhoto()
        }
    }

    private func loadPhoto() async {
        guard case .photo(let assetID) = model.icon else {
            photoData = nil
            loadedAssetID = nil
            return
        }
        guard loadedAssetID != assetID else { return }
        loadedAssetID = assetID

        do {
            let store = try AssetStore()
            let data = try await store.loadAsset(assetID: assetID)
            guard !Task.isCancelled, UIImage(data: data) != nil else {
                photoData = nil
                return
            }
            photoData = data
        } catch {
            photoData = nil
        }
    }
}
