import Foundation
import SwiftUI

#if canImport(UIKit)
import Photos
import UIKit

/// An inline generated-image card with loading, Save, and native Share actions.
@MainActor
public struct GeneratedImageBubbleView: View {
    private let imageData: Data?
    private let isLoading: Bool
    private let revisedPrompt: String?
    private let onTapPreview: () -> Void

    @State private var preparedImage: GeneratedImageMedia? = nil
    @State private var temporaryFileURL: URL? = nil
    @State private var loadFailed = false
    @State private var skeletonPhase = 0.0
    @State private var saveRequest: UUID? = nil
    @State private var saveFeedback: GeneratedImageSaveFeedback? = nil
    @State private var isSaving = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        imageData: Data?,
        isLoading: Bool,
        revisedPrompt: String?,
        onTapPreview: @escaping () -> Void
    ) {
        self.imageData = imageData
        self.isLoading = isLoading
        self.revisedPrompt = revisedPrompt
        self.onTapPreview = onTapPreview
    }

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }

    private var prompt: String? {
        guard let revisedPrompt else { return nil }
        let trimmed = revisedPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Keep extreme generated aspect ratios from making an enormous card while
    /// preserving the image's own proportions whenever possible.
    private var imageAspectRatio: CGFloat {
        guard let size = preparedImage?.image.size,
              size.width > 0,
              size.height > 0 else {
            return 1
        }
        return min(max(size.width / size.height, 0.75), 1.5)
    }

    private var showsSkeleton: Bool {
        isLoading || (imageData != nil && preparedImage == nil && !loadFailed)
    }

    private var skeletonAnimationKey: String {
        "\(isLoading)-\(reduceMotion)"
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            promptBubble
            imageCard

            if !isLoading, let media = preparedImage {
                actions(for: media)
            }

            if let feedback = saveFeedback {
                GeneratedImageStatusToast(
                    message: feedback.message,
                    isError: feedback.isError
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if showsSkeleton {
                Text("Image being created")
                    .font(Typography.caption)
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: imageData) { prepareImage() }
        .task(id: skeletonAnimationKey) { await animateSkeletonIfNeeded() }
        .task(id: saveRequest) { await performSaveIfRequested() }
        .onDisappear { resetAfterDisappearance() }
        .accessibilityIdentifier("generated-image-bubble")
    }

    @ViewBuilder
    private var promptBubble: some View {
        if let prompt {
            HStack {
                Spacer(minLength: 32)
                VStack(alignment: .trailing, spacing: 6) {
                    Label("Image", systemImage: "photo")
                        .font(Typography.caption.weight(.semibold))
                        .foregroundStyle(Color.teal)
                    Text(prompt)
                        .font(Typography.body)
                        .foregroundStyle(theme.textPrimary)
                        .multilineTextAlignment(.trailing)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    theme.raisedFill,
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
                .frame(maxWidth: 280, alignment: .trailing)
            }
        }
    }

    @ViewBuilder
    private var imageCard: some View {
        if showsSkeleton {
            loadingSkeleton
        } else if let media = preparedImage {
            Button(action: onTapPreview) {
                Image(uiImage: media.image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .aspectRatio(imageAspectRatio, contentMode: .fit)
                    .clipped()
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .background(
                theme.imageCard,
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(theme.separator, lineWidth: 1)
            }
            .contentShape(Rectangle())
            .accessibilityLabel("Generated image: \(prompt ?? "generated image")")
            .accessibilityHint("Open full-screen image viewer")
        } else {
            unavailableCard
        }
    }

    private var loadingSkeleton: some View {
        GeometryReader { proxy in
            let bandWidth = max(proxy.size.width * 0.35, 1)
            return ZStack {
                Rectangle().fill(theme.imageCard)
                Image(systemName: "photo")
                    .font(.largeTitle.weight(.regular))
                    .foregroundStyle(theme.textTertiary)
                if !reduceMotion {
                    Rectangle()
                        .fill(Color.white.opacity(0.06))
                        .frame(width: bandWidth)
                        .offset(
                            x: -bandWidth
                                + (proxy.size.width + bandWidth) * skeletonPhase
                        )
                }
            }
            .clipped()
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(theme.separator, lineWidth: 1)
        }
        .accessibilityLabel("Image being created")
    }

    private var unavailableCard: some View {
        Rectangle()
            .fill(theme.imageCard)
            .overlay {
                VStack(spacing: 8) {
                    Image(systemName: "photo")
                        .font(.largeTitle)
                        .foregroundStyle(theme.textTertiary)
                    Text("Image unavailable")
                        .font(Typography.caption)
                        .foregroundStyle(theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(theme.separator, lineWidth: 1)
            }
            .accessibilityLabel("Generated image unavailable")
    }

    private func actions(for media: GeneratedImageMedia) -> some View {
        HStack(spacing: 8) {
            Button(action: beginSave) {
                Label(
                    isSaving ? "Saving…" : "Save",
                    systemImage: isSaving ? "hourglass" : "arrow.down.to.line"
                )
            }
            .buttonStyle(.plain)
            .font(Typography.caption.weight(.semibold))
            .foregroundStyle(theme.textSecondary)
            .padding(.horizontal, 8)
            .frame(minHeight: GlassTokens.minimumTouchTarget)
            .disabled(isSaving)
            .accessibilityLabel("Save to Photos")

            if let shareURL = media.shareURL {
                ShareLink(item: shareURL) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .font(Typography.caption.weight(.semibold))
                .foregroundStyle(theme.textSecondary)
                .padding(.horizontal, 8)
                .frame(minHeight: GlassTokens.minimumTouchTarget)
                .accessibilityLabel("Share")
            }
            Spacer(minLength: 0)
        }
        .accessibilityIdentifier("generated-image-actions")
    }

    private func prepareImage() {
        saveRequest = nil
        isSaving = false
        saveFeedback = nil

        if let temporaryFileURL {
            try? FileManager.default.removeItem(at: temporaryFileURL)
        }
        temporaryFileURL = nil
        preparedImage = nil
        loadFailed = false

        guard let imageData else { return }
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "local-ai-chat-bubble-\(UUID().uuidString).png"
            )
        temporaryFileURL = fileURL
        preparedImage = GeneratedImageMedia.prepare(
            data: imageData,
            fileURL: fileURL
        )
        loadFailed = preparedImage == nil
    }

    private func animateSkeletonIfNeeded() async {
        guard isLoading, !reduceMotion else {
            skeletonPhase = 0
            return
        }

        skeletonPhase = 0
        while !Task.isCancelled {
            withAnimation(.linear(duration: 0.8)) { skeletonPhase = 1 }
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { break }
            withAnimation(.linear(duration: 0.8)) { skeletonPhase = 0 }
            try? await Task.sleep(for: .seconds(0.8))
        }
    }

    private func beginSave() {
        guard imageData != nil, !isSaving else { return }
        isSaving = true
        saveFeedback = nil
        saveRequest = UUID()
    }

    private func performSaveIfRequested() async {
        guard let request = saveRequest, let data = imageData else { return }
        defer {
            if saveRequest == request { isSaving = false }
        }

        do {
            try await GeneratedImagePhotoSaver.save(data: data)
            guard saveRequest == request, !Task.isCancelled else { return }
            isSaving = false
            saveFeedback = .saved
            UIAccessibility.post(
                notification: .announcement,
                argument: "Saved to Photos"
            )
        } catch {
            guard saveRequest == request, !Task.isCancelled else { return }
            isSaving = false
            let message = GeneratedImagePhotoSaver.message(for: error)
            saveFeedback = .failed(message)
            UIAccessibility.post(notification: .announcement, argument: message)
        }

        try? await Task.sleep(for: .seconds(2.5))
        guard saveRequest == request, !Task.isCancelled else { return }
        saveFeedback = nil
    }

    private func resetAfterDisappearance() {
        saveRequest = nil
        isSaving = false
        saveFeedback = nil
        if let temporaryFileURL {
            try? FileManager.default.removeItem(at: temporaryFileURL)
            temporaryFileURL = nil
        }
    }
}

// MARK: - Shared generated-image media and actions

@MainActor
struct GeneratedImageMedia {
    let image: UIImage
    let shareURL: URL?

    /// Decodes once for both display and sharing. A temporary PNG gives
    /// ShareLink a concrete image file without putting image bytes in logs or
    /// any persisted model object.
    static func prepare(data: Data, fileURL: URL) -> GeneratedImageMedia? {
        guard let image = UIImage(data: data) else { return nil }

        do {
            guard let pngData = image.pngData() else {
                return GeneratedImageMedia(image: image, shareURL: nil)
            }
            try pngData.write(to: fileURL, options: .atomic)
            return GeneratedImageMedia(image: image, shareURL: fileURL)
        } catch {
            // The image can still be displayed and saved when sharing setup
            // fails; the Share action is simply unavailable in that case.
            return GeneratedImageMedia(image: image, shareURL: nil)
        }
    }
}

enum GeneratedImageSaveFeedback: Equatable {
    case saved
    case failed(String)

    var message: String {
        switch self {
        case .saved: return "Saved to Photos"
        case .failed(let message): return message
        }
    }

    var isError: Bool {
        if case .failed(_) = self { return true }
        return false
    }
}

struct GeneratedImageStatusToast: View {
    let message: String
    let isError: Bool

    @Environment(\.colorScheme) private var colorScheme

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(
                systemName: isError
                    ? "exclamationmark.triangle.fill"
                    : "checkmark.circle.fill"
            )
            Text(message)
                .multilineTextAlignment(.leading)
        }
        .font(Typography.footnote.weight(.semibold))
        .foregroundStyle(
            isError ? theme.statusErrorTintForeground : theme.statusOkTintForeground
        )
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 360, alignment: .leading)
        .background(
            isError ? theme.statusErrorTintBackground : theme.statusOkTintBackground,
            in: Capsule()
        )
        .shadow(color: theme.glassShadow, radius: 12, y: 4)
        .accessibilityIdentifier(isError ? "image-save-error" : "image-save-success")
    }
}

enum GeneratedImageSaveError: LocalizedError {
    case invalidImage
    case permissionDenied
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "This image couldn’t be read."
        case .permissionDenied:
            return "Allow Photo Library access to save this image."
        case .writeFailed:
            return "Couldn’t save to Photos. Please try again."
        }
    }
}

@MainActor
enum GeneratedImagePhotoSaver {
    static func save(data: Data) async throws {
        let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard authorization == .authorized || authorization == .limited else {
            throw GeneratedImageSaveError.permissionDenied
        }

        guard let image = UIImage(data: data),
              let pngData = image.pngData() else {
            throw GeneratedImageSaveError.invalidImage
        }

        // PhotoKit invokes change blocks on its own serial queue. Pass a
        // Sendable file URL rather than capturing a MainActor UIImage, and
        // explicitly opt the block out of MainActor isolation inheritance.
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("local-ai-chat-save-\(UUID().uuidString).png")
        do {
            try pngData.write(to: fileURL, options: .atomic)
        } catch {
            throw GeneratedImageSaveError.writeFailed
        }
        defer { try? FileManager.default.removeItem(at: fileURL) }

        do {
            try await PHPhotoLibrary.shared().performChanges { @Sendable in
                _ = PHAssetChangeRequest.creationRequestForAssetFromImage(at: fileURL)
            }
        } catch {
            throw GeneratedImageSaveError.writeFailed
        }
    }

    static func message(for error: Error) -> String {
        if let saveError = error as? GeneratedImageSaveError {
            return saveError.errorDescription
                ?? "Couldn’t save to Photos. Please try again."
        }
        return "Couldn’t save to Photos. Please try again."
    }
}
#endif
