import SwiftUI

/// Hush's mark: an H whose crossbar is a link between two points, like an edge in the investigation graph.
/// White bars, blue link. Drawn in a 100×100 box so the app icon uses the same geometry.
struct HushLogo: View {
    var size: CGFloat = 24
    /// Draws everything in one colour, for faint decorative uses.
    var mono: Color? = nil

    var body: some View {
        Canvas { ctx, sz in
            HushLogo.draw(in: &ctx, size: min(sz.width, sz.height),
                          origin: CGPoint(x: (sz.width - min(sz.width, sz.height)) / 2, y: 0),
                          bars: mono ?? .white, link: mono ?? HushTheme.accent)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Hush")
    }

    static func draw(in ctx: inout GraphicsContext, size s: CGFloat, origin o: CGPoint, bars: Color, link: Color) {
        func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: o.x + x * s / 100, y: o.y + y * s / 100, width: w * s / 100, height: h * s / 100)
        }
        // the two bars of the H
        for x in [16, 70] as [CGFloat] {
            ctx.fill(Path(roundedRect: r(x, 8, 14, 84), cornerRadius: 7 * s / 100), with: .color(bars))
        }
        // the link and its two points
        ctx.fill(Path(r(30, 47, 40, 6)), with: .color(link))
        for x in [30, 70] as [CGFloat] {
            ctx.fill(Path(ellipseIn: r(x - 10, 40, 20, 20)), with: .color(link))
        }
    }
}
