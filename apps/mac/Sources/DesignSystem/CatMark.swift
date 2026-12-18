import SwiftUI

/// Hush's cat, drawn: white with blue outlines, one eye winking, the blue paw coin above its head.
/// A stand-in until the original artwork is added to Resources (docs/DESIGN.md §2).
struct CatMark: View {
    enum Mood { case idle, sleeping, wink, shh }

    var size: CGFloat = 24
    var mood: Mood = .idle
    var showsCoin = true

    private let white = Color(hex: "#F7F9FC")
    private let blue = HushTheme.accent

    var body: some View {
        Canvas { ctx, sz in
            let s = min(sz.width, sz.height)
            let lw = max(1, s * 0.045)
            let ox = (sz.width - s) / 2
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: y * s) }

            // the coin with a paw, above the head
            if showsCoin {
                let coin = Path(ellipseIn: CGRect(x: ox + 0.38 * s, y: 0.0 * s, width: 0.24 * s, height: 0.24 * s))
                ctx.fill(coin, with: .color(blue))
                for (x, y, r) in [(0.455, 0.075, 0.03), (0.5, 0.06, 0.03), (0.545, 0.075, 0.03)] as [(CGFloat, CGFloat, CGFloat)] {
                    ctx.fill(Path(ellipseIn: CGRect(x: ox + (x - r) * s, y: (y - r) * s, width: 2 * r * s, height: 2 * r * s)), with: .color(white))
                }
                ctx.fill(Path(ellipseIn: CGRect(x: ox + 0.46 * s, y: 0.11 * s, width: 0.08 * s, height: 0.07 * s)), with: .color(white))
            }

            // head with ears
            var head = Path()
            head.move(to: p(0.16, 0.56))
            head.addLine(to: p(0.2, 0.27))
            head.addLine(to: p(0.38, 0.4))
            head.addQuadCurve(to: p(0.62, 0.4), control: p(0.5, 0.36))
            head.addLine(to: p(0.8, 0.27))
            head.addLine(to: p(0.84, 0.56))
            head.addCurve(to: p(0.5, 0.96), control1: p(0.88, 0.8), control2: p(0.72, 0.96))
            head.addCurve(to: p(0.16, 0.56), control1: p(0.28, 0.96), control2: p(0.12, 0.8))
            head.closeSubpath()
            ctx.fill(head, with: .color(white))
            ctx.stroke(head, with: .color(blue), style: StrokeStyle(lineWidth: lw, lineJoin: .round))

            let eye = StrokeStyle(lineWidth: lw * 1.1, lineCap: .round)
            switch mood {
            case .sleeping:
                for x in [0.36, 0.64] as [CGFloat] {
                    var a = Path()
                    a.move(to: p(x - 0.07, 0.62))
                    a.addQuadCurve(to: p(x + 0.07, 0.62), control: p(x, 0.67))
                    ctx.stroke(a, with: .color(blue), style: eye)
                }
            default:
                // left eye open, right eye winking
                ctx.fill(Path(ellipseIn: CGRect(x: ox + 0.3 * s, y: 0.56 * s, width: 0.11 * s, height: 0.13 * s)), with: .color(blue))
                var w = Path()
                w.move(to: p(0.57, 0.63))
                w.addQuadCurve(to: p(0.71, 0.63), control: p(0.64, 0.57))
                ctx.stroke(w, with: .color(blue), style: eye)
            }

            if mood == .shh {
                // a paw on the mouth
                ctx.fill(Path(ellipseIn: CGRect(x: ox + 0.4 * s, y: 0.72 * s, width: 0.2 * s, height: 0.16 * s)), with: .color(white))
                ctx.stroke(Path(ellipseIn: CGRect(x: ox + 0.4 * s, y: 0.72 * s, width: 0.2 * s, height: 0.16 * s)), with: .color(blue), lineWidth: lw)
            } else {
                var mouth = Path()
                mouth.move(to: p(0.45, 0.78))
                mouth.addQuadCurve(to: p(0.5, 0.79), control: p(0.47, 0.81))
                mouth.addQuadCurve(to: p(0.55, 0.78), control: p(0.53, 0.81))
                ctx.stroke(mouth, with: .color(blue), style: StrokeStyle(lineWidth: lw * 0.8, lineCap: .round))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Hush le chat")
    }
}
