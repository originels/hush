import SwiftUI

/// Hush's mark: an H made of two cards of the investigation graph, joined by two links. Each link goes dark to bright
/// and ends in a plug on the card where it arrives, one on the left, one on the right, as on the graph.
/// Drawn in a 100×100 box; the app icon, the site and the disk image use the same geometry.
struct HushLogo: View {
    var size: CGFloat = 24

    var body: some View {
        Canvas { ctx, sz in
            let s = min(sz.width, sz.height)
            ctx.translateBy(x: (sz.width - s) / 2, y: 0)
            ctx.scaleBy(x: s / 100, y: s / 100)
            HushLogo.draw(in: ctx, outline: size < 32 ? 6 : 4)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Hush")
    }

    /// `outline`: thicker when small, or the cards would fade away.
    private static func draw(in ctx: GraphicsContext, outline w: CGFloat) {
        let light = Gradient(colors: [.white.opacity(0.12), .white])
        // the two links, one each way
        ctx.fill(Path(CGRect(x: 35, y: 34.25, width: 38, height: 5.5)),
                 with: .linearGradient(light, startPoint: CGPoint(x: 73, y: 0), endPoint: CGPoint(x: 42, y: 0)))
        ctx.fill(Path(CGRect(x: 27, y: 60.25, width: 38, height: 5.5)),
                 with: .linearGradient(light, startPoint: CGPoint(x: 27, y: 0), endPoint: CGPoint(x: 58, y: 0)))
        // the two cards
        for x in [8, 73] as [CGFloat] {
            let card = Path(roundedRect: CGRect(x: x, y: 8, width: 19, height: 84).insetBy(dx: w / 2, dy: w / 2), cornerRadius: 9.5 - w / 2)
            ctx.fill(card, with: .color(Color(hex: "#101114")))
            ctx.stroke(card, with: .color(Color(hex: "#8A9099")), lineWidth: w)
        }
        // the plugs, on the inner edge of each card
        ctx.fill(Path(roundedRect: CGRect(x: 26, y: 27.5, width: 10, height: 19), cornerRadii: RectangleCornerRadii(bottomTrailing: 7, topTrailing: 7)), with: .color(.white))
        ctx.fill(Path(roundedRect: CGRect(x: 64, y: 53.5, width: 10, height: 19), cornerRadii: RectangleCornerRadii(topLeading: 7, bottomLeading: 7)), with: .color(.white))
    }
}
