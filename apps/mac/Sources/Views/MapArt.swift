import AppKit
import simd

/// The drawings of the places on the cards: the land in even dots, a shape cut out of it, or a trip over it. Black and
/// white, as the page « Lieux ».

private let rad = Double.pi / 180

/// A flat drawing of the Earth around a point, where every land keeps its size (Lambert). In radians.
struct Sheet2D: Sendable {
    let lon: Double
    let lat: Double

    /// `north`: up.
    func place(_ p: SIMD2<Double>) -> SIMD2<Double> {
        let a = p.y * rad, q = lat * rad, d = (p.x - lon) * rad
        let k = sqrt(2 / max(0.02, 1 + sin(q) * sin(a) + cos(q) * cos(a) * cos(d)))
        return SIMD2(k * cos(a) * sin(d), k * (cos(q) * sin(a) - sin(q) * cos(a) * cos(d)))
    }
}

enum Ink {
    static func white(_ a: Double) -> CGColor { CGColor(srgbRed: 1, green: 1, blue: 1, alpha: a) }
    static let edge = CGColor(srgbRed: 0xF5 / 255, green: 0xF6 / 255, blue: 0xF8 / 255, alpha: 1)

    /// A black sheet whose top left is 0, 0.
    static func sheet(_ size: CGSize, _ scale: CGFloat) -> CGContext? {
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
        guard w > 0, h > 0, w < 12000, h < 12000,
              let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        g.setFillColor(.black)
        g.fill(CGRect(x: 0, y: 0, width: w, height: h))
        g.translateBy(x: 0, y: CGFloat(h))
        g.scaleBy(x: scale, y: -scale)
        return g
    }

    /// Dots at the same distance everywhere, where the clip lets them be.
    static func dots(_ r: CGRect, gap: CGFloat, radius: CGFloat, light: Double, _ g: CGContext) {
        g.setFillColor(white(light))
        var all: [CGRect] = []
        for j in Int((r.minY / gap).rounded(.up))...max(Int((r.minY / gap).rounded(.up)), Int((r.maxY / gap).rounded(.down))) {
            for i in Int((r.minX / gap).rounded(.up))...max(Int((r.minX / gap).rounded(.up)), Int((r.maxX / gap).rounded(.down))) {
                all.append(CGRect(x: CGFloat(i) * gap - radius, y: CGFloat(j) * gap - radius, width: radius * 2, height: radius * 2))
            }
        }
        for d in all { g.fillEllipse(in: d) }
    }

    /// A place, as on the page « Lieux ».
    static func point(_ p: CGPoint, _ g: CGContext, radius: CGFloat = 5) {
        g.setFillColor(.black)
        g.fillEllipse(in: CGRect(x: p.x - radius - 3, y: p.y - radius - 3, width: radius * 2 + 6, height: radius * 2 + 6))
        g.setFillColor(edge)
        g.fillEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
    }

    /// Somewhere around there: a dashed circle, and nothing at its middle.
    static func around(_ p: CGPoint, _ radius: CGFloat, _ g: CGContext) {
        let r = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
        g.saveGState()
        g.setFillColor(white(0.1))
        g.fillEllipse(in: r)
        g.setLineWidth(1.6)
        g.setStrokeColor(edge)
        g.setLineDash(phase: 0, lengths: [5, 4])
        g.strokeEllipse(in: r)
        g.restoreGState()
    }

    /// Words with black around them. `at`: the middle of their foot.
    static func words(_ text: String, at p: CGPoint, size: CGFloat, weight: NSFont.Weight, _ color: CGColor, _ g: CGContext) {
        let l = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]))
        let wide = CTLineGetTypographicBounds(l, nil, nil, nil)
        g.saveGState()
        g.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        g.setLineJoin(.round)
        for (mode, c) in [(CGTextDrawingMode.stroke, CGColor.black), (.fill, color)] {
            g.setTextDrawingMode(mode)
            g.setLineWidth(4)
            g.setStrokeColor(c)
            g.setFillColor(c)
            g.textPosition = CGPoint(x: p.x - wide / 2, y: p.y)
            CTLineDraw(l, g)
        }
        g.restoreGState()
    }

    static func width(_ text: String, size: CGFloat, weight: NSFont.Weight) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width
    }
}

