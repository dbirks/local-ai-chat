import SwiftUI

/// Outline path for the custom robot glyph: rounded-rectangle head, a
/// short antenna stem with a dot, and two circular eyes.
///
/// Drawn in proportions of the view's bounds so it stays crisp at 26 pt
/// (chip), 32 pt (list row), and 64 pt (model editor). Stroke the shape
/// and fill the eyes separately via `RobotGlyph`.
public struct RobotGlyphShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let width = rect.width
        let height = rect.height
        var path = Path()

        // Head: rounded rectangle, leaving room for the antenna above.
        let head = CGRect(
            x: rect.minX + width * 0.14,
            y: rect.minY + height * 0.30,
            width: width * 0.72,
            height: height * 0.58
        )
        path.addRoundedRect(in: head, cornerSize: CGSize(width: width * 0.20, height: width * 0.20))

        // Antenna stem from the head's top edge to the dot.
        path.move(to: CGPoint(x: rect.midX, y: rect.minY + height * 0.10))
        path.addLine(to: CGPoint(x: rect.midX, y: head.minY))

        // Antenna dot.
        path.addEllipse(in: CGRect(
            x: rect.midX - width * 0.055,
            y: rect.minY + height * 0.045,
            width: width * 0.11,
            height: width * 0.11
        ))

        return path
    }
}

/// Filled robot glyph: stroked head/antenna plus two filled eyes, in the
/// current foreground style. Scales with the enclosing frame.
public struct RobotGlyph: View {
    public init() {}

    public var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            let eyeDiameter = max(2.0, size * 0.10)
            ZStack {
                RobotGlyphShape()
                    .stroke(style: StrokeStyle(lineWidth: max(1.5, size * 0.07), lineCap: .round))

                HStack(spacing: size * 0.20) {
                    Circle().frame(width: eyeDiameter, height: eyeDiameter)
                    Circle().frame(width: eyeDiameter, height: eyeDiameter)
                }
                .position(x: proxy.size.width / 2, y: proxy.size.height * 0.59)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
