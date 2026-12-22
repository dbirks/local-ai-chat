import SwiftUI

/// Quiet Glass spring choreography (docs/research/09-ux-polish-motion-a11y.md §3).
///
/// Every animation is a pure function of the caller's
/// `@Environment(\.accessibilityReduceMotion)` value, so views read the
/// environment once at container level and pass the flag in — the tokens
/// themselves stay `Sendable` and free of environment access. Springs are
/// for geometry morphs; eases are for fades and pulses (§3.1). Reduce
/// Transparency does not change animation curves — glass surfaces swap to
/// solid fills via `QuietGlassSurfaceModifier` in `GlassTokens.swift`.
///
/// Reduce Motion fallbacks (§3.5): springs collapse to a 0.15 s
/// `easeInOut` crossfade, and the continuous pulses (`orbBreathing`,
/// `caretPulse`) return `nil` so callers render a static state instead.
public enum MotionTokens: Sendable {

    /// Fallback used for every spring when Reduce Motion is on (§3.5).
    public static var reduceMotionFallback: Animation {
        .easeInOut(duration: 0.15)
    }

    /// Idle composer ↔ focused card morph.
    ///
    /// Task contract: `.snappy` with a whisper of bounce; a short
    /// `easeInOut` crossfade when Reduce Motion is on.
    public static func composerMorph(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: 0.12)
            : .snappy(duration: 0.28, extraBounce: 0.04)
    }

    /// Model chip → model menu reveal (§3.2: spring 0.42 / 0.84).
    public static func chipReveal(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? reduceMotionFallback
            : .spring(response: 0.42, dampingFraction: 0.84)
    }

    /// iPhone slide-over drawer settle (§3.2: spring 0.38 / 0.86).
    /// Reduce Motion: no overshoot — the drawer crossfades instead.
    public static func drawerSpring(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? reduceMotionFallback
            : .spring(response: 0.38, dampingFraction: 0.86)
    }

    /// Thinking chevron expand/collapse, 0° → 90° (§3.2: spring 0.30 / 0.80).
    /// Reduce Motion: a plain ease, no spring overshoot.
    public static func chevronRotation(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? reduceMotionFallback
            : .spring(response: 0.30, dampingFraction: 0.80)
    }

    /// Live-voice orb breathing, 1.0 ↔ 1.06 over a 2.4 s cycle (§3.2, G-17).
    /// Returns `nil` when Reduce Motion is on — render the orb static at 1.0
    /// and let the status text carry the state.
    public static func orbBreathing(reduceMotion: Bool) -> Animation? {
        reduceMotion
            ? nil
            : .easeInOut(duration: 2.4).repeatForever(autoreverses: true)
    }

    /// Streaming caret opacity pulse, 0.9 s cycle (§3.2).
    /// Returns `nil` when Reduce Motion is on — render a static caret at
    /// full opacity.
    public static func caretPulse(reduceMotion: Bool) -> Animation? {
        reduceMotion
            ? nil
            : .easeInOut(duration: 0.45).repeatForever(autoreverses: true)
    }
}

// MARK: - quietMotion

/// Applies `animation` to `value`, or disables animation entirely when
/// `animation` is `nil` (the Reduce Motion signal from `orbBreathing` /
/// `caretPulse`). Prefer this over `.animation(_:value:)` at call sites
/// that consume the optional animations so the `nil` case is explicit.
public struct QuietMotionModifier<Value: Equatable>: ViewModifier {
    let animation: Animation?
    let value: Value

    public init(animation: Animation?, value: Value) {
        self.animation = animation
        self.value = value
    }

    public func body(content: Content) -> some View {
        if let animation {
            content.animation(animation, value: value)
        } else {
            content.animation(nil, value: value)
        }
    }
}

extension View {
    /// Animates `value` with `animation`, or not at all when `animation`
    /// is `nil` (e.g. `MotionTokens.orbBreathing(reduceMotion: true)`).
    public func quietMotion<Value: Equatable>(
        _ animation: Animation?,
        value: Value
    ) -> some View {
        modifier(QuietMotionModifier(animation: animation, value: value))
    }
}
