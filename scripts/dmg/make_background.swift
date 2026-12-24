// The window that opens with Hush.dmg (640 × 400 points), drawn at 1× and 2× then merged into one TIFF:
//   swiftc scripts/dmg/make_background.swift -o /tmp/dmgbg && /tmp/dmgbg bg.png 1 && /tmp/dmgbg bg@2x.png 2
//   tiffutil -cathidpicheck bg.png bg@2x.png -out scripts/dmg/background.tiff
// Hush.app sits at (170, 215) and Applications at (470, 215), from the top left (scripts/package_release.sh).
import AppKit

let args = CommandLine.arguments
let out = args[1], k = CGFloat(Double(args[2])!)
let W: CGFloat = 640, H: CGFloat = 400
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * k), pixelsHigh: Int(H * k), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

func hex(_ v: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
}
let text = hex(0xF5F6F8), secondary = hex(0x8E939C), muted = hex(0x6B7079)
let center = NSMutableParagraphStyle(); center.alignment = .center

NSColor.black.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()

// A faint grid, like the investigation board behind the graph.
NSColor(white: 1, alpha: 0.035).setStroke()
let grid = NSBezierPath(); grid.lineWidth = 1
for x in stride(from: CGFloat(0), through: W, by: 32) { grid.move(to: NSPoint(x: x + 0.5, y: 0)); grid.line(to: NSPoint(x: x + 0.5, y: H)) }
for y in stride(from: CGFloat(0), through: H, by: 32) { grid.move(to: NSPoint(x: 0, y: y + 0.5)); grid.line(to: NSPoint(x: W, y: y + 0.5)) }
grid.stroke()

// Fade the grid out towards the edges so the middle stays calm.
let fade = NSGradient(colors: [NSColor(white: 0, alpha: 0), NSColor(white: 0, alpha: 0.85)])!
fade.draw(in: NSBezierPath(rect: NSRect(x: 0, y: 0, width: W, height: H)), relativeCenterPosition: .zero)

// Hush's mark (apps/mac/Sources/DesignSystem/HushLogo.swift), in a 100 × 100 box flipped for AppKit.
func logo(at o: NSPoint, size s: CGFloat) {
    let ctx = NSGraphicsContext.current!.cgContext, w: CGFloat = 6
    ctx.saveGState(); defer { ctx.restoreGState() }
    ctx.translateBy(x: o.x, y: o.y + s); ctx.scaleBy(x: s / 100, y: -s / 100)
    for (from, to, box) in [(73, 42, CGRect(x: 35, y: 34.25, width: 38, height: 5.5)), (27, 58, CGRect(x: 27, y: 60.25, width: 38, height: 5.5))] as [(CGFloat, CGFloat, CGRect)] {
        ctx.saveGState(); ctx.clip(to: box)
        let light = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [CGColor(gray: 1, alpha: 0.12), CGColor(gray: 1, alpha: 1)] as CFArray, locations: nil)!
        ctx.drawLinearGradient(light, start: CGPoint(x: from, y: 0), end: CGPoint(x: to, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }
    for x in [8, 73] as [CGFloat] {
        ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: 8, width: 19, height: 84).insetBy(dx: w / 2, dy: w / 2), cornerWidth: 9.5 - w / 2, cornerHeight: 9.5 - w / 2, transform: nil))
        ctx.setFillColor(CGColor(srgbRed: 0x10 / 255, green: 0x11 / 255, blue: 0x14 / 255, alpha: 1))
        ctx.setStrokeColor(CGColor(srgbRed: 0x8A / 255, green: 0x90 / 255, blue: 0x99 / 255, alpha: 1))
        ctx.setLineWidth(w); ctx.drawPath(using: .fillStroke)
    }
    ctx.setFillColor(.white)
    for (clip, y) in [(26, 27.5), (64, 53.5)] as [(CGFloat, CGFloat)] {
        // a pill, of which only the half outside the card shows
        ctx.saveGState(); ctx.clip(to: CGRect(x: clip, y: y, width: 10, height: 19))
        ctx.addPath(CGPath(roundedRect: CGRect(x: clip == 26 ? 16 : 64, y: y, width: 20, height: 19), cornerWidth: 7, cornerHeight: 7, transform: nil))
        ctx.fillPath(); ctx.restoreGState()
    }
}

// Brand line at the top: the mark and "Hush".
let brand: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: text, .kern: -0.2]
let brandWord = NSAttributedString(string: "Hush", attributes: brand)
let markSize: CGFloat = 22, gap: CGFloat = 7
let brandW = markSize + gap + brandWord.size().width
let bx = (W - brandW) / 2, by = H - 52
logo(at: NSPoint(x: bx, y: by), size: markSize)
brandWord.draw(at: NSPoint(x: bx + markSize + gap, y: by + (markSize - brandWord.size().height) / 2 + 1))

// Title.
let title: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 24, weight: .bold), .foregroundColor: text,
                                            .paragraphStyle: center, .kern: -0.3]
("Drag Hush to Applications" as NSString).draw(in: NSRect(x: 0, y: H - 100, width: W, height: 34), withAttributes: title)

// Between the two icons, a link of the graph (drawEdge in apps/mac/Sources/Views/GraphView.swift):
// dark where it leaves Hush, brighter all the way to a small plug on Applications. Drawn larger than on the graph, and touching both icons.
let y = H - 215, start: CGFloat = 214, end: CGFloat = 418
NSGradient(starting: NSColor(white: 1, alpha: 0.17), ending: NSColor(white: 1, alpha: 0.95))!
    .draw(in: NSRect(x: start, y: y - 1.25, width: end - start, height: 2.5), angle: 0)
NSColor(white: 1, alpha: 0.95).setFill()
// the plug: the half of a pill that stands out of the card, as in the logo
let plug = NSBezierPath()
plug.move(to: NSPoint(x: end + 1, y: y - 10))
plug.line(to: NSPoint(x: end + 1, y: y + 10))
plug.appendArc(from: NSPoint(x: end - 6, y: y + 10), to: NSPoint(x: end - 6, y: y), radius: 6)
plug.appendArc(from: NSPoint(x: end - 6, y: y - 10), to: NSPoint(x: end + 1, y: y - 10), radius: 6)
plug.close(); plug.fill()

// Footer.
let sub: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: secondary, .paragraphStyle: center]
("Then open Hush from Applications. Encrypted projects, shared over Tor." as NSString).draw(in: NSRect(x: 0, y: 66, width: W, height: 18), withAttributes: sub)
let tag: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium), .foregroundColor: muted,
                                          .paragraphStyle: center]
("github.com/originels/hush" as NSString).draw(in: NSRect(x: 0, y: 28, width: W, height: 16), withAttributes: tag)

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
