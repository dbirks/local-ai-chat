import Foundation
import SwiftUI
import LACModels
import LAFeatureState

@MainActor
public struct AppearanceSettingsView: View {
    let coordinator: AppCoordinator

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    @Environment(\.colorScheme) private var colorScheme

    private var theme: ThemeColors {
        ThemeColors.resolved(for: colorScheme)
    }

    private var appearanceBinding: Binding<AppearanceMode> {
        Binding(
            get: { coordinator.preferences.appearance },
            set: { mode in
                var updated = coordinator.preferences
                updated.appearance = mode
                updated.updatedAt = Date()
                coordinator.preferences = updated

                // setModalityDefault persists the complete preferences snapshot,
                // including appearance, without exposing persistence to the view.
                Task { @MainActor in
                    await coordinator.modelsSettingsStore.setModalityDefault(
                        modality: .chat,
                        modelID: updated.modalityDefaults.chatModelID
                    )
                }
            }
        )
    }

    public var body: some View {
        List {
            Section(header: Text("Appearance")) {
                Picker("Mode", selection: appearanceBinding) {
                    ForEach(AppearanceMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(minHeight: 52, alignment: .leading)
                .listRowBackground(theme.groupedCard)
            }

            Section(
                footer: Text("Liquid Glass transparency follows iOS Settings › Appearance.")
                    .font(Typography.caption)
                    .foregroundStyle(theme.textSecondary)
            ) {
                Text("Match iPhone follows the system appearance. Dark and Light override it for this app.")
                    .font(Typography.secondary)
                    .foregroundStyle(theme.textSecondary)
                    .listRowBackground(theme.groupedCard)
            }
        }
        .listStyle(.insetGrouped)
        .quietSettingsListBackground()
        .navigationTitle("Appearance")
    }
}