/// A region, a country, a continent, a time zone: its shape alone, in dots, with a white line around it.
enum ShapeArt {
    static func draw(_ a: Area, point: SIMD2<Double>? = nil, ring: Bool = false, size: CGSize, scale: CGFloat, big: Bool) -> CGImage? {
        guard a.sight.count == 4, let g = Ink.sheet(size, scale) else { return nil }
        let land = LandShapes.shared, s = a.sight
        // the middle of what is seen, on the map where it is as wide on both sides
        let sheet = Sheet2D(lon: (s[0] + s[2]) / 2, lat: (s[1] + s[3]) / 2)
        let half = SIMD2((s[2] - s[0]) / 2, (s[3] - s[1]) / 2)
        let near = { (r: LandShapes.Ring) in
            abs(r.middle.x - sheet.lon) <= half.x + r.reach && abs(r.middle.y - sheet.lat) <= half.y + r.reach && abs(r.middle.x - sheet.lon) < 175
        }
        // how large it may be: what is lit, inside of what is looked at
        var low = SIMD2(9.0, 9.0), high = SIMD2(-9.0, -9.0)
        func holds(_ p: SIMD2<Double>) {
            let q = sheet.place(p)
            low = simd_min(low, q)
            high = simd_max(high, q)
        }
        let seen = { (p: SIMD2<Double>) in p.x >= s[0] - 0.01 && p.x <= s[2] + 0.01 && p.y >= s[1] - 0.01 && p.y <= s[3] + 0.01 }
        var lit: [String: [LandShapes.Ring]] = [:]
        for r in land.rings where near(r) { lit[r.country, default: []].append(r) }
        for c in a.countries { for r in lit[c] ?? [] { for p in r.points where seen(p) { holds(p) } } }
        // of a country that is cut, only the part that is in it
        for c in a.cuts {
            let flat = { (rings: [[SIMD2<Double>]]) -> CGPath in
                let p = CGMutablePath()
                for r in rings where r.count > 2 {
                    p.addLines(between: r.map { let q = sheet.place($0); return CGPoint(x: q.x, y: q.y) })
                    p.closeSubpath()
                }
                return p
            }
            let part = flat((lit[c.country] ?? []).map(\.points)).intersection(flat(c.rings.map { r in stride(from: 0, to: r.count - 1, by: 2).map { SIMD2(r[$0], r[$0 + 1]) } }), using: .evenOdd).boundingBoxOfPath
            guard !part.isNull, !part.isEmpty else { continue }
            low = simd_min(low, SIMD2(part.minX, part.minY))
            high = simd_max(high, SIMD2(part.maxX, part.maxY))
        }
        if low.x > high.x { for x in 0...8 { for y in [s[1], s[3]] { holds(SIMD2(s[0] + (s[2] - s[0]) * Double(x) / 8, y)) } } }
        let pad: CGFloat = big ? 64 : 12
        let k = min((size.width - 2 * pad) / max(1e-6, high.x - low.x), (size.height - 2 * pad) / max(1e-6, high.y - low.y)), mid = (low + high) / 2
        let at = { (p: SIMD2<Double>) -> CGPoint in
            let q = sheet.place(p)
            return CGPoint(x: size.width / 2 + (q.x - mid.x) * k, y: size.height / 2 - (q.y - mid.y) * k)
        }
        func path(_ rings: [[SIMD2<Double>]]) -> CGPath {
            let p = CGMutablePath()
            for r in rings where r.count > 2 {
                p.addLines(between: r.map(at))
                p.closeSubpath()
            }
            return p
        }
        var parts: [CGPath] = a.countries.compactMap { c in lit[c].map { path($0.map(\.points)) } }
        for c in a.cuts {
            let cut = path(c.rings.map { r in stride(from: 0, to: r.count - 1, by: 2).map { SIMD2(r[$0], r[$0 + 1]) } })
            parts.append(path((lit[c.country] ?? []).map(\.points)).intersection(cut, using: .evenOdd))
        }
        g.setLineJoin(.round)
        // the line first: each land then hides what of it is inside
        g.setStrokeColor(Ink.edge)
        g.setLineWidth(big ? 3 : 2)
        for p in parts { g.addPath(p); g.strokePath() }
        g.setFillColor(.black)
        for p in parts { g.addPath(p); g.fillPath(using: .evenOdd) }
        if parts.count > 1 {
            g.setStrokeColor(Ink.white(0.28))
            g.setLineWidth(big ? 0.9 : 0.6)
            for p in parts { g.addPath(p); g.strokePath() }
        }
        g.saveGState()
        let all = CGMutablePath()
        for p in parts { all.addPath(p) }
        g.addPath(all)
        g.clip(using: parts.count == 1 ? .evenOdd : .winding)
        Ink.dots(CGRect(origin: .zero, size: size), gap: big ? 8.5 : 5.4, radius: big ? 1.25 : 0.82, light: 0.62, g)
        g.restoreGState()
        if let point {
            if ring { Ink.around(at(point), big ? 34 : 17, g) } else { Ink.point(at(point), g, radius: big ? 6 : 4) }
        }
        return g.makeImage()
    }
}

