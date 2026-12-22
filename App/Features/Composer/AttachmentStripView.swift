import SwiftUI
import Foundation
import UIKit
import LACModels
import LAPersistence
import LAFeatureState

/// Horizontally scrolling attachment tray with local image thumbnails.
public struct AttachmentStripView: View {
    let attachments: [MessageAttachment]
    let onRemove: (MessageAttachment) -> Void

    @State private var thumbnails: [UUID: UIImage] = [:]
    @State private var loadGeneration = 0

    @Environment(\.colorScheme) private var colorScheme

    public init(
        attachments: [MessageAttachment],
        onRemove: @escaping (MessageAttachment) -> Void
    ) {
        self.attachments = attachments
        self.onRemove = onRemove
    }

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }
    private var visibleAttachments: ArraySlice<MessageAttachment> {
        attachments.prefix(ComposerStateMachine.maxAttachments)
    }

    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(visibleAttachments) { attachment in
                    ZStack(alignment: .topTrailing) {
                        thumbnail(for: attachment)

                        Button(action: { onRemove(attachment) }) {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 20, height: 20)
                                .background(theme.raisedFill, in: .circle)
                                .overlay {
                                    Circle().stroke(theme.separator, lineWidth: 1)
                                }
                        }
                        .frame(
                            width: GlassTokens.minimumTouchTarget,
                            height: GlassTokens.minimumTouchTarget
                        )
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(attachment.filename)")
                    }
                    .frame(width: 56, height: 56)
                    .accessibilityLabel(attachment.filename)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
        }
        .onAppear { loadThumbnails() }
        .onChange(of: attachments) { _, _ in loadThumbnails() }
    }

    private func thumbnail(for attachment: MessageAttachment) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.raisedFill)

            if let image = thumbnails[attachment.id] {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: symbol(for: attachment.kind))
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }

    private func symbol(for kind: AttachmentKind) -> String {
        switch kind {
        case .image: return "photo"
        case .pdf: return "doc.fill"
        case .textFile: return "doc.text"
        case .other: return "doc"
        }
    }

    private func loadThumbnails() {
        loadGeneration += 1
        let generation = loadGeneration
        thumbnails.removeAll()

        let requested = Array(visibleAttachments.filter { $0.kind == .image })
        guard !requested.isEmpty else { return }

        Task { @MainActor in
            guard let store = try? await AssetStore() else { return }
            for attachment in requested {
                guard let data = try? await store.loadAsset(assetID: attachment.localAssetID),
                      let image = UIImage(data: data) else { continue }
                guard generation == loadGeneration else { return }
                thumbnails[attachment.id] = image
            }
        }
    }
}
