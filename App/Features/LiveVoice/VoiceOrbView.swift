import SwiftUI
import LAAudio

/// Decorative, text-independent voice orb. The screen always supplies a status
/// label, so motion and colour are never the only way to understand the state.
public struct VoiceOrbView: View {
    public let phase: LiveVoicePhase
    public let orbAmplitude: Float

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathIsExpanded = false
    @State private var sheenAngle = Angle.degrees(0)

    public init(phase: LiveVoicePhase, orbAmplitude: Float = 0) {
        self.phase = phase
        self.orbAmplitude = orbAmplitude
    }

    /// Convenience spelling for callers that use the shorter amplitude name.
    public init(phase: LiveVoicePhase, amplitude: Float) {
        self.init(phase: phase, orbAmplitude: amplitude)
    }

    private var theme: ThemeColors { ThemeColors.resolved(for: .dark) }
    private var isDimmed: Bool {
        switch phase {
        case .muted, .paused, .ended, .failed(_):
            return true
        default:
            return false
        }
    }

    private var orbScale: CGFloat {
        guard !reduceMotion else { return 1 }
        switch phase {
        case .listening:
            return breathIsExpanded ? 1.06 : 1.0
        case .speaking:
            let level = min(1, max(0, CGFloat(orbAmplitude)))
            return 1 + level * 0.12
        case .thinking:
            return 1.03
        default:
            return 1
        }
    }

    private var orbOpacity: Double {
        switch phase {
        case .connecting:
            return 0.92
        case .muted, .paused:
            return 0.58
        case .ended, .failed(_):
            return 0.42
        default:
            return 1
        }
    }

    private var orbColors: [Color] {
        if isDimmed {
            return [
                theme.textSecondary.opacity(0.82),
                theme.textTertiary.opacity(0.62),
                theme.textTertiary.opacity(0.28)
            ]
        }
        return [
            Color.white.opacity(0.98),
            theme.textPrimary.opacity(0.88),
            theme.textPrimary.opacity(0.48)
        ]
    }

    public var body: some View {
        ZStack {
            // The two quiet rings remain crisp when motion is reduced.
            Circle()
                .stroke(Color.white.opacity(0.045), lineWidth: 1)
                .frame(width: 280, height: 280)
            Circle()
                .stroke(Color.white.opacity(isDimmed ? 0.04 : 0.07), lineWidth: 1)
                .frame(width: 220, height: 220)

            ZStack {
                Circle()
                    .fill(RadialGradient(
                        colors: orbColors,
                        center: .center,
                        startRadius: 8,
                        endRadius: 80
                    ))

                if phase == .thinking, !reduceMotion {
                    LinearGradient(
                        colors: [.clear, Color.white.opacity(0.32), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .rotationEffect(sheenAngle)
                    .clipShape(Circle())
                }
            }
            .frame(width: 160, height: 160)
            .scaleEffect(orbScale)
            .opacity(orbOpacity)
            .shadow(color: Color.white.opacity(isDimmed ? 0.04 : 0.18), radius: 30)
        }
        .frame(width: 280, height: 280)
        .accessibilityHidden(true)
        .onAppear { startMotion() }
        .onChange(of: phase) { _, _ in startMotion() }
        .onChange(of: reduceMotion) { _, _ in startMotion() }
    }

    private func startMotion() {
        guard !reduceMotion else {
            breathIsExpanded = false
            sheenAngle = .degrees(0)
            return
        }

        switch phase {
        case .listening:
            sheenAngle = .degrees(0)
            if let animation = MotionTokens.orbBreathing(reduceMotion: false) {
                withAnimation(animation) {
                    breathIsExpanded.toggle()
                }
            }
        case .thinking:
            breathIsExpanded = false
            withAnimation(.linear(duration: 3.6).repeatForever(autoreverses: false)) {
                sheenAngle = .degrees(360)
            }
        default:
            breathIsExpanded = false
            sheenAngle = .degrees(0)
        }
    }
}
