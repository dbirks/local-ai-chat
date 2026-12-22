import Foundation
import SwiftUI
import UIKit
import PhotosUI
import LACModels
import LAFeatureState
import LAPersistence

@MainActor
public struct ModelEditorView: View {
    let coordinator: AppCoordinator
    let modelID: String
    let descriptor: ModelDescriptor

    @State private var draft: ModelCustomization
    @State private var photoItem: PhotosPickerItem?
    @State private var isSaving = false
    @State private var isImportingPhoto = false
    @State private var showCopied = false
    @State private var saveMessage: String?

    @Environment(\.colorScheme) private var colorScheme

    public init(coordinator: AppCoordinator, modelID: String) {
        self.coordinator = coordinator
        self.modelID = modelID

        if let model = coordinator.modelsSettingsStore.resolvedModels.first(where: {
            $0.id == modelID
        }) {
            self.descriptor = model.descriptor
            self._draft = State(initialValue: model.customization ?? ModelCustomization(
                rawModelID: model.id,
                displayName: model.displayName
            ))
        } else {
            let fallback = ModelDescriptor(id: modelID)
            self.descriptor = fallback
            self._draft = State(initialValue: ModelCustomization(
                rawModelID: modelID,
                displayName: modelID
            ))
        }
    }

    public init(coordinator: AppCoordinator, model: ResolvedModel) {
        self.coordinator = coordinator
        self.modelID = model.id
        self.descriptor = model.descriptor
        self._draft = State(initialValue: model.customization ?? ModelCustomization(
            rawModelID: model.id,
            displayName: model.displayName
        ))
    }

    private var theme: ThemeColors {
        ThemeColors.resolved(for: colorScheme)
    }

    private var serverName: String {
        coordinator.serverProfile?.name ?? coordinator.setup.serverName
    }

    private var previewModel: ResolvedModel {
        ResolvedModel(descriptor: descriptor, customization: draft)
    }

    private var previewName: String {
        let trimmed = draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? descriptor.id : trimmed
    }

    private var editableCapabilities: [ModelCapability] {
        [.vision, .tools, .reasoning]
    }

