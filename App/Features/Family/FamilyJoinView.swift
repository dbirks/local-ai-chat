import Foundation
import SwiftUI
import LACModels
import LAFeatureState

#if canImport(CloudKit)
import CloudKit
#endif

#if canImport(CloudKit)
import LAPersistence
#endif

/// The invitee's three-step, read-only-first joining checklist.
@MainActor
public struct FamilyJoinView: View {
    let coordinator: AppCoordinator
    let onFinished: () -> Void

    @State private var apiKey = ""
    @State private var isConnecting = false
    @State private var isAcceptingInvite = false
    @State private var connectionError: String?
    @State private var acceptanceError: String?

    #if canImport(CloudKit)
    @ObservedObject private var shareRouter = CloudKitShareRouter.shared
    #endif

    @Environment(\.colorScheme) private var colorScheme

    public init(coordinator: AppCoordinator, onFinished: @escaping () -> Void) {
        self.coordinator = coordinator
        self.onFinished = onFinished
    }

    private var theme: ThemeColors {
        ThemeColors.resolved(for: colorScheme)
    }

    private var participant: (
        ownerName: String,
        permission: FamilyPermission,
        joinStep: InviteeJoinStep,
        serverProfile: ServerProfile?
    )? {
        guard case let .participant(ownerName, permission, joinStep, serverProfile) =
                coordinator.familyStore.state else {
            return nil
        }
        return (ownerName, permission, joinStep, serverProfile)
    }

    private var ownerDisplayName: String {
        let name = participant?.ownerName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Family member" : name
    }

    private var serverName: String {
        let name = participant?.serverProfile?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "homelab" : name
    }

    private var hasPendingShare: Bool {
        #if canImport(CloudKit)
        return shareRouter.pendingShareMetadata != nil
        #else
        return false
        #endif
    }

    public var body: some View {
        #if canImport(CloudKit)
        joinContent
            .onReceive(shareRouter.$pendingShareMetadata) { metadata in
                if metadata != nil {
                    acceptPendingShareIfNeeded()
                }
            }
        #else
        joinContent
        #endif
    }

    @ViewBuilder
    private var joinContent: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header