/// A trip: its line over the land, seen from above, or leaning, with the flight that rises.
struct TripArt: Sendable {
    struct Stop: Sendable {
        let name: String
        let at: SIMD2<Double>
        let country: String?
    }
    let stops: [Stop]
    /// By plane: the shortest way on the globe. Otherwise the real road is not known: a dashed line.
    let air: Bool
    private let sheet: Sheet2D
    /// Where the line goes on the sheet, and how high.
    private let line: [SIMD3<Double>]
    let km: Double

    init?(_ s: Sight, air: Bool) {
        let all = (s.stops ?? []).compactMap { p in p.lat.flatMap { lat in p.lon.map { Stop(name: p.name, at: SIMD2($0, lat), country: p.country) } } }
        guard all.count > 1, all.count == s.stops?.count, let a = all.first, let b = all.last, all.contains(where: { $0.at != a.at }) else { return nil }
        stops = all
        self.air = air
        let m = Self.between(a.at, a.at == b.at ? all[all.count / 2].at : b.at, 0.5)
        sheet = Sheet2D(lon: m.x, lat: (a.at.y + b.at.y) / 2)
        var l: [SIMD3<Double>] = [], far = 0.0
        for (p, q) in zip(all, all.dropFirst()) {
            let w = Self.angle(p.at, q.at)
            far += w * 6371
            for i in 0...60 where i > 0 || l.isEmpty {
                let t = Double(i) / 60, e = sheet.place(Self.between(p.at, q.at, t))
                l.append(SIMD3(e.x, e.y, air ? sin(.pi * t) * w * 0.3 : 0))
            }
        }
        line = l
        km = far
    }