    private var iconColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)
    }

    private var colorColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 4), count: 6)
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                ResolvedModelIconTile(model: previewModel, size: GlassTokens.tileSizeEditor)
                Text(previewName)
                    .font(Typography.title2)
                    .foregroundStyle(theme.textPrimary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 16)
            .padding(.bottom, 8)

            List {
                Section(header: Text("Name and ID")) {
                    HStack(spacing: 12) {
                        Text("Display Name")
                            .font(Typography.secondary)
                            .foregroundStyle(theme.textSecondary)
                            .frame(width: 88, alignment: .leading)
                        TextField("Display name", text: displayNameBinding)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityLabel("Display name")
                    }
                    .frame(minHeight: 46, alignment: .leading)
                    .listRowBackground(theme.groupedCard)

                    Button(action: copyModelID) {
                        HStack(spacing: 12) {
                            Text("ID")
                                .font(Typography.secondary)
                                .foregroundStyle(theme.textSecondary)
                                .frame(width: 88, alignment: .leading)
                            Text(descriptor.id)
                                .font(Typography.modelID)
                                .foregroundStyle(theme.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            if showCopied {
                                Text("Copied")
                                    .font(Typography.caption)
                                    .foregroundStyle(theme.statusOK)
                            } else {
                                Image(systemName: "doc.on.doc")
                                    .foregroundStyle(theme.textSecondary)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 46, alignment: .leading)
                    .listRowBackground(theme.groupedCard)
                    .accessibilityLabel("Copy model ID")
                }

                Section(header: Text("Icon")) {
                    LazyVGrid(columns: iconColumns, spacing: 8) {
                        ForEach(ModelIcon.presetCases, id: \.self) { icon in
                            iconButton(for: icon)
                        }
                        photoPickerButton
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowBackground(theme.sheetCard)
                    .listRowInsets(EdgeInsets())
                }

                Section(header: Text("Color")) {
                    LazyVGrid(columns: colorColumns, spacing: 4) {
                        ForEach(ModelTileColor.allCases, id: \.self) { color in
                            colorButton(for: color)
                        }
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(theme.groupedCard)
                }

                Section(header: Text("What it can do")) {
                    ForEach(editableCapabilities, id: \.self) { capability in
                        capabilityRow(for: capability)
                    }
                    Toggle("Hide from the model menu", isOn: hiddenBinding)
                        .frame(minHeight: 46, alignment: .leading)
                        .listRowBackground(theme.groupedCard)
                }

                Section(footer: saveFooter) {
                    Button(action: save) {
                        HStack {
                            if isSaving {
                                ProgressView()
                            }
                            Text(isSaving ? "Saving…" : "Save changes")
                                .font(Typography.rowTitle.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            theme.primaryActionBackground,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .foregroundStyle(theme.primaryActionForeground)
                    }
                    .disabled(isSaving || isImportingPhoto)
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.insetGrouped)
            .quietSettingsListBackground()
        }
        .background(theme.background)
        .accessibilityIdentifier("settings-model-editor")
        .navigationTitle("Edit model")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Save", action: save)
                    .disabled(isSaving || isImportingPhoto)
            }
        }
    }

    @ViewBuilder
    private var saveFooter: some View {
        if let saveMessage {
            Text(saveMessage)
                .font(Typography.caption)
                .foregroundStyle(theme.textSecondary)
        } else {
            Text("Your changes are saved to this device and shared model settings when you tap Save.")
                .font(Typography.caption)
                .foregroundStyle(theme.textSecondary)
        }
    }

    private var displayNameBinding: Binding<String> {
        Binding(
            get: { draft.displayName },
            set: { draft.displayName = $0; saveMessage = nil }
        )
    }

    private var hiddenBinding: Binding<Bool> {
        Binding(
            get: { draft.hidden },
            set: { draft.hidden = $0; saveMessage = nil }
        )
    }

    private var photoSelectionBinding: Binding<PhotosPickerItem?> {
        Binding(
            get: { photoItem },
            set: { newItem in
                photoItem = newItem
                guard let newItem else { return }
                Task {
                    await importPhoto(newItem)
                }
            }
        )
    }

    private func iconButton(for icon: ModelIcon) -> some View {
        let selected = draft.icon == icon
        let pair = theme.tilePair(for: draft.color)
        return Button {
            draft.icon = icon
            saveMessage = nil
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(theme.raisedFill)
                ModelIconTile(icon: icon, color: draft.color, size: 32)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(pair.foreground, lineWidth: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.label(for: icon))
        .accessibilityValue(selected ? "Selected" : "Not selected")
    }

    private var photoPickerButton: some View {
        let selected: Bool = {
            if case .photo = draft.icon { return true }
            return false
        }()
        let pair = theme.tilePair(for: draft.color)
        return PhotosPicker(selection: photoSelectionBinding, matching: .images) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(theme.raisedFill)
                if isImportingPhoto {
                    ProgressView()
                } else {
                    ModelIconTile(
                        icon: .photo(assetID: "photo-picker"),
                        color: draft.color,
                        size: 32
                    )
                }
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(pair.foreground, lineWidth: 2)
                }
            }
        }
        .accessibilityLabel("Choose a photo")
    }

    private func colorButton(for color: ModelTileColor) -> some View {
        let selected = draft.color == color
        let pair = theme.tilePair(for: color)
        return Button {
            draft.color = color
            saveMessage = nil
        } label: {
            ZStack {
                Circle()
                    .fill(pair.foreground)
                    .frame(width: 32, height: 32)
                if selected {
                    Circle()
                        .stroke(theme.focusRing, lineWidth: 2)
                        .frame(width: 40, height: 40)
                }
            }
            .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(color.rawValue.capitalized)
        .accessibilityValue(selected ? "Selected" : "Not selected")
    }

    private func capabilityRow(for capability: ModelCapability) -> some View {
        let isOverridden = draft.capabilityOverrides[capability] != nil
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(Self.title(for: capability))
                    .font(Typography.rowTitle)
                    .foregroundStyle(theme.textPrimary)
                Text(provenance(for: capability))
                    .font(Typography.caption)
                    .foregroundStyle(theme.textSecondary)
            }
            Spacer(minLength: 4)
            if isOverridden {
                Button("Reset") {
                    draft.capabilityOverrides.removeValue(forKey: capability)
                    saveMessage = nil
                }
                .font(Typography.caption)
                .foregroundStyle(theme.statusInfo)
                .accessibilityLabel("Reset \(Self.title(for: capability))")
            }
            Toggle("", isOn: capabilityBinding(for: capability))
                .labelsHidden()
                .accessibilityLabel(Self.title(for: capability))
        }
        .frame(minHeight: 46, alignment: .leading)
        .listRowBackground(theme.groupedCard)
    }

    private func capabilityBinding(for capability: ModelCapability) -> Binding<Bool> {
        Binding(
            get: {
                draft.capabilityOverrides[capability]
                    ?? descriptor.detectedCapabilities.contains(capability)
            },
            set: {
                draft.capabilityOverrides[capability] = $0
                saveMessage = nil
            }
        )
    }

    private func provenance(for capability: ModelCapability) -> String {
        if draft.capabilityOverrides[capability] != nil {
            return "Set by you"
        }
        if descriptor.detectedCapabilities.contains(capability) {
            return "Found on \(serverName)"
        }
        return "Not detected"
    }

    private static func title(for capability: ModelCapability) -> String {
        switch capability {
        case .vision:
            return "Vision"
        case .tools:
            return "Tools"
        case .reasoning:
            return "Reasoning"
        default:
            return capability.rawValue.capitalized
        }
    }

    private static func label(for icon: ModelIcon) -> String {
        switch icon {
        case .robot:
            return "Robot (default)"
        case .sparkle:
            return "Sparkle"
        case .eye:
            return "Eye"
        case .code:
            return "Code"
        case .bolt:
            return "Bolt"
        case .leaf:
            return "Leaf"
        case .cube:
            return "Cube"
        case .mountain:
            return "Mountain"
        case .flame:
            return "Flame"
        case .photo(_):
            return "Choose a photo"
        }
    }

    private func copyModelID() {
        UIPasteboard.general.string = descriptor.id
        showCopied = true
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            showCopied = false
        }
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        saveMessage = nil

        Task {
            var updated = draft
            let trimmed = updated.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            updated.displayName = trimmed.isEmpty ? descriptor.id : trimmed
            draft = updated

            await coordinator.modelsSettingsStore.saveCustomization(updated)
            coordinator.refreshCapabilities()
            isSaving = false

            if let error = coordinator.modelsSettingsStore.errorMessage {
                saveMessage = error
            } else {
                saveMessage = "Saved"
            }
        }
    }

    private func importPhoto(_ item: PhotosPickerItem) async {
        isImportingPhoto = true
        defer { isImportingPhoto = false }

        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let jpeg = Self.squareJPEG(data: data) else {
                saveMessage = "Couldn’t read that photo. Try another image."
                return
            }

            // A fresh ID also invalidates the tile's photo-loading task when a
            // user replaces an existing photo with another image.
            let assetID = "model-icon-\(UUID().uuidString).jpg"
            let store = try AssetStore()
            try await store.saveAsset(jpeg, assetID: assetID)
            draft.icon = .photo(assetID: assetID)
            saveMessage = "Photo ready. Tap Save to keep this change."
        } catch {
            saveMessage = "Couldn’t import that photo. Try another image."
        }
    }

    @MainActor
    private static func squareJPEG(data: Data) -> Data? {
        guard let image = UIImage(data: data),
              image.size.width > 0,
              image.size.height > 0 else {
            return nil
        }

        let side = min(image.size.width, image.size.height)
        let crop = CGRect(
            x: (image.size.width - side) / 2,
            y: (image.size.height - side) / 2,
            width: side,
            height: side
        )
        let outputSide: CGFloat = 1_024
        let scale = outputSide / side
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: outputSide, height: outputSide),
            format: format
        )
        let square = renderer.image { _ in
            image.draw(in: CGRect(
                x: -crop.origin.x * scale,
                y: -crop.origin.y * scale,
                width: image.size.width * scale,
                height: image.size.height * scale
            ))
        }
        return square.jpegData(compressionQuality: 0.8)
    }
}