                    if let participant {
                        checklist(
                            joinStep: participant.joinStep,
                            serverProfile: participant.serverProfile
                        )
                        if participant.joinStep != .ready {
                            joinReadOnlyBanner
                        }
                    } else if isAcceptingInvite || hasPendingShare {
                        VStack(spacing: 12) {
                            ProgressView("Accepting your iCloud invite…")
                            Text("You can read the library after iCloud finishes accepting it.")
                                .font(Typography.secondary)
                                .foregroundStyle(theme.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(24)
                        .background(theme.groupedCard, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "person.2.slash")
                                .font(.title2)
                                .foregroundStyle(theme.textSecondary)
                            Text("No family invite is available.")
                                .font(Typography.title2)
                                .foregroundStyle(theme.textPrimary)
                            Text("Open the invitation from iCloud, or ask the library owner to invite you again.")
                                .font(Typography.secondary)
                                .foregroundStyle(theme.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(24)
                        .background(theme.groupedCard, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }

                    if let acceptanceError {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(acceptanceError)
                                .font(Typography.secondary)
                                .foregroundStyle(theme.destructiveText)
                                .fixedSize(horizontal: false, vertical: true)
                            if !isAcceptingInvite && hasPendingShare {
                                Button("Retry") {
                                    acceptPendingShareIfNeeded()
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 32)
                .padding(.bottom, 24)
            }

            bottomButtons
        }
        .background(theme.background)
        .accessibilityIdentifier("family-join-view")
        .task {
            #if canImport(CloudKit)
            if shareRouter.pendingShareMetadata != nil {
                acceptPendingShareIfNeeded()
                return
            }
            #endif
            if case .notShared = coordinator.familyStore.state {
                await coordinator.familyStore.refreshState()
            }
            prepareInviteeStep()
        }
    }

    @ViewBuilder
    private var header: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.2.fill")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(theme.statusWarningTintForeground)
                .frame(width: 64, height: 64)
                .background(theme.statusWarningTintBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            Text("Join \(ownerDisplayName)’s library")
                .font(Typography.title2)
                .foregroundStyle(theme.textPrimary)
                .multilineTextAlignment(.center)

            Text("Every chat and image the family keeps, synced through iCloud.")
                .font(Typography.secondary)
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func checklist(
        joinStep: InviteeJoinStep,
        serverProfile: ServerProfile?
    ) -> some View {
        let reachStepComplete = joinStep == .connect || joinStep == .ready
        let connectComplete = joinStep == .ready

        VStack(spacing: 0) {
            stepRow(
                number: 1,
                title: "Joined on iCloud",
                explanation: "You can read everything now.",
                completed: true,
                trailing: EmptyView(),
                additional: EmptyView()
            )
            Divider()
                .padding(.leading, 52)

            stepRow(
                number: 2,
                title: "Reach \(serverName)",
                explanation: "This iPhone needs to be able to reach it.",
                completed: reachStepComplete,
                trailing: testAction,
                additional: inviteeReachabilityStatus
            )
            Divider()
                .padding(.leading, 52)

            stepRow(
                number: 3,
                title: "Connect",
                explanation: "The address came with the invite. Add a key if the owner gave you one.",
                completed: connectComplete,
                trailing: connectAction(joinStep: joinStep),
                additional: connectDetails(serverProfile: serverProfile)
            )
        }
        .background(theme.groupedCard, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func stepRow<Trailing: View, Additional: View>(
        number: Int,
        title: String,
        explanation: String,
        completed: Bool,
        trailing: Trailing,
        additional: Additional
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            stepBadge(number: number, completed: completed)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(Typography.rowTitle.weight(.semibold))
                    .foregroundStyle(theme.textPrimary)
                Text(explanation)
                    .font(Typography.caption)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                additional
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(14)
        .accessibilityElement(children: .contain)
        .accessibilityHint("Step \(number) of 3, \(completed ? "done" : "not done")")
    }

    private func stepBadge(number: Int, completed: Bool) -> some View {
        ZStack {
            Circle()
                .fill(completed ? theme.statusOkTintBackground : theme.raisedFill)
            if completed {
                Image(systemName: "checkmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(theme.statusOK)
            } else {
                Text("\(number)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(theme.textPrimary)
            }
        }
        .frame(width: 28, height: 28)
        .accessibilityLabel(completed ? "Done" : "Step \(number)")
    }

    @ViewBuilder
    private var testAction: some View {
        if coordinator.familyStore.isTestingReachability {
            ProgressView()
                .frame(width: 44, height: 32)
        } else {
            Button("Test") {
                testReachability()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private var inviteeReachabilityStatus: some View {
        if coordinator.familyStore.isTestingReachability {
            Text("Testing the connection…")
                .font(Typography.caption)
                .foregroundStyle(theme.textSecondary)
        } else {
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
    }

    @ViewBuilder
    private func connectDetails(serverProfile: ServerProfile?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let serverProfile {
                Text(serverProfile.baseURLString)
                    .font(Typography.monoCaption)
                    .foregroundStyle(theme.textSecondary)
                    .textSelection(.enabled)
                    .accessibilityLabel("Server address")
            }

            SecureField("API key (optional)", text: $apiKey)
                .font(Typography.secondary)
                .textContentType(.password)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .accessibilityLabel("API key (optional), saved only on this device")

            if let connectionError {
                Text(connectionError)
                    .font(Typography.caption)
                    .foregroundStyle(theme.destructiveText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func connectAction(joinStep: InviteeJoinStep) -> some View {
        if isConnecting {
            ProgressView()
                .frame(width: 64, height: 32)
        } else if joinStep == .ready {
            Label("Connected", systemImage: "checkmark.circle.fill")
                .font(Typography.caption)
                .foregroundStyle(theme.statusOK)
        } else {
            Button("Connect") {
                connect()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(joinStep != .connect)
        }
    }

    private var joinReadOnlyBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Read only until connected", systemImage: "lock.fill")
                .font(Typography.subheadline.weight(.semibold))
                .foregroundStyle(theme.statusWarningTintForeground)
            Text("You can read everything now. Sending is unavailable. Private chats you start stay in your own iCloud.")
                .font(Typography.caption)
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.statusWarningTintBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var bottomButtons: some View {
        VStack(spacing: 8) {
            if participant != nil {
                Button("Open the library") {
                    onFinished()
                }
                .buttonStyle(.borderedProminent)
            }
            Button("Not now") {
                onFinished()
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.textSecondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(theme.sheetBackground)
    }

    // MARK: - Invite acceptance and connection

    private func prepareInviteeStep() {
        guard case .participant(_, _, let joinStep, _) = coordinator.familyStore.state,
              joinStep == .joinedICloud else {
            return
        }
        coordinator.familyStore.acceptInvite()
    }

    private func acceptPendingShareIfNeeded() {
        #if canImport(CloudKit)
        guard let metadata = shareRouter.pendingShareMetadata,
              !isAcceptingInvite else {
            return
        }
        isAcceptingInvite = true
        acceptanceError = nil
        Task { @MainActor in
            do {
                let manager = ShareManager()
                _ = try await manager.accept(metadata)
                await coordinator.familyStore.refreshState()
                guard case .participant(_, _, let joinStep, _) = coordinator.familyStore.state else {
                    acceptanceError = "The invite was accepted, but the shared library is not readable yet. Try again."
                    isAcceptingInvite = false
                    return
                }
                if joinStep == .joinedICloud {
                    coordinator.familyStore.acceptInvite()
                }
                shareRouter.clearPendingShare()
            } catch {
                acceptanceError = error.localizedDescription
            }
            isAcceptingInvite = false
        }
        #endif
    }

    private func testReachability() {
        guard !coordinator.familyStore.isTestingReachability else { return }
        connectionError = nil
        Task { @MainActor in
            await coordinator.familyStore.testInviteeReachability()
        }
    }

    private func connect() {
        guard !isConnecting else { return }
        isConnecting = true
        connectionError = nil
        Task { @MainActor in
            // FamilyStore persists this value through its device-local
            // persistence adapter (Keychain in production), never CloudKit.
            let key = apiKey.isEmpty ? nil : apiKey
            await coordinator.familyStore.connectInvitee(apiKey: key)
            isConnecting = false
            if let message = coordinator.familyStore.errorMessage {
                connectionError = message
                return
            }
            apiKey = ""
            if case .participant(_, _, let joinStep, _) = coordinator.familyStore.state,
               joinStep == .ready {
                onFinished()
            }
        }
    }
}
