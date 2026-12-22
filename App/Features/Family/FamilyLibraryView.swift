import Foundation
import SwiftUI
import LACModels
import LAFeatureState

#if canImport(CloudKit)
import CloudKit
#endif

#if canImport(UIKit)
import UIKit
#endif

#if canImport(CloudKit)
import LAPersistence
#endif

/// Owner and participant management for the single shared Family Library.
@MainActor
public struct FamilyLibraryView: View {
    let coordinator: AppCoordinator

    @State private var showsSharingSheet = false
    @State private var isPreparingShare = false
    @State private var showsFixSheet = false
    @State private var showsJoinSheet = false
    @State private var fixMember: FamilyMember?
    @State private var showsStopConfirmation = false
    @State private var showsLeaveConfirmation = false
    @State private var showsErrorAlert = false
    @State private var errorMessage: String?
    @State private var permissionOverride: FamilyPermission?
    @State private var privateChatsOverride: Bool?

    #if canImport(CloudKit) && canImport(UIKit)
    @State private var preparedShare: CKShare?
    @State private var sharingContainer: CKContainer?
    #endif

    @Environment(\.colorScheme) private var colorScheme

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    private var theme: ThemeColors {
        ThemeColors.resolved(for: colorScheme)
    }

    private var serverName: String {
        coordinator.serverProfile?.name ?? coordinator.setup.serverName
    }

    private var currentOwnerMembers: [FamilyMember] {
        guard case .owner(_, let members, _, _) = coordinator.familyStore.state else {
            return []
        }
        return members
    }

    private var currentDefaultPermission: FamilyPermission {
        guard case .owner(_, let members, let permission, _) = coordinator.familyStore.state else {
            return .chat
        }
        let participants = members.filter { !$0.isOwner }
        if let first = participants.first,
           participants.allSatisfy({ $0.permission == first.permission }) {
            return first.permission
        }
        return permission
    }

    private var currentAllowPrivateChats: Bool {
        guard case .owner(_, _, _, let allow) = coordinator.familyStore.state else {
            return true
        }
        return allow
    }

    private var permissionBinding: Binding<FamilyPermission> {
        Binding(
            get: { permissionOverride ?? currentDefaultPermission },
            set: { newValue in
                permissionOverride = newValue
                Task { @MainActor in
                    await updatePermission(newValue)
                }
            }
        )
    }

    private var allowPrivateChatsBinding: Binding<Bool> {
        Binding(
            get: { privateChatsOverride ?? currentAllowPrivateChats },
            set: { newValue in
                privateChatsOverride = newValue
                Task { @MainActor in
                    await setAllowPrivateChats(newValue)
                }
            }
        )
    }

