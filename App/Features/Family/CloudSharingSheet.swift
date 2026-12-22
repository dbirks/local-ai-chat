import Foundation
import SwiftUI

#if canImport(CloudKit)
import CloudKit
#endif

#if canImport(UIKit)
import UIKit
#endif

#if canImport(CloudKit)
import LAPersistence

/// The family UI uses the existing ShareManager operation under this spelling
/// so preparation and presentation have one obvious entry point.
public extension ShareManager {
    public func fetchOrCreateFamilyShare() async throws -> CKShare {
        try await createOrFetchFamilyShare()
    }
}
#endif

#if canImport(CloudKit) && canImport(UIKit)
/// Presents Apple's sharing UI for an already saved zone-wide share.
///
/// Network preparation happens in FamilyLibraryView before this representable
/// is shown. In particular, this type never creates a share from a deprecated
/// initializer.
@MainActor
public struct CloudSharingSheet: UIViewControllerRepresentable {
    let share: CKShare
    let container: CKContainer
    let onShareChanged: () -> Void
    let onShareStopped: () -> Void
    let onError: (Error) -> Void

    public init(
        share: CKShare,
        container: CKContainer = CKContainer(identifier: CloudKitSchema.containerID),
        onShareChanged: @escaping () -> Void = {},
        onShareStopped: @escaping () -> Void = {},
        onError: @escaping (Error) -> Void = { _ in }
    ) {
        self.share = share
        self.container = container
        self.onShareChanged = onShareChanged
        self.onShareStopped = onShareStopped
        self.onError = onError
    }

    public func makeUIViewController(context: Context) -> UIViewController {
        CloudSharingPresenter(
            share: share,
            container: container,
            delegate: context.coordinator
        )
    }

    public func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        // The share and container are stable for the lifetime of this sheet.
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(
            onShareChanged: onShareChanged,
            onShareStopped: onShareStopped,
            onError: onError
        )
    }

    @MainActor
    public final class Coordinator: NSObject, UICloudSharingControllerDelegate {
        private let onShareChanged: () -> Void
        private let onShareStopped: () -> Void
        private let onError: (Error) -> Void

        init(
            onShareChanged: @escaping () -> Void,
            onShareStopped: @escaping () -> Void,
            onError: @escaping (Error) -> Void
        ) {
            self.onShareChanged = onShareChanged
            self.onShareStopped = onShareStopped
            self.onError = onError
        }

        public func cloudSharingControllerDidSaveShare(_ controller: UICloudSharingController) {
            onShareChanged()
        }

        public func cloudSharingControllerDidStopSharing(_ controller: UICloudSharingController) {
            onShareStopped()
        }

        public func cloudSharingController(
            _ controller: UICloudSharingController,
            failedToSaveShareWithError error: Error
        ) {
            onError(error)
        }

        public func itemTitle(for controller: UICloudSharingController) -> String? {
            "Family Library"
        }

        public func itemType(for controller: UICloudSharingController) -> String? {
            "public.item"
        }

        public func itemThumbnailData(for controller: UICloudSharingController) -> Data? {
            UIImage(named: "AppIcon")?.pngData()
        }
    }
}

@MainActor
private final class CloudSharingPresenter: UIViewController {
    private let share: CKShare
    private let container: CKContainer
    private weak var delegate: UICloudSharingControllerDelegate?
    private var sharingController: UICloudSharingController?

    init(
        share: CKShare,
        container: CKContainer,
        delegate: UICloudSharingControllerDelegate
    ) {
        self.share = share
        self.container = container
        self.delegate = delegate
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("CloudSharingPresenter requires a share and container")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard sharingController == nil else { return }

        // This is the current, non-deprecated initializer. The CKShare has
        // already been saved by ShareManager before presentation.
        let controller = UICloudSharingController(share: share, container: container)
        controller.delegate = delegate
        controller.availablePermissions = [.allowPrivate, .allowReadOnly, .allowReadWrite]
        if let popover = controller.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = view.bounds
            popover.permittedArrowDirections = .any
        }
        sharingController = controller
        present(controller, animated: true)
    }
}
#endif
