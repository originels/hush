import SwiftUI

/// A small onion, for Tor: a bulb with its layers and a sprout. Drawn here rather than taken
/// from the Tor Project's logo, which is their trademark.
struct OnionMark: View {
    var size: CGFloat = 14
    var color: Color = HushTheme.text

    var body: some View {
        Canvas { ctx, sz in
            let s = min(sz.width, sz.height)
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            let lw = max(1, s * 0.075)
            let style = StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round)

            // the bulb: round at the bottom, coming to a point under the sprout
            var bulb = Path()
            bulb.move(to: p(0.5, 0.2))
            bulb.addCurve(to: p(0.9, 0.62), control1: p(0.62, 0.32), control2: p(0.9, 0.4))
            bulb.addCurve(to: p(0.5, 0.96), control1: p(0.9, 0.84), control2: p(0.72, 0.96))
            bulb.addCurve(to: p(0.1, 0.62), control1: p(0.28, 0.96), control2: p(0.1, 0.84))
            bulb.addCurve(to: p(0.5, 0.2), control1: p(0.1, 0.4), control2: p(0.38, 0.32))
            ctx.stroke(bulb, with: .color(color), style: style)

            // two inner layers
            for (w, top) in [(0.24, 0.34), (0.1, 0.5)] as [(CGFloat, CGFloat)] {
                var layer = Path()
                layer.move(to: p(0.5, top))
                layer.addCurve(to: p(0.5, 0.94), control1: p(0.5 + w * 1.6, top + 0.16), control2: p(0.5 + w, 0.9))
                layer.move(to: p(0.5, top))
                layer.addCurve(to: p(0.5, 0.94), control1: p(0.5 - w * 1.6, top + 0.16), control2: p(0.5 - w, 0.9))
                ctx.stroke(layer, with: .color(color.opacity(0.75)), style: style)
            }

            // the sprout
            var sprout = Path()
            sprout.move(to: p(0.5, 0.2))
            sprout.addQuadCurve(to: p(0.66, 0.03), control: p(0.52, 0.08))
            sprout.move(to: p(0.5, 0.2))
            sprout.addQuadCurve(to: p(0.38, 0.05), control: p(0.47, 0.1))
            ctx.stroke(sprout, with: .color(color), style: style)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Tor")
    }
}
