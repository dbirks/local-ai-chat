import Foundation
import SwiftUI

#if canImport(UIKit)
import UIKit

/// A dark, full-screen generated-image viewer with native zoom and dismissal
/// gestures. Save and Share use the same local helpers as the inline bubble.
@MainActor
public struct ImageLightboxView: View {
    private let imageData: Data
    private let revisedPrompt: String?
    private let onDismiss: () -> Void

    @State private var preparedImage: GeneratedImageMedia? = nil
    @State private var temporaryFileURL: URL? = nil
    @State private var loadFailed = false
    @State private var magnification = 1.0
    @State private var pinchBaseMagnification = 1.0
    @State private var dragOffset = CGSize.zero
    @State private var isPromptExpanded = false
    @State private var saveRequest: UUID? = nil
    @State private var saveFeedback: GeneratedImageSaveFeedback? = nil
    @State private var isSaving = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.safeAreaInsets) private var safeAreaInsets

    public init(
        imageData: Data,
        revisedPrompt: String?,
        onDismiss: @escaping () -> Void
    ) {
        self.imageData = imageData
        self.revisedPrompt = revisedPrompt
        self.onDismiss = onDismiss
    }

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }

    private var prompt: String? {
        guard let revisedPrompt else { return nil }
        let trimmed = revisedPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private var motionAnimation: Animation {
        reduceMotion
            ? MotionTokens.reduceMotionFallback
            : .spring(response: 0.28, dampingFraction: 0.85)
    }

    private var closeForeground: Color {
        // QuietGlassSurface's Reduce Transparency fallback follows the active
        // color scheme, while this viewer itself remains dark.
        reduceTransparency && colorScheme == .light ? .black : .white
    }

    public var body: some View {
        VStack(spacing: 0) {
            Group {
                if let media = preparedImage {
                    zoomableImage(for: media)
                } else if loadFailed {
                    Text("Image unavailable")
                        .font(Typography.body)
                        .foregroundStyle(Color.white.opacity(0.75))
                        .accessibilityLabel("Generated image unavailable")
                } else {
                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(.white)
                        Text("Loading image…")
                            .font(Typography.caption)
                            .foregroundStyle(Color.white.opacity(0.7))
                    }
                    .accessibilityLabel("Loading image")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, safeAreaInsets.top + 64)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            bottomBar
        }
        .background(theme.liveVoiceBackground)
        .ignoresSafeArea()
        .overlay(alignment: .topTrailing) {
            closeButton
                .padding(.trailing, 16)
                .padding(.top, safeAreaInsets.top + 8)
        }
        .task(id: imageData) { prepareImage() }
        .task(id: saveRequest) { await performSaveIfRequested() }
        .onDisappear { resetAfterDisappearance() }
        .accessibilityIdentifier("image-lightbox")
    }

    private func zoomableImage(for media: GeneratedImageMedia) -> some View {
        Image(uiImage: media.image)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scaleEffect(magnification)
            .offset(dragOffset)
            .gesture(imageGestures)
            .accessibilityLabel("Generated image: \(prompt ?? "generated image")")
            .accessibilityHint(
                "Pinch to zoom. Double-tap to zoom. Drag to dismiss."
            )
    }

    private var imageGestures: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                magnification = min(
                    max(pinchBaseMagnification * value.magnification, 1),
                    4
                )
                if magnification > 1.01 { dragOffset = .zero }
            }
            .onEnded { _ in
                if magnification <= 1.01 {
                    withAnimation(motionAnimation) {
                        magnification = 1
                        pinchBaseMagnification = 1
                        dragOffset = .zero
                    }
                } else {
                    // MagnifyGesture reports relative to each new pinch. Keep
                    // the current scale as the base for the next gesture.
                    pinchBaseMagnification = magnification
                }
            }
            .simultaneousGesture(
                TapGesture(count: 2).onEnded { _ in
                    toggleZoom()
                }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        // At 1x, dragging belongs to dismissal. At higher
                        // magnifications the pinch owns the image interaction.
                        guard magnification <= 1.01 else { return }
                        dragOffset = value.translation
                    }
                    .onEnded { value in
                        guard magnification <= 1.01 else { return }
                        let shouldDismiss = abs(value.translation.height) > 120
                            || abs(value.velocity.height) > 800
                        if shouldDismiss {
                            onDismiss()
                        } else {
                            withAnimation(motionAnimation) {
                                dragOffset = .zero
                            }
                        }
                    }
            )
    }

    private func toggleZoom() {
        withAnimation(motionAnimation) {
            dragOffset = .zero
            if magnification > 1.01 {
                magnification = 1
                pinchBaseMagnification = 1
            } else {
                magnification = 2
                pinchBaseMagnification = 2
            }
        }
    }

    private var closeButton: some View {
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .font(.title3.weight(.semibold))
                .foregroundStyle(closeForeground)
                .frame(
                    width: GlassTokens.topButtonSize,
                    height: GlassTokens.topButtonSize
                )
                .quietGlassSurface(
                    in: .circle,
                    interactive: true,
                    tint: Color.black.opacity(0.35)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
        .accessibilityIdentifier("image-lightbox-close")
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if let prompt {
                promptDisclosure(prompt)
            }

            if let feedback = saveFeedback {
                GeneratedImageStatusToast(
                    message: feedback.message,
                    isError: feedback.isError
                )
                .frame(maxWidth: .infinity)
            }

            if let media = preparedImage {
                HStack(spacing: 12) {
                    saveButton
                    if let shareURL = media.shareURL {
                        shareLink(shareURL)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(
            LinearGradient(
                colors: [
                    theme.liveVoiceBackground.opacity(0),
                    theme.liveVoiceBackground.opacity(0.96)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .safeAreaPadding(.bottom)
    }

    @ViewBuilder
    private func promptDisclosure(_ prompt: String) -> some View {
        VStack(spacing: 8) {
            Button(action: { isPromptExpanded.toggle() }) {
                HStack(spacing: 6) {
                    Image(systemName: "photo")
                    Text("Image prompt")
                    Spacer(minLength: 0)
                    Image(
                        systemName: isPromptExpanded
                            ? "chevron.down"
                            : "chevron.up"
                    )
                }
                .font(Typography.caption.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.82))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, minHeight: GlassTokens.minimumTouchTarget)
            .accessibilityLabel(
                isPromptExpanded ? "Hide image prompt" : "Show image prompt"
            )
            .accessibilityValue(isPromptExpanded ? "Expanded" : "Collapsed")

            if isPromptExpanded {
                Text(prompt)
                    .font(Typography.footnote)
                    .foregroundStyle(Color.white.opacity(0.78))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(
                        Color.white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .textSelection(.enabled)
                    .transition(.opacity)
            }
        }
        .animation(
            reduceMotion ? nil : .easeInOut(duration: 0.2),
            value: isPromptExpanded
        )
    }

    private var saveButton: some View {
        Button(action: beginSave) {
            Label(
                isSaving ? "Saving…" : "Save",
                systemImage: isSaving ? "hourglass" : "arrow.down.to.line"
            )
            .font(Typography.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: GlassTokens.minimumTouchTarget)
            .background(Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isSaving)
        .accessibilityLabel("Save to Photos")
        .accessibilityIdentifier("image-lightbox-save")
    }

    private func shareLink(_ shareURL: URL) -> some View {
        ShareLink(item: shareURL) {
            Label("Share", systemImage: "square.and.arrow.up")
                .font(Typography.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(minHeight: GlassTokens.minimumTouchTarget)
                .background(Color.white.opacity(0.12), in: Capsule())
        }
        .accessibilityLabel("Share")
        .accessibilityIdentifier("image-lightbox-share")
    }

    private func prepareImage() {
        saveRequest = nil
        isSaving = false
        saveFeedback = nil
        magnification = 1
        pinchBaseMagnification = 1
        dragOffset = .zero
        isPromptExpanded = false

        if let temporaryFileURL {
            try? FileManager.default.removeItem(at: temporaryFileURL)
        }
        temporaryFileURL = nil
        preparedImage = nil
        loadFailed = false

        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "local-ai-chat-lightbox-\(UUID().uuidString).png"
            )
        temporaryFileURL = fileURL
        preparedImage = GeneratedImageMedia.prepare(
            data: imageData,
            fileURL: fileURL
        )
        loadFailed = preparedImage == nil
    }

    private func beginSave() {
        guard !isSaving else { return }
        isSaving = true
        saveFeedback = nil
        saveRequest = UUID()
    }

    private func performSaveIfRequested() async {
        guard let request = saveRequest else { return }
        defer {
            if saveRequest == request { isSaving = false }
        }

        do {
            try await GeneratedImagePhotoSaver.save(data: imageData)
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
#endif
