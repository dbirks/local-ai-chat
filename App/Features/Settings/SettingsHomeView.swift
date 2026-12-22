import Foundation
import SwiftUI
import LACModels
import LAFeatureState

public enum SettingsDestination: Hashable, Sendable {
    case server
    case models
    case modalities
    case family
    case appearance
    case privacy
}

@MainActor
public struct SettingsHomeView: View {
    let coordinator: AppCoordinator
    let initialDestination: SettingsDestination?

    @State private var path = NavigationPath()
    @State private var showsModalitySheet = false
    @State private var didApplyInitialDestination = false
    @Environment(\.colorScheme) private var colorScheme

    public init(
        coordinator: AppCoordinator,
        initialDestination: SettingsDestination? = nil
    ) {
        self.coordinator = coordinator
        self.initialDestination = initialDestination
    }

    private var theme: ThemeColors {
        ThemeColors.resolved(for: colorScheme)
    }

    private var serverName: String {
        coordinator.serverProfile?.name ?? coordinator.setup.serverName
    }

    private var serverAddress: String {
        guard let profile = coordinator.serverProfile,
              let host = URL(string: profile.baseURLString)?.host else {
            return ""
        }
        return host
    }

    private var modelsValue: String {
        let models = coordinator.modelsSettingsStore.resolvedModels
        let renamed = models.filter {
            $0.customization != nil && $0.displayName != $0.id
        }.count
        return "\(models.count) · \(renamed) renamed"
    }

    private var footerCopy: String {
        "Your chats go to \(serverName) and your iCloud. Nowhere else."
    }

    public var body: some View {
        NavigationStack(path: $path) {
            List {
                Section(header: Text(serverName)) {
                    destinationRow(
                        title: "Server",
                        symbol: "server.rack",
                        color: .blue,
                        value: serverAddress,
                        destination: .server
                    )
                    destinationRow(
                        title: "Models",
                        symbol: "sparkles",
                        color: .purple,
                        value: modelsValue,
                        destination: .models
                    )
                    modalityRow(
                        title: "Voice and dictation",
                        symbol: "mic.fill",
                        color: .teal
                    )
                    modalityRow(
                        title: "Images",
                        symbol: "photo.on.rectangle.angled",
                        color: .orange
                    )
                }

                Section(header: Text("Sharing")) {
                    destinationRow(
                        title: "Family library",
                        symbol: "person.2.fill",
                        color: .orange,
                        value: familyLibraryStatus(coordinator.familyStore.state),
                        destination: .family
                    )
                }

                Section(
                    header: Text("App"),
                    footer: Text(footerCopy)
                        .font(Typography.caption)
                        .foregroundStyle(theme.textSecondary)
                ) {
                    destinationRow(
                        title: "Appearance",
                        symbol: "moon.fill",
                        color: .gray,
                        value: coordinator.preferences.appearance.displayName,
                        destination: .appearance
                    )
                    destinationRow(
                        title: "Privacy",
                        symbol: "lock.shield.fill",
                        color: .gray,
                        value: "No analytics, ever",
                        destination: .privacy
                    )
                }
            }
            .listStyle(.insetGrouped)
            .quietSettingsListBackground()
            .navigationTitle("Settings")
            .navigationDestination(for: SettingsDestination.self) { destination in
                switch destination {
                case .server:
                    ServerSettingsView(coordinator: coordinator)
                case .models:
                    ModelsListView(coordinator: coordinator)
                case .modalities:
                    ModalityModelsSheet(coordinator: coordinator)
                case .family:
                    FamilySettingsPlaceholderView(coordinator: coordinator)
                case .appearance:
                    AppearanceSettingsView(coordinator: coordinator)
                case .privacy:
                    PrivacySettingsView(coordinator: coordinator)
                }
            }
            .sheet(isPresented: $showsModalitySheet) {
                ModalityModelsSheet(coordinator: coordinator)
            }
            .onAppear {
                applyInitialDestination()
            }
        }
        .accessibilityIdentifier("settings-home")
    }

    private func applyInitialDestination() {
        guard !didApplyInitialDestination else { return }
        didApplyInitialDestination = true
        guard let initialDestination else { return }

        if initialDestination == .modalities {
            showsModalitySheet = true
        } else {
            path.append(initialDestination)
        }
    }

