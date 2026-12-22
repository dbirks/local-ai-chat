import Foundation

#if canImport(UIKit)
import UIKit
#endif

/// Native iOS haptic feedback for Quiet Glass interactions
/// (docs/research/09-ux-polish-motion-a11y.md §3.4).
///
/// Imperative counterpart to declarative `.sensoryFeedback`: use this
/// where a haptic must fire from non-SwiftUI code (audio callbacks,
/// network completions) or where the trigger is a plain event rather
/// than a state change. Never fire on scroll, streaming tokens, or
/// keystrokes. There is no in-app haptics toggle — the system Haptics
/// setting governs.
///
/// All entry points are `@MainActor` (feedback generators are main-thread
/// UI services) and are no-ops on targets without UIKit, so the service
/// stays safe to call from every Apple target.
@MainActor
public enum HapticsService {

    /// Send message — light impact.
    public static func sendMessage() {
        #if canImport(UIKit)
        impact(.light)
        #endif
    }

    /// Model selected in the menu — selection feedback.
    public static func modelChanged() {
        #if canImport(UIKit)
        selection()
        #endif
    }

    /// Setup Connect succeeded ("Connected · 38 ms") — success.
    public static func setupConnected() {
        #if canImport(UIKit)
        notification(.success)
        #endif
    }

    /// Warning state (e.g. partial failure, blocked attachment) — warning.
    public static func warning() {
        #if canImport(UIKit)
        notification(.warning)
        #endif
    }

    /// Connect / Test failed — error.
    public static func error() {
        #if canImport(UIKit)
        notification(.error)
        #endif
    }

    /// Recording started — medium impact.
    public static func recordingStarted() {
        #if canImport(UIKit)
        impact(.medium)
        #endif
    }

    /// Recording stopped — soft impact.
    public static func recordingStopped() {
        #if canImport(UIKit)
        impact(.soft)
        #endif
    }

    /// Pre-warms the generators used by the composer so the first haptic
    /// after `onAppear` is not delayed (§3.4: call `.prepared()` before
    /// the action that will fire it, not inside the tap handler).
    public static func prepare() {
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .light).prepare()
        UIImpactFeedbackGenerator(style: .medium).prepare()
        UIImpactFeedbackGenerator(style: .soft).prepare()
        UINotificationFeedbackGenerator().prepare()
        UISelectionFeedbackGenerator().prepare()
        #endif
    }

    // MARK: - UIKit generators (UIKit targets only)

    #if canImport(UIKit)
    private static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    private static func notification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }

    private static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
    #endif
}
