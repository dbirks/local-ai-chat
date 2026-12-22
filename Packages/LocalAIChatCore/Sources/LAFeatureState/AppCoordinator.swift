import Foundation
import LACModels
#if canImport(Observation)
import Observation
#endif

/// Root feature-state coordinator. It owns the five observable stores and
/// restores persisted state during bootstrap without sharing device secrets.
#if canImport(Observation)
@Observable
#endif
@MainActor
public final class AppCoordinator {
    public let setupStore: SetupStore
    public let chatSessionStore: ChatSessionStore
    public let sidebarStore: SidebarStore
    public let modelsSettingsStore: ModelsSettingsStore
    public let familyStore: FamilyStore

    public var serverProfile: ServerProfile?
    public var connectionState: ConnectionState = .unreachable(
        retryInSeconds: 4,
        attempt: 0,
        lastError: nil
    )
    public var isOnboardingRequired = true
    public var isBootstrapping = false
    public var errorMessage: String?

    private let persistence: any PersistenceServicing

    public init(
        setupStore: SetupStore,
        chatSessionStore: ChatSessionStore,
        sidebarStore: SidebarStore,
        modelsSettingsStore: ModelsSettingsStore,
        familyStore: FamilyStore,
        persistence: any PersistenceServicing
    ) {
        self.setupStore = setupStore
        self.chatSessionStore = chatSessionStore
        self.sidebarStore = sidebarStore
        self.modelsSettingsStore = modelsSettingsStore
        self.familyStore = familyStore
        self.persistence = persistence
    }

    public convenience init(
        persistence: any PersistenceServicing,
        discovery: any DiscoveryServicing,
        streaming: any ChatStreamingServicing,
        family: any FamilySyncServicing,
        titleGenerator: (any TitleGenerating)? = nil
    ) {
        let madeSetup = SetupStore(discovery: discovery, persistence: persistence)
        let madeChat = ChatSessionStore(
            persistence: persistence,
            streaming: streaming,
            titleGenerator: titleGenerator
        )
        let madeSidebar = SidebarStore()
        let madeModels = ModelsSettingsStore(persistence: persistence, discovery: discovery)
        let madeFamily = FamilyStore(
            family: family,
            discovery: discovery,
            persistence: persistence
        )
        self.init(
            setupStore: madeSetup,
            chatSessionStore: madeChat,
            sidebarStore: madeSidebar,
            modelsSettingsStore: madeModels,
            familyStore: madeFamily,
            persistence: persistence
        )
    }

    // Short aliases keep SwiftUI call sites readable without duplicating state.
    public var setup: SetupStore { setupStore }
    public var chat: ChatSessionStore { chatSessionStore }
    public var chatSession: ChatSessionStore { chatSessionStore }
    public var sidebar: SidebarStore { sidebarStore }
    public var modelsSettings: ModelsSettingsStore { modelsSettingsStore }
    public var models: ModelsSettingsStore { modelsSettingsStore }
    public var family: FamilyStore { familyStore }

    public var preferences: UserPreferences {
        get { modelsSettingsStore.preferences }
        set { modelsSettingsStore.preferences = newValue }
    }

    /// The root snapshot always reflects the models store, including edits made
    /// after bootstrap. The setter supports explicit capability restoration.
    public var capabilitiesSnapshot: ServerCapabilitiesSnapshot {
        get { modelsSettingsStore.capabilitiesSnapshot }
        set {
            modelsSettingsStore.resolvedModels = newValue.models
            modelsSettingsStore.preferences.modalityDefaults = newValue.modalityDefaults
            modelsSettingsStore.health = newValue.health
        }
    }

    /// Load persisted profile, preferences, customizations, conversations, and
    /// message snapshots. Individual failures do not prevent the rest of the
    /// app from becoming usable; credentials remain inside the persistence
    /// adapter and are passed only to device-local stores.
    public func bootstrap() async {
        guard !isBootstrapping else { return }
        isBootstrapping = true
        defer { isBootstrapping = false }
        errorMessage = nil

        do {
            serverProfile = try await persistence.loadServerProfile()
        } catch {
            serverProfile = nil
            errorMessage = error.localizedDescription
        }
        do {
            preferences = try await persistence.loadPreferences()
        } catch {
            preferences = UserPreferences()
        }

        var storedCustomizations: [ModelCustomization] = []
        do {
            storedCustomizations = try await persistence.loadModelCustomizations()
        } catch {
            storedCustomizations = []
        }
        var secrets: ServerSecrets?
        if serverProfile != nil {
            do {
                secrets = try await persistence.loadServerSecrets()
            } catch {
                secrets = nil
            }
        }
        modelsSettingsStore.configure(
            serverProfile: serverProfile,
            serverSecrets: serverProfile == nil ? nil : secrets,
            customizations: storedCustomizations,
            preferences: preferences
        )

        var storedConversations: [Conversation] = []
        do {
            storedConversations = try await persistence.loadConversations()
        } catch {
            storedConversations = []
            errorMessage = error.localizedDescription
        }
        storedConversations = storedConversations.filter { !$0.isDeleted }
        sidebarStore.conversations = storedConversations
        sidebarStore.messagesByConversation = [:]
        sidebarStore.imageConversationIDs = []
        chatSessionStore.conversations = storedConversations

        for conversation in storedConversations {
            do {
                let loadedMessages = try await persistence.loadMessages(conversationID: conversation.id)
                sidebarStore.messagesByConversation[conversation.id] = loadedMessages
            } catch {
                // A single unreadable conversation should not block onboarding
                // or the remaining history from loading.
                continue
            }
        }

        isOnboardingRequired = serverProfile == nil
        chatSessionStore.capabilities = capabilitiesSnapshot
        chatSessionStore.selectedModelID = preferences.modalityDefaults.chatModelID

        setupStore.configurePersisted(serverProfile, secrets: secrets)
        if serverProfile == nil {
            chatSessionStore.activeConversation = nil
            chatSessionStore.messages = []
        }

        if !isOnboardingRequired,
           let first = storedConversations.sorted(by: { $0.updatedAt > $1.updatedAt }).first {
            chatSessionStore.activeConversation = first
            chatSessionStore.messages = sidebarStore.messagesByConversation[first.id] ?? []
            chatSessionStore.messages.sort { $0.createdAt < $1.createdAt }
        } else {
            chatSessionStore.activeConversation = nil
            chatSessionStore.messages = []
        }
        if !isOnboardingRequired, !chatSessionStore.isOffline {
            await modelsSettingsStore.refreshModels()
            if modelsSettingsStore.errorMessage == nil, !modelsSettingsStore.models.isEmpty {
                connectionState = .connected(latencyMs: modelsSettingsStore.lastLatencyMs ?? 1)
                refreshCapabilities()
            }
        }
        await familyStore.refreshState()
    }

    public func refreshCapabilities() {
        chatSessionStore.capabilities = capabilitiesSnapshot
    }

    public func completeSetup() async {
        await setupStore.completeSetup()
        if let profile = setupStore.serverProfile {
            serverProfile = profile
            isOnboardingRequired = false
            modelsSettingsStore.configure(
                serverProfile: profile,
                customizations: modelsSettingsStore.customizations,
                preferences: preferences
            )
            if let summary = setupStore.discoverySummary {
                modelsSettingsStore.models = summary.models
                modelsSettingsStore.lastLatencyMs = summary.latencyMs
                modelsSettingsStore.markUndeterminedModalitiesAvailable()
                connectionState = .connected(latencyMs: summary.latencyMs)
            }
            refreshCapabilities()
        }
    }
}
