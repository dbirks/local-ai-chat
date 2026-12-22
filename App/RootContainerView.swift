import Foundation
import SwiftUI
import LACModels
import LAFeatureState
import LAPersistence

#if canImport(CloudKit)
import CloudKit
#endif

/// Adaptive application shell. Onboarding is deliberately outside the chat
/// navigation so a first launch never exposes an empty conversation canvas.
@MainActor
public struct RootContainerView: View {
    let coordinator: AppCoordinator

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.themeColors) private var theme

    @State private var isSettingsPresented = false
    @State private var settingsDestination: SettingsDestination?
    @State private var isModalityModelsPresented = false
    @State private var isForcedOffline = LaunchConfiguration.parse().startOffline
    @State private var dismissedModalityNotices: [FeatureModality: Date] = [:]

    @State private var dictation: DictationCoordinator
    @State private var readAloud: ReadAloudCoordinator
    @State private var liveVoice: LiveVoiceCoordinator
    @State private var selectedLightboxImage: (data: Data, prompt: String?)?
    @State private var showsLiveVoice = false
    @State private var showsFamilyJoin = false

    #if canImport(CloudKit)
    @ObservedObject private var shareRouter = CloudKitShareRouter.shared
    #endif

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        _dictation = State(initialValue: DictationCoordinator(coordinator: coordinator))
        _readAloud = State(initialValue: ReadAloudCoordinator(coordinator: coordinator))
        _liveVoice = State(initialValue: LiveVoiceCoordinator(coordinator: coordinator))
    }

    public var body: some View {
        Group {
            if coordinator.isOnboardingRequired {
                SetupFlowView(
                    store: coordinator.setupStore,
                    onFinished: { finishOnboarding() }
                )
            } else if horizontalSizeClass == .regular {
                regularRoot
            } else {
                compactRoot
            }
        }
        .background(theme.background.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("smoke-root")
        .sheet(isPresented: $isSettingsPresented) {
            SettingsHomeView(
                coordinator: coordinator,
                initialDestination: settingsDestination
            )
            .onDisappear {
                settingsDestination = nil
            }
        }
        .sheet(isPresented: $isModalityModelsPresented) {
            ModalityModelsSheet(coordinator: coordinator)
        }
        .sheet(isPresented: $showsFamilyJoin) {
            FamilyJoinView(
                coordinator: coordinator,
                onFinished: { showsFamilyJoin = false }
            )
        }
        .fullScreenCover(isPresented: $showsLiveVoice) {
            LiveVoiceView(
                voice: liveVoice,
                onDismissToTranscript: { showsLiveVoice = false }
            )
        }
        .fullScreenCover(
            isPresented: Binding(
                get: { selectedLightboxImage != nil },
                set: { isPresented in
                    if !isPresented { selectedLightboxImage = nil }
                }
            )
        ) {
            if let selectedLightboxImage {
                ImageLightboxView(
                    imageData: selectedLightboxImage.data,
                    revisedPrompt: selectedLightboxImage.prompt,
                    onDismiss: { selectedLightboxImage = nil }
                )
            } else {
                EmptyView()
            }
        }
        #if canImport(CloudKit)
        .onReceive(shareRouter.$pendingShareMetadata) { metadata in
            if metadata != nil {
                showsFamilyJoin = true
            }
        }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .localAIChatDeepLink)) { notification in
            guard let action = notification.object as? AppDeepLinkAction else { return }
            if AppDeepLinkRouter.pendingAction == action {
                AppDeepLinkRouter.pendingAction = nil
            }
            handleDeepLink(action)
        }
        .onAppear {
            if let action = AppDeepLinkRouter.consumePendingAction() {
                handleDeepLink(action)
            }
            #if canImport(CloudKit)
            if shareRouter.pendingShareMetadata != nil {
                showsFamilyJoin = true
            }
            #endif
        }
        .task(id: coordinator.isOnboardingRequired) {
            guard !coordinator.isOnboardingRequired else { return }
            await runConnectionLoop()
        }
        .onChange(of: coordinator.chatSessionStore.conversations) { _, conversations in
            for conversation in conversations {
                coordinator.sidebarStore.upsertConversation(conversation)
            }
        }
    }

    // MARK: - Adaptive roots

    private var regularRoot: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            sidebarContent
                .navigationTitle("Chats")
        } detail: {
            NavigationStack {
                chatColumn(isRegularWidth: true)
                    .navigationTitle(coordinator.chatSessionStore.activeConversation?.title ?? "New Chat")
            }
        }
        .navigationSplitViewColumnWidth(min: 320, ideal: 320, max: 320)
        .onAppear {
            coordinator.sidebarStore.isDrawerOpen = false
        }
    }

    private var compactRoot: some View {
        PhoneDrawerContainerView(isOpen: drawerBinding) {
            sidebarContent
        } content: {
            chatColumn(isRegularWidth: false)
        }
    }

    private var sidebarContent: some View {
        SidebarContentView(
            coordinator: coordinator,
            onNewChat: { startNewChat() },
            onOpenFamily: { openSettings(.family) },
            onOpenSettings: { openSettings() }
        )
    }

    private var drawerBinding: Binding<Bool> {
        Binding(
            get: { coordinator.sidebarStore.isDrawerOpen },
            set: { coordinator.sidebarStore.isDrawerOpen = $0 }
        )
    }

    // MARK: - Chat column

    @ViewBuilder
    private func chatColumn(isRegularWidth: Bool) -> some View {
        ZStack(alignment: .top) {
            Group {
                if coordinator.chatSessionStore.messages.isEmpty {
                    // EmptyHomeView is not a ScrollView, so an inset is the
                    // reliable host for the composer in this state.
                    timeline
                        .frame(maxWidth: isRegularWidth ? 680 : .infinity)
                        .safeAreaInset(edge: .bottom) {
                            composerHost(isRegularWidth: isRegularWidth)
                        }
                } else {
                    timeline
                        .frame(maxWidth: isRegularWidth ? 680 : .infinity)
                        .safeAreaBar(edge: .bottom) {
                            composerHost(isRegularWidth: isRegularWidth)
                        }
                }
            }

            if isRegularWidth {
                floatingBanners
                    .frame(maxWidth: 680)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
            } else {
                phoneChrome
            }
        }
    }

    @ViewBuilder
    private var timeline: some View {
        ChatTimelineView(
            coordinator: coordinator,
            onReadAloud: { message in
                Task { @MainActor in
                    await readAloud.readAloud(message: message)
                }
            },
            onOpenImage: { message in
                Task { @MainActor in
                    await openImage(for: message)
                }
            }
        )
    }

    @ViewBuilder
    private func composerHost(isRegularWidth: Bool) -> some View {
        VStack(spacing: 8) {
            if readAloud.isVisible {
                ReadAloudMiniPlayerView(readAloud: readAloud)
            }

            if dictation.isPresented {
                DictationBarView(
                    dictation: dictation,
                    onInsert: { text in insertDictatedText(text) },
                    onSendNow: { text in sendDictatedText(text) }
                )
            } else {
                AdaptiveComposerView(
                    coordinator: coordinator,
                    isAlwaysExpanded: isRegularWidth,
                    onStartDictation: {
                        Task { @MainActor in
                            await dictation.start()
                        }
                    },
                    onStartLiveVoice: {
                        showsLiveVoice = true
                        Task { @MainActor in
                            await liveVoice.startSession()
                        }
                    },
                    onOpenModelEditor: {
                        openSettings(.models)
                    },
                    onOpenModalityModels: {
                        isModalityModelsPresented = true
                    }
                )
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: isRegularWidth ? 680 : .infinity)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: dictation.isPresented)
    }

    private var phoneChrome: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                glassIconButton(
                    systemName: "line.3.horizontal",
                    label: "Chats",
                    action: { coordinator.sidebarStore.isDrawerOpen = true }
                )
                Spacer(minLength: 0)
                glassIconButton(
                    systemName: "square.and.pencil",
                    label: "New chat",
                    action: { startNewChat() }
                )
            }
            .padding(.horizontal, 16)

            floatingBanners
                .padding(.horizontal, 16)
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private func glassIconButton(
        systemName: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.title3.weight(.medium))
                .foregroundStyle(theme.textPrimary)
                .frame(width: GlassTokens.topButtonSize, height: GlassTokens.topButtonSize)
                .quietGlassSurface(in: Circle(), interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(width: GlassTokens.topButtonSize, height: GlassTokens.topButtonSize)
        .accessibilityLabel(label)
        .accessibilityIdentifier(label == "Chats" ? "open-sidebar-button" : "new-chat-button")
    }

    // MARK: - Floating status

    @ViewBuilder
    private var floatingBanners: some View {
        VStack(spacing: 8) {
            if showsOfflineBanner {
                OfflineBannerView(
                    serverName: serverName,
                    retryInSeconds: retryInSeconds,
                    isRetrying: isRetrying,
                    queuedCount: queuedCount,
                    onRetry: {
                        Task { @MainActor in await retryConnection() }
                    }
                )
            }

            ForEach(partialNoticeModalities, id: \.self) { modality in
                PartialFailureNoticeView(
                    modality: modality,
                    serverName: serverName,
                    onDismiss: { dismissPartialNotice(modality) }
                )
            }
        }
    }

    private var serverName: String { coordinator.serverProfile?.name ?? "Server" }

    private var showsOfflineBanner: Bool {
        if isForcedOffline || coordinator.chatSessionStore.isOffline { return true }
        if case .connected = coordinator.connectionState { return false }
        return true
    }

    private var isRetrying: Bool {
        if case .retrying = coordinator.connectionState { return true }
        return false
    }

    private var retryInSeconds: Int? {
        guard case let .unreachable(seconds, _, _) = coordinator.connectionState else {
            return nil
        }
        return seconds
    }

    private var queuedCount: Int {
        var identifiers = Set<UUID>()
        let storedMessages = coordinator.sidebarStore.messagesByConversation.values.flatMap { $0 }
        for message in storedMessages + coordinator.chatSessionStore.messages
        where message.status == .queued {
            identifiers.insert(message.id)
        }
        return identifiers.count
    }

    private var partialNoticeModalities: [FeatureModality] {
        FeatureModality.allCases.filter { modality in
            guard let health = coordinator.capabilitiesSnapshot.health[modality] else {
                return false
            }
            guard case .degraded(_, let since) = health else { return false }
            return dismissedModalityNotices[modality] != since
        }
    }

    private func dismissPartialNotice(_ modality: FeatureModality) {
        guard let health = coordinator.capabilitiesSnapshot.health[modality],
              case .degraded(_, let since) = health else { return }
        dismissedModalityNotices[modality] = since
    }

    // MARK: - Actions

    private func finishOnboarding() {
        guard coordinator.setupStore.step == .complete else {
            Task { @MainActor in await coordinator.completeSetup() }
            return
        }
        // SetupFoundView has already saved the profile and secrets. Project
        // that completed state instead of running the persistence again.
        guard let profile = coordinator.setupStore.serverProfile else { return }
        coordinator.serverProfile = profile
        coordinator.isOnboardingRequired = false
        coordinator.modelsSettingsStore.configure(
            serverProfile: profile,
            customizations: coordinator.modelsSettingsStore.customizations,
            preferences: coordinator.preferences
        )
        if let summary = coordinator.setupStore.discoverySummary {
            coordinator.modelsSettingsStore.models = summary.models
            coordinator.modelsSettingsStore.health[.chat] = .available
            if isForcedOffline || coordinator.chatSessionStore.isOffline {
                coordinator.connectionState = .unreachable(
                    retryInSeconds: 4,
                    attempt: 0,
                    lastError: nil
                )
            } else {
                coordinator.connectionState = .connected(latencyMs: summary.latencyMs)
            }
        }
        if coordinator.chatSessionStore.selectedModelID == nil {
            coordinator.chatSessionStore.selectedModelID = coordinator.preferences.modalityDefaults.chatModelID
        }
        coordinator.refreshCapabilities()
        coordinator.sidebarStore.isDrawerOpen = false
    }

    private func startNewChat() {
        coordinator.sidebarStore.isDrawerOpen = false
        coordinator.sidebarStore.filter = .everyone
        coordinator.sidebarStore.searchQuery = ""
        Task { @MainActor in
            await coordinator.chatSessionStore.startNewChat(isPrivate: false)
            if let conversation = coordinator.chatSessionStore.activeConversation {
                coordinator.sidebarStore.upsertConversation(conversation)
            }
        }
    }

    private func handleDeepLink(_ action: AppDeepLinkAction) {
        switch action {
        case .newChat:
            startNewChat()
        case .startDictation:
            Task { @MainActor in
                await dictation.start()
            }
        case .startLiveVoice:
            showsLiveVoice = true
            Task { @MainActor in
                await liveVoice.startSession()
            }
        }
    }

    private func insertDictatedText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let chat = coordinator.chatSessionStore
        let existing = chat.composerText
        chat.composerText = existing.isEmpty ? trimmed : existing + " " + trimmed
        chat.isComposerFocused = true
    }

    private func sendDictatedText(_ text: String) {
        insertDictatedText(text)
        Task { @MainActor in
            await coordinator.chatSessionStore.sendMessage()
        }
    }

    private func openImage(for message: ChatMessage) async {
        let store: AssetStore
        do {
            store = try AssetStore()
        } catch {
            return
        }

        for assetID in imageAssetIDs(for: message) {
            do {
                let data = try await store.loadAsset(assetID: assetID)
                guard !Task.isCancelled else { return }
                selectedLightboxImage = (
                    data: data,
                    prompt: message.revisedImagePrompt ?? message.content
                )
                return
            } catch {
                continue
            }
        }
    }

    private func imageAssetIDs(for message: ChatMessage) -> [String] {
        var identifiers: [String] = []
        if let generatedID = message.generatedImageAssetID {
            identifiers.append(generatedID)
        }
        for attachment in message.attachments where attachment.kind == .image {
            if !identifiers.contains(attachment.localAssetID) {
                identifiers.append(attachment.localAssetID)
            }
        }
        return identifiers
    }

    private func openSettings(_ destination: SettingsDestination? = nil) {
        coordinator.sidebarStore.isDrawerOpen = false
        settingsDestination = destination
        isSettingsPresented = true
    }

    private func retryConnection() async {
        guard !coordinator.isOnboardingRequired,
              !coordinator.modelsSettingsStore.isRefreshing else { return }

        isForcedOffline = false
        coordinator.chatSessionStore.isOffline = false
        coordinator.connectionState = .retrying
        let startedAt = Date()
        await coordinator.modelsSettingsStore.refreshModels()
        let latency = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))

        if coordinator.modelsSettingsStore.errorMessage == nil,
           coordinator.modelsSettingsStore.health[.chat] == .available {
            coordinator.chatSessionStore.isOffline = false
            coordinator.connectionState = .connected(latencyMs: latency)
            coordinator.refreshCapabilities()
        } else {
            coordinator.chatSessionStore.isOffline = true
            coordinator.connectionState = .unreachable(
                retryInSeconds: 4,
                attempt: 0,
                lastError: coordinator.modelsSettingsStore.errorMessage
            )
        }
    }

    private func runConnectionLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !coordinator.isOnboardingRequired,
                  !isForcedOffline else { continue }
            guard case let .unreachable(seconds, attempt, lastError) = coordinator.connectionState else {
                continue
            }
            if seconds <= 1 {
                await retryConnection()
            } else {
                coordinator.connectionState = .unreachable(
                    retryInSeconds: seconds - 1,
                    attempt: attempt,
                    lastError: lastError
                )
            }
        }
    }
}