    private func destinationRow(
        title: String,
        symbol: String,
        color: ModelTileColor,
        value: String? = nil,
        destination: SettingsDestination
    ) -> some View {
        NavigationLink(value: destination) {
            SettingsRowContent(
                title: title,
                symbol: symbol,
                color: color,
                value: value,
                showsDisclosure: true
            )
        }
        .listRowBackground(theme.groupedCard)
    }

    private func modalityRow(
        title: String,
        symbol: String,
        color: ModelTileColor
    ) -> some View {
        Button {
            showsModalitySheet = true
        } label: {
            SettingsRowContent(
                title: title,
                symbol: symbol,
                color: color,
                value: "Manage",
                showsDisclosure: true
            )
        }
        .buttonStyle(.plain)
        .listRowBackground(theme.groupedCard)
    }
}

struct SettingsRowContent: View {
    let title: String
    let symbol: String
    let color: ModelTileColor
    let value: String?
    let showsDisclosure: Bool

    @Environment(\.colorScheme) private var colorScheme

    private var theme: ThemeColors {
        ThemeColors.resolved(for: colorScheme)
    }

    public var body: some View {
        HStack(spacing: 12) {
            SettingsSymbolTile(systemName: symbol, color: color, size: 30)

            Text(title)
                .font(Typography.rowTitle)
                .foregroundStyle(theme.textPrimary)
                .frame(minHeight: 50, alignment: .leading)

            Spacer(minLength: 8)

            if let value, !value.isEmpty {
                Text(value)
                    .font(Typography.secondary)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            if showsDisclosure {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.textSecondary)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct SettingsSymbolTile: View {
    let systemName: String
    let color: ModelTileColor
    let size: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    public var body: some View {
        let pair = ThemeColors.resolved(for: colorScheme).tilePair(for: color)
        return RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(pair.background)
            .overlay {
                Image(systemName: systemName)
                    .font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(pair.foreground)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

func familyLibraryStatus(_ state: FamilyLibraryState) -> String {
    switch state {
    case .notShared:
        return "Not shared"
    case .owner(_, let members, _, _):
        return "\(members.count) members"
    case .participant(let ownerName, _, _, _):
        return "Joined \(ownerName)"
    }
}

func familyLibraryDetail(_ state: FamilyLibraryState) -> String {
    switch state {
    case .notShared:
        return "Your chats and model customizations stay private until you choose to share them."
    case .owner(_, let members, _, _):
        let otherMembers = members.filter { !$0.isOwner }.map(\.displayName)
        if otherMembers.isEmpty {
            return "You own this library. Add people when you are ready to share."
        }
        return "Shared with \(otherMembers.joined(separator: ", "))"
    case .participant(let ownerName, let permission, _, _):
        return "You joined \(ownerName)’s library with \(permission.displayName.lowercased()) access."
    }
}

@MainActor
struct FamilySettingsPlaceholderView: View {
    let coordinator: AppCoordinator

    @Environment(\.colorScheme) private var colorScheme

    private var theme: ThemeColors {
        ThemeColors.resolved(for: colorScheme)
    }

    public var body: some View {
        List {
            Section(header: Text("Status")) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(familyLibraryStatus(coordinator.familyStore.state))
                        .font(Typography.title2)
                        .foregroundStyle(theme.textPrimary)
                    Text(familyLibraryDetail(coordinator.familyStore.state))
                        .font(Typography.secondary)
                        .foregroundStyle(theme.textSecondary)
                }
                .frame(minHeight: 64, alignment: .leading)
                .listRowBackground(theme.groupedCard)
            }

            Section(
                footer: Text("Full family management will appear here in a future update.")
                    .font(Typography.caption)
                    .foregroundStyle(theme.textSecondary)
            ) {
                Text("Family sharing uses iCloud and never includes API keys or custom header values.")
                    .font(Typography.secondary)
                    .foregroundStyle(theme.textSecondary)
                    .listRowBackground(theme.groupedCard)
            }
        }
        .listStyle(.insetGrouped)
        .quietSettingsListBackground()
        .navigationTitle("Family library")
    }
}

struct QuietSettingsListBackground: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(ThemeColors.resolved(for: colorScheme).background)
    }
}

extension View {
    func quietSettingsListBackground() -> some View {
        modifier(QuietSettingsListBackground())
    }
}
