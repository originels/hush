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
let text = hex(0xF5F6F8), secondary = hex(0x8E939C), muted = hex(0x6B7079), accent = hex(0x4C9BFF)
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
    func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
        NSRect(x: o.x + x * s / 100, y: o.y + (100 - y - h) * s / 100, width: w * s / 100, height: h * s / 100)
    }
    NSColor.white.setFill()
    for x in [16, 70] as [CGFloat] { NSBezierPath(roundedRect: r(x, 8, 14, 84), xRadius: 7 * s / 100, yRadius: 7 * s / 100).fill() }
    accent.setFill()
    NSBezierPath(rect: r(30, 47, 40, 6)).fill()
    for x in [30, 70] as [CGFloat] { NSBezierPath(ovalIn: r(x - 10, 40, 20, 20)).fill() }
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
("Glisse Hush dans Applications" as NSString).draw(in: NSRect(x: 0, y: H - 100, width: W, height: 34), withAttributes: title)

// The arrow between the two icons is a link of the graph: it starts at a blue point,
// curves over in dots and ends in an arrowhead.
let y = H - 215
let a = NSBezierPath()
a.move(to: NSPoint(x: 262, y: y + 10))
a.curve(to: NSPoint(x: 376, y: y + 6), controlPoint1: NSPoint(x: 292, y: y + 48), controlPoint2: NSPoint(x: 346, y: y + 46))
a.lineWidth = 3; a.lineCapStyle = .round
a.setLineDash([0.5, 9], count: 2, phase: 0)
accent.setStroke(); a.stroke()
accent.setFill(); NSBezierPath(ovalIn: NSRect(x: 256, y: y + 4, width: 12, height: 12)).fill()
let head = NSBezierPath()
head.move(to: NSPoint(x: 374, y: y + 21)); head.line(to: NSPoint(x: 379, y: y + 4)); head.line(to: NSPoint(x: 362, y: y + 5))
head.lineWidth = 3; head.lineCapStyle = .round; head.lineJoinStyle = .round; head.stroke()

// Footer.
let sub: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: secondary, .paragraphStyle: center]
("Puis ouvre Hush depuis le dossier Applications." as NSString).draw(in: NSRect(x: 0, y: 66, width: W, height: 18), withAttributes: sub)
let tag: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium), .foregroundColor: muted,
                                          .paragraphStyle: center]
("enquêtes chiffrées · versionnées · partagées par Tor" as NSString).draw(in: NSRect(x: 0, y: 28, width: W, height: 16), withAttributes: tag)

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