    private static func ball(_ p: SIMD2<Double>) -> SIMD3<Double> { SIMD3(cos(p.y * rad) * cos(p.x * rad), cos(p.y * rad) * sin(p.x * rad), sin(p.y * rad)) }
    private static func angle(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double { acos(min(1, max(-1, simd_dot(ball(a), ball(b))))) }
    private static func between(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ t: Double) -> SIMD2<Double> {
        let w = max(1e-9, angle(a, b)), v = ball(a) * (sin((1 - t) * w) / sin(w)) + ball(b) * (sin(t * w) / sin(w))
        return SIMD2(atan2(v.y, v.x) / rad, asin(min(1, max(-1, v.z))) / rad)
    }

    /// How one looks at it. Flat: from above, the north up.
    struct Look: Equatable, Sendable {
        var turn = 0.0
        var lean = Double.pi / 2
        static let flat = Look()
        static let leaning = Look(turn: 0.35, lean: 0.8)
    }

    /// Turns the sheet into the picture.
    struct Frame: Sendable {
        let size: CGSize
        let look: Look
        let scale: Double
        let mid: SIMD2<Double>

        func raw(_ x: Double, _ y: Double, _ z: Double) -> SIMD2<Double> {
            SIMD2(x * cos(look.turn) - y * sin(look.turn), (x * sin(look.turn) + y * cos(look.turn)) * sin(look.lean) + z * cos(look.lean))
        }
        func at(_ p: SIMD3<Double>) -> CGPoint {
            let q = raw(p.x, p.y, p.z)
            return CGPoint(x: size.width / 2 + (q.x - mid.x) * scale, y: size.height / 2 - (q.y - mid.y) * scale)
        }
    }

    func frame(_ size: CGSize, _ look: Look, big: Bool) -> Frame {
        let one = Frame(size: size, look: look, scale: 1, mid: .zero)
        var low = SIMD2(9.0, 9.0), high = SIMD2(-9.0, -9.0), reach = 0.0
        for p in line {
            let q = one.raw(p.x, p.y, p.z)
            low = simd_min(low, q)
            high = simd_max(high, q)
        }
        // the size does not change while one turns it
        let c = (low + high) / 2
        for p in line { reach = max(reach, abs(one.raw(p.x, p.y, 0).x - c.x)) }
        let wide = look == .flat ? high.x - low.x : 2 * line.map { hypot($0.x - (line[0].x + line[line.count - 1].x) / 2, $0.y - (line[0].y + line[line.count - 1].y) / 2) }.max()!
        let px = big ? size.width * 0.2 : 38, py = big ? size.height * 0.24 : 32
        let s = min((size.width - 2 * px) / max(0.004, wide), (size.height - 2 * py) / max(0.004, look == .flat ? high.y - low.y : wide * sin(look.lean)))
        return Frame(size: size, look: look, scale: s, mid: c)
    }

    /// Where the traveller is on the line, from 0 to 1.
    func along(_ f: Frame, _ t: Double) -> CGPoint {
        let n = t * Double(line.count - 1), i = min(line.count - 2, max(0, Int(n)))
        return f.at(line[i] + (line[i + 1] - line[i]) * (n - Double(i)))
    }

    func draw(_ f: Frame, scale: CGFloat, big: Bool) -> CGImage? {
        guard let g = Ink.sheet(f.size, scale) else { return nil }
        let size = f.size, lean = sin(f.look.lean), flat = f.look == .flat
        let reach = min(1.95, hypot(size.width, size.height / lean) / 2 / f.scale + hypot(f.mid.x, f.mid.y / lean))
        let ends = Set([stops.first?.country, stops.last?.country].compactMap { $0 })
        // the land around, on the sheet
        var rings: [(lit: Bool, points: [SIMD2<Double>])] = []
        for r in LandShapes.shared.rings {
            var near = 9.0, far = 0.0
            for i in stride(from: 0, to: r.points.count, by: max(1, r.points.count / 32)) {
                let a = Self.angle(SIMD2(sheet.lon, sheet.lat), r.points[i])
                near = min(near, a)
                far = max(far, a)
            }
            if near > reach * 1.35 + 0.12 || far > 2.7 { continue }
            rings.append((ends.contains(r.country), r.points.map(sheet.place)))
        }
        // where there is land: seen from above, on a small sheet
        let n = 1100
        var mask = [UInt8](repeating: 0, count: n * n)
        mask.withUnsafeMutableBytes { b in
            guard let m = CGContext(data: b.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return }
            for lit in [false, true] {
                m.setFillColor(gray: lit ? 1 : 0.47, alpha: 1)
                for r in rings where r.lit == lit {
                    // the first line of the memory is the top of the picture
                    m.addLines(between: r.points.map { CGPoint(x: ($0.x / reach + 1) / 2 * Double(n), y: ($0.y / reach + 1) / 2 * Double(n)) })
                    m.fillPath()
                }
            }
        }
        g.setLineJoin(.round)
        for lit in [false, true] {
            g.setStrokeColor(Ink.white(lit ? 0.62 : 0.2))
            g.setLineWidth(big ? 1 : 0.8)
            for r in rings where r.lit == lit {
                var last = CGPoint(x: 1e9, y: 1e9), l: [CGPoint] = []
                for p in r.points {
                    let q = f.at(SIMD3(p.x, p.y, 0))
                    if abs(q.x - last.x) + abs(q.y - last.y) < 0.8 { continue }
                    l.append(q)
                    last = q
                }
                guard l.count > 2 else { continue }
                g.addLines(between: l + [l[0]])
                g.strokePath()
            }
        }
        let gap = (big ? 8.5 : 5.4) / f.scale, m = Int((reach / gap).rounded(.up)), r = big ? 1.25 : 0.82, high = r * max(0.55, lean)
        for lit in [false, true] {
            g.setFillColor(Ink.white(lit ? 0.62 : 0.24))
            for j in -m...m {
                for i in -m...m {
                    let x = Double(i) * gap, y = Double(j) * gap, X = Int((x / reach + 1) / 2 * Double(n)), Y = n - 1 - Int((y / reach + 1) / 2 * Double(n))
                    guard X >= 0, Y >= 0, X < n, Y < n else { continue }
                    let v = mask[Y * n + X]
                    guard v > 60, (v > 180) == lit else { continue }
                    let q = f.at(SIMD3(x, y, 0))
                    guard q.x > -3, q.y > -3, q.x < size.width + 3, q.y < size.height + 3 else { continue }
                    g.fillEllipse(in: CGRect(x: q.x - r, y: q.y - high, width: r * 2, height: high * 2))
                }
            }
        }
        // the way
        func way(_ points: [CGPoint], _ color: CGColor, _ wide: CGFloat, dash: [CGFloat] = []) {
            g.setStrokeColor(color)
            g.setLineWidth(wide)
            g.setLineCap(dash.isEmpty ? .round : .butt)
            g.setLineDash(phase: 0, lengths: dash)
            g.addLines(between: points)
            g.strokePath()
            g.setLineDash(phase: 0, lengths: [])
        }
        let at = line.map(f.at)
        if air, !flat { way(line.map { f.at(SIMD3($0.x, $0.y, 0)) }, Ink.white(0.35), big ? 1.2 : 0.8, dash: [2, 4]) }
        way(at, .black, big ? 7 : 5)
        way(at, Ink.edge, big ? 2.2 : 1.6, dash: air ? [] : big ? [7, 5] : [4.5, 3.2])
        let spots = stops.map { s in let p = sheet.place(s.at); return f.at(SIMD3(p.x, p.y, 0)) }
        for (i, q) in spots.enumerated() {
            let end = i == 0 || i == spots.count - 1, r = (big ? 6.5 : 4.6) * (end ? 1 : 0.62), out = r + (big ? 3 : 2.2)
            g.setFillColor(.black)
            g.fillEllipse(in: CGRect(x: q.x - out, y: q.y - out, width: out * 2, height: out * 2))
            let circle = CGRect(x: q.x - r, y: q.y - r, width: r * 2, height: r * 2)
            if i == 0 {
                g.setStrokeColor(Ink.white(1))
                g.setLineWidth(big ? 2.4 : 1.8)
                g.strokeEllipse(in: circle)
            } else {
                g.setFillColor(Ink.white(1))
                g.fillEllipse(in: circle)
            }
        }
        for (i, q) in spots.enumerated() {
            let end = i == 0 || i == spots.count - 1, r = (big ? 6.5 : 4.6) * (end ? 1 : 0.62)
            if !end, !big { continue }
            let points: CGFloat = big ? (end ? 14 : 12) : 10.5, wide = Ink.width(stops[i].name, size: points, weight: .semibold)
            let other = spots[i == 0 ? spots.count - 1 : 0], over = end && q.y < other.y - (big ? 60 : 26)
            let x = max(wide / 2 + 8, min(size.width - wide / 2 - 8, q.x)), y = over ? q.y - r - (big ? 11 : 8) : q.y + r + points + (big ? 7 : 4)
            Ink.words(stops[i].name, at: CGPoint(x: x, y: y), size: points, weight: .semibold, end ? Ink.edge : CGColor(srgbRed: 0.66, green: 0.68, blue: 0.71, alpha: 1), g)
        }
        return g.makeImage()
    }
}