    public var body: some View {
        Form {
            if let message = coordinator.familyStore.errorMessage, !message.isEmpty {
                Section {
                    Text(message)
                        .font(Typography.secondary)
                        .foregroundStyle(theme.destructiveText)
                }
            }

            switch coordinator.familyStore.state {
            case .notShared:
                notSharedContent
            case .owner(_, let members, _, _):
                ownerContent(members: members)
            case .participant(let ownerName, let permission, let joinStep, let serverProfile):
                participantContent(
                    ownerName: ownerName,
                    permission: permission,
                    joinStep: joinStep,
                    serverProfile: serverProfile
                )
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .navigationTitle("Family library")
        .accessibilityIdentifier("family-library-view")
        .sheet(isPresented: $showsSharingSheet) {
            sharingSheetContent
        }
        .sheet(isPresented: $showsJoinSheet) {
            FamilyJoinView(
                coordinator: coordinator,
                onFinished: { showsJoinSheet = false }
            )
        }
        .sheet(isPresented: $showsFixSheet) {
            if let fixMember {
                fixConnectionSheet(member: fixMember)
            } else {
                Text("Choose a family member to fix.")
            }
        }
        .confirmationDialog(
            "Stop sharing the library?",
            isPresented: $showsStopConfirmation,
            titleVisibility: .visible
        ) {
            Button("Stop sharing", role: .destructive) {
                Task { @MainActor in
                    await stopSharing()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Everyone will lose access to the shared library. Private chats stay in their own iCloud.")
        }
        .confirmationDialog(
            "Leave family library?",
            isPresented: $showsLeaveConfirmation,
            titleVisibility: .visible
        ) {
            Button("Leave family library", role: .destructive) {
                Task { @MainActor in
                    await leaveFamilyLibrary()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You will lose access to the shared library. Your private chats stay in your own iCloud.")
        }
        .alert("Family library", isPresented: $showsErrorAlert) {
            Button("OK") {
                showsErrorAlert = false
                errorMessage = nil
            }
        } message: {
            Text(errorMessage ?? coordinator.familyStore.errorMessage ?? "Please try again.")
        }
        .task {
            // Do not reset an invitee's in-progress Reach/Connect checklist
            // merely because the settings screen appeared.
            if case .notShared = coordinator.familyStore.state {
                await coordinator.familyStore.refreshState()
            }
        }
    }

    // MARK: - Not shared

    @ViewBuilder
    private var notSharedContent: some View {
        Section {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: "person.2.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(theme.statusInfo)
                    .frame(width: 48, height: 48)
                    .background(theme.raisedFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                Text("Share one library with your family through iCloud. API keys stay on each device.")
                    .font(Typography.secondary)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Share family library") {
                    openSharingSheet()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isPreparingShare)

                if isPreparingShare {
                    ProgressView("Preparing iCloud sharing…")
                        .font(Typography.caption)
                        .foregroundStyle(theme.textSecondary)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.groupedCard, in: RoundedRectangle(cornerRadius: GlassTokens.cardCornerRadius, style: .continuous))
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)
        } footer: {
            Text("Private chats, API keys, and custom header values stay on each device.")
                .font(Typography.caption)
                .foregroundStyle(theme.textSecondary)
        }
    }

    // MARK: - Owner

    @ViewBuilder
    private func ownerContent(members: [FamilyMember]) -> some View {
        Section(header: Text("People")) {
            ForEach(members) { member in
                memberRow(member)
            }

            Button {
                openSharingSheet()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(theme.statusInfo)
                        .frame(width: 34, height: 34)
                    Text("Invite someone")
                        .font(Typography.rowTitle)
                        .foregroundStyle(theme.textPrimary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.textSecondary)
                }
                .padding(.vertical, 8)
            }
            .buttonStyle(.plain)

            Button("Manage people") {
                openSharingSheet()
            }
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        Section {
            HStack(spacing: 12) {
                Text("Others can")
                    .font(Typography.rowTitle)
                    .foregroundStyle(theme.textPrimary)
                Spacer(minLength: 0)
                Picker("Permission", selection: permissionBinding) {
                    Text("Chat").tag(FamilyPermission.chat)
                    Text("Only read").tag(FamilyPermission.readOnly)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Permission")
            }
        }

        Section {
            Toggle("Allow private chats", isOn: allowPrivateChatsBinding)
                .font(Typography.rowTitle)
                .foregroundStyle(theme.textPrimary)
            Text("Anyone can start a chat only they see. It stays in their own iCloud.")
                .font(Typography.caption)
                .foregroundStyle(theme.textSecondary)
        }

        Section(
            footer: Text("Your API key and custom header values never leave your devices.")
                .font(Typography.caption)
                .foregroundStyle(theme.textSecondary)
        ) {
            Button("Stop sharing the library", role: .destructive) {
                showsStopConfirmation = true
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func memberRow(_ member: FamilyMember) -> some View {
        HStack(spacing: 12) {
            AvatarBadgeView(
                initials: member.initials,
                colorIndex: member.colorIndex,
                isOwner: member.isOwner,
                size: 34
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(member.isOwner ? "You" : member.displayName)
                    .font(Typography.rowTitle)
                    .foregroundStyle(theme.textPrimary)
                if member.isOwner {
                    Text("Owner")
                        .font(Typography.caption)
                        .foregroundStyle(theme.textSecondary)
                } else {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(reachabilityColor(for: member))
                            .frame(width: 7, height: 7)
                            .accessibilityHidden(true)
                        Text(reachabilityText(for: member))
                            .font(Typography.caption)
                            .foregroundStyle(theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 8)

            if shouldShowFix(for: member) {
                Button("Fix") {
                    fixMember = member
                    showsFixSheet = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }

    private func shouldShowFix(for member: FamilyMember) -> Bool {
        guard !member.isOwner else { return false }
        if member.permission == .readOnly { return true }
        switch member.reachability {
        case .reachable:
            return false
        case .unreachable, .notReported:
            return true
        }
    }

    private func reachabilityColor(for member: FamilyMember) -> Color {
        if member.permission == .readOnly { return theme.textTertiary }
        switch member.reachability {
        case .reachable:
            return theme.statusOK
        case .unreachable:
            return theme.statusWarning
        case .notReported:
            return theme.textTertiary
        }
    }

    private func reachabilityText(for member: FamilyMember) -> String {
        if member.permission == .readOnly {
            return "Only read · not reported"
        }
        switch member.reachability {
        case .reachable:
            return "Connected to \(serverName)"
        case .unreachable:
            return "Can \(member.permission == .chat ? "chat" : "read"), can’t reach \(serverName)"
        case .notReported:
            return "Not reported · check with participant"
        }
    }

    // MARK: - Participant

    @ViewBuilder
    private func participantContent(
        ownerName: String,
        permission: FamilyPermission,
        joinStep: InviteeJoinStep,
        serverProfile: ServerProfile?
    ) -> some View {
        Section(header: Text("Shared library")) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Joined \(ownerName.isEmpty ? "Family member" : ownerName)’s library")
                    .font(Typography.title2)
                    .foregroundStyle(theme.textPrimary)
                Text("Permission: \(permission.displayName)")
                    .font(Typography.secondary)
                    .foregroundStyle(theme.textSecondary)

                if let serverProfile {
                    Text("Server: \(serverProfile.name)")
                        .font(Typography.rowTitle)
                        .foregroundStyle(theme.textPrimary)
                    Text(serverProfile.baseURLString)
                        .font(Typography.monoCaption)
                        .foregroundStyle(theme.textSecondary)
                        .textSelection(.enabled)
                        .accessibilityLabel("Server address")
                }

                if joinStep != .ready {
                    readOnlyBanner
                    Button("Finish joining") {
                        showsJoinSheet = true
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button("Test") {
                    testParticipantReachability()
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity, alignment: .leading)

                reachabilityStatus(serverName: serverProfile?.name ?? serverName)

                Button("Leave family library", role: .destructive) {
                    showsLeaveConfirmation = true
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.groupedCard, in: RoundedRectangle(cornerRadius: GlassTokens.cardCornerRadius, style: .continuous))
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private func reachabilityStatus(serverName: String) -> some View {
        switch coordinator.familyStore.reachabilityResult {
        case .reachable(let latencyMs, _):
            Label("Connected · \(latencyMs) ms", systemImage: "checkmark.circle.fill")
                .font(Typography.caption)
                .foregroundStyle(theme.statusOK)
        case .unreachable(let reason, _):
            Text(reason ?? "Could not reach \(serverName). Check the connection and try again.")
                .font(Typography.caption)
                .foregroundStyle(theme.statusWarning)
                .fixedSize(horizontal: false, vertical: true)
        case .notReported:
            EmptyView()
        }
    }

    private var readOnlyBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Read only until connected", systemImage: "lock.fill")
                .font(Typography.subheadline.weight(.semibold))
                .foregroundStyle(theme.statusWarningTintForeground)
            Text("You can read everything now. Sending is unavailable.")
                .font(Typography.caption)
                .foregroundStyle(theme.textSecondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.statusWarningTintBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Sheets and actions

    @ViewBuilder
    private var sharingSheetContent: some View {
        #if canImport(CloudKit) && canImport(UIKit)
        if let share = preparedShare, let container = sharingContainer {
            CloudSharingSheet(
                share: share,
                container: container,
                onShareChanged: {
                    refreshAfterSharingChange()
                },
                onShareStopped: {
                    preparedShare = nil
                    sharingContainer = nil
                    showsSharingSheet = false
                    permissionOverride = nil
                    privateChatsOverride = nil
                    refreshAfterSharingChange()
                },
                onError: { error in
                    presentError(error.localizedDescription)
                }
            )
        } else {
            ProgressView("Preparing iCloud sharing…")
        }
        #else
        Text("iCloud sharing is unavailable on this device.")
            .padding()
        #endif
    }

    @ViewBuilder
    private func fixConnectionSheet(member: FamilyMember) -> some View {
        NavigationStack {
            Form {
                Section {
                    Text("Test \(serverName) on \(member.displayName)’s device.")
                        .font(Typography.body)
                        .foregroundStyle(theme.textPrimary)
                    Text("Ask them to use Reach and Test, then Connect. Make sure their phone can reach \(serverName) and isn't on another VPN.")
                        .font(Typography.secondary)
                        .foregroundStyle(theme.textSecondary)
                    Text("You never need their API key or custom header values.")
                        .font(Typography.caption)
                        .foregroundStyle(theme.textSecondary)
                }
            }
            .navigationTitle("Fix \(member.displayName)’s connection")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { showsFixSheet = false }
                }
            }
        }
    }

    private func openSharingSheet() {
        #if canImport(CloudKit) && canImport(UIKit)
        guard !isPreparingShare else { return }
        isPreparingShare = true
        errorMessage = nil
        Task { @MainActor in
            do {
                let manager = ShareManager()
                let share = try await manager.fetchOrCreateFamilyShare()
                preparedShare = share
                sharingContainer = CKContainer(identifier: CloudKitSchema.containerID)
                showsSharingSheet = true
            } catch {
                presentError(error.localizedDescription)
            }
            isPreparingShare = false
        }
        #else
        presentError("iCloud sharing is unavailable on this device.")
        #endif
    }

    private func refreshAfterSharingChange() {
        Task { @MainActor in
            await coordinator.familyStore.refreshState()
        }
    }

    private func presentError(_ message: String) {
        errorMessage = message
        showsErrorAlert = true
    }

    private func updatePermission(_ permission: FamilyPermission) async {
        let members = currentOwnerMembers
        for member in members where !member.isOwner {
            await coordinator.familyStore.updatePermission(permission, memberID: member.id)
            if let message = coordinator.familyStore.errorMessage {
                if members.contains(where: { !$0.isOwner }) {
                    permissionOverride = nil
                }
                presentError(message)
                return
            }
        }
        await coordinator.familyStore.refreshState()
        if members.contains(where: { !$0.isOwner }) {
            permissionOverride = nil
        }
    }

    private func setAllowPrivateChats(_ allow: Bool) async {
        await coordinator.familyStore.setAllowPrivateChats(allow)
        if let message = coordinator.familyStore.errorMessage {
            privateChatsOverride = nil
            presentError(message)
            return
        }
        await coordinator.familyStore.refreshState()
        privateChatsOverride = nil
    }

    private func testParticipantReachability() {
        Task { @MainActor in
            await coordinator.familyStore.testInviteeReachability()
        }
    }

    private func stopSharing() async {
        await coordinator.familyStore.stopSharing()
        if let message = coordinator.familyStore.errorMessage {
            presentError(message)
            return
        }
        #if canImport(CloudKit) && canImport(UIKit)
        preparedShare = nil
        sharingContainer = nil
        #endif
        permissionOverride = nil
        privateChatsOverride = nil
        await coordinator.familyStore.refreshState()
    }

    private func leaveFamilyLibrary() async {
        await coordinator.familyStore.leaveShare()
        if let message = coordinator.familyStore.errorMessage {
            presentError(message)
            return
        }
        permissionOverride = nil
        privateChatsOverride = nil
        await coordinator.familyStore.refreshState()
    }
}
