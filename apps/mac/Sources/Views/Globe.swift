import AppKit
import simd

/// The globe of the page « Lieux », which opens into a map as one comes closer (places.js, on Windows and Linux). It only
/// draws: the land and the names come with the app (hush-core/src/vault/atlas.rs). Only the streets, if one wants them,
/// are asked of GitHub (Core/Streets.swift).

/// What the core gives. Whole numbers are in hundredths of a degree, the longitude before the latitude.
struct Atlas: Decodable, Sendable {
    let rings: [[Int32]]
    let dots: [Int32]
    let countries: [CountryName]
}

struct CountryName: Decodable, Sendable {
    let code: String
    let name: String
    let lat: Double
    let lon: Double
    /// How many degrees its largest land goes from west to east.
    let wide: Double
}

struct CityName: Decodable, Hashable, Sendable {
    let name: String
    let lat: Double
    let lon: Double
}

private let rad = Double.pi / 180

/// The land, made ready to be drawn fast: on the sphere, and on the map.
final class Land: Sendable {
    struct Point {
        let at: SIMD3<Double>
        let lon: Double
        let north: Double
        /// What leads to it is not drawn: the edge of the sheet the world was cut on, or a border its other country draws.
        let seam: Bool
    }

    struct Ring {
        let points: [Point]
        let west: Double
        let east: Double
        let middle: SIMD3<Double>
        /// How far its points go from the middle, as an angle.
        let around: Double
    }

    /// From far to near: small steps would not be seen from far.
    let levels: [[Ring]]
    let dots: [Point]
    let countries: [CountryName]

    init(_ a: Atlas) {
        let rings = a.rings.map { steps in
            var (x, y) = (Int32(0), Int32(0))
            return stride(from: 0, to: steps.count - 1, by: 2).map { i in
                x += steps[i]
                y += steps[i + 1]
                return (Double(x) / 100, Double(y) / 100)
            }
        }
        levels = [0.4, 0.2, 0.1, 0].map { step in
            // in each square, all the lines keep the same point: two countries still share their border
            var kept: [SIMD2<Int32>: SIMD2<Int32>] = [:], drawn: Set<SIMD4<Int32>> = []
            let whole = { (p: (Double, Double)) in SIMD2(Int32((p.0 * 100).rounded()), Int32((p.1 * 100).rounded())) }
            let square = { (p: SIMD2<Int32>) in SIMD2(Int32((Double(p.x) / step / 100).rounded(.down)), Int32((Double(p.y) / step / 100).rounded(.down))) }
            if step > 0 {
                for p in rings.lazy.joined().map(whole) {
                    let k = square(p), old = kept[k]
                    if old == nil || (p.x, p.y) < (old!.x, old!.y) { kept[k] = p }
                }
            }
            return rings.compactMap { all in
                let r = step == 0 ? all : all.enumerated().filter { n, p in n == 0 || n == all.count - 1 || kept[square(whole(p))] == whole(p) }.map(\.element)
                let ring = Self.ring(r) { a, b in
                    let (a, b) = (whole(a), whole(b)), first = (a.x, a.y) < (b.x, b.y)
                    return !drawn.insert(first ? SIMD4(a.x, a.y, b.x, b.y) : SIMD4(b.x, b.y, a.x, a.y)).inserted
                }
                return ring.points.count > 3 && (step == 0 || max(ring.east - ring.west, ring.around / rad) > step) ? ring : nil
            }
        }
        dots = stride(from: 0, to: a.dots.count - 1, by: 2).map { Self.point(Double(a.dots[$0]) / 100, Double(a.dots[$0 + 1]) / 100, seam: false) }
        countries = a.countries
    }

    static func point(_ lon: Double, _ lat: Double, seam: Bool) -> Point {
        let c = cos(lat * rad)
        return Point(at: SIMD3(c * cos(lon * rad), c * sin(lon * rad), sin(lat * rad)), lon: lon, north: north(lat), seam: seam)
    }

    /// The height of a latitude on the map (Mercator), in degrees.
    static func north(_ lat: Double) -> Double { log(tan(.pi / 4 + min(84.5, max(-84.5, lat)) * rad / 2)) / rad }

    private static func ring(_ all: [(Double, Double)], shared: ((Double, Double), (Double, Double)) -> Bool) -> Ring {
        var points: [Point] = [], last = (0.0, 0.0), west = 180.0, east = -180.0, sum = SIMD3<Double>()
        for (n, p) in all.enumerated() {
            let seam = n > 0 && (abs(p.0) > 179.98 && abs(last.0) > 179.98 || p.1 < -89 || last.1 < -89 || shared(last, p))
            points.append(point(p.0, p.1, seam: seam))
            sum += points[points.count - 1].at
            west = min(west, p.0)
            east = max(east, p.0)
            last = p
        }
        let middle = simd_length(sum) > 0 ? simd_normalize(sum) : SIMD3(0, 0, 1)
        let around = points.map { acos(min(1, max(-1, simd_dot($0.at, middle)))) }.max() ?? 0
        return Ring(points: points, west: west, east: east, middle: middle, around: around)
    }
}

/// Where one looks from: the point at the centre, and how close. 1 shows the whole globe.
struct Stance: Equatable {
    var lon = 8.0
    var lat = 28.0
    var near = 1.0

    static func turned(_ lon: Double) -> Double { ((lon + 540).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) - 180 }

    /// Part of the way to another one, by the shortest side of the Earth.
    func toward(_ o: Stance, _ t: Double) -> Stance {
        let k = t * t * (3 - 2 * t)
        return Stance(lon: Self.turned(lon + Self.turned(o.lon - lon) * k), lat: lat + (o.lat - lat) * k, near: near * pow(o.near / near, k))
    }
}

/// A stance in a window: turns points of the Earth into points of the screen.
struct GlobeView {
    let stance: Stance
    let size: CGSize
    let centre: CGPoint
    /// The map begins at `start`, once the edge of the globe is out of sight, and is flat at `end`.
    let start: Double
    let end: Double
    let most: Double
    let radius: Double
    /// 0 on the globe, 1 on the map; between the two, each point slides from one to the other.
    let flat: Double
    /// How many points of the screen a degree takes at the centre.
    let degree: Double
    private let turn: (a: Double, b: Double, c: Double, d: Double)
    /// The height of the centre on the map.
    let north: Double
    /// Where the streets do arrive: one can come closer there.
    private let opened: Set<Streets.Tile>

    /// How much shorter a degree is from west to east, at the centre.
    var squeeze: Double { turn.d }
    /// The usual zoom of the maps of the Web, in tiles of 512.
    var zoom: Double { log2(degree * squeeze * 360 / 512) }

    /// `top`: what the title takes over the globe.
    init(_ s: Stance, _ size: CGSize, top: CGFloat, opened: Set<Streets.Tile> = []) {
        stance = s
        self.size = size
        centre = CGPoint(x: size.width / 2, y: (top + size.height) / 2)
        let base = max(60, min(size.width * 0.44, (size.height - top) / 2 - 22))
        start = max(2.4, 1.12 * hypot(centre.x, centre.y) / base)
        end = start * 1.9
        north = Land.north(s.lat)
        self.opened = opened
        let here = Streets.Tile(z: 8, x: min(255, Int((s.lon + 180) / 360 * 256)), y: min(255, max(0, Int((180 - north) / 360 * 256))))
        most = max(end * 2, (opened.contains(here) ? Streets.most(cos(s.lat * rad)) : 320) / rad / base)
        radius = base * s.near
        degree = radius * rad
        let u = min(1, max(0, log(s.near / start) / log(end / start)))
        flat = u * u * (3 - 2 * u)
        turn = (sin(s.lon * rad), cos(s.lon * rad), sin(s.lat * rad), cos(s.lat * rad))
    }

    /// How close to be, at a latitude, for a zoom of the usual map of the Web.
    func near(_ lat: Double, zoom: Double) -> Double { pow(2, zoom) * 512 / 360 / cos(lat * rad) / rad / (radius / stance.near) }

    /// How far in front a point is, from 1 at the centre to 0 at the horizon.
    func front(_ p: SIMD3<Double>) -> Double { turn.c * p.z + turn.d * (turn.b * p.x + turn.a * p.y) }

    /// `east`: its degrees from the centre on the map. Behind the horizon, a point goes away from the centre, never back to it.
    func place(_ p: Land.Point, east: Double) -> (at: CGPoint, front: Double) {
        let q = turn.b * p.at.x + turn.a * p.at.y
        var x = turn.b * p.at.y - turn.a * p.at.x, y = turn.d * p.at.z - turn.c * q
        let front = turn.c * p.at.z + turn.d * q
        if flat > 0, front < 0 {
            let k = (1 - front) / max(0.02, hypot(x, y))
            x *= k
            y *= k
        }
        x = centre.x + x * radius
        y = centre.y - y * radius
        if flat > 0 {
            let s = degree * turn.d
            x += (centre.x + east * s - x) * flat
            y += (centre.y - (p.north - north) * s - y) * flat
        }
        return (CGPoint(x: x, y: y), front)
    }

    /// Where a point is on the screen; none on the other side of the Earth, or out of the window.
    func seen(lon: Double, lat: Double, over: Double = 0) -> CGPoint? {
        let p = place(Land.point(lon, lat, seam: false), east: Stance.turned(lon - stance.lon))
        return (flat == 1 || p.front > over) && isIn(p.at) ? p.at : nil
    }

    func isIn(_ p: CGPoint) -> Bool { p.x > -20 && p.x < size.width + 20 && p.y > -20 && p.y < size.height + 20 }

    /// The stance once the Earth was pulled this far.
    func slid(_ x: Double, _ y: Double) -> Stance {
        var s = stance
        s.lon = Stance.turned(s.lon - x / degree / (1 - flat + flat * turn.d))
        s.lat = min(78, max(-78, s.lat + y / degree))
        return s
    }

    /// Closer to this point of the screen: more and more as the map opens, as the globe turns about its middle.
    func closer(_ factor: Double, to p: CGPoint) -> Stance {
        // where there are no streets, one goes no closer, but is not sent back
        let near = min(max(most, stance.near), max(0.7, stance.near * factor)), f = near / stance.near
        let k = f > 1 ? min(1, near / start) : flat
        var s = stance
        s.near = near
        let after = GlobeView(near: near, like: self)
        s = after.slid(-(p.x - centre.x) * (f - 1) * k, -(p.y - centre.y) * (f - 1) * k)
        return s
    }

    private init(near: Double, like v: GlobeView) {
        var s = v.stance
        s.near = near
        // the title's height is found again from the centre
        self.init(s, v.size, top: v.centre.y * 2 - v.size.height, opened: v.opened)
    }

    /// What is in sight, for the names of its cities; none when it is too far for them.
    var sight: [String: [Double]]? {
        guard flat > 0.4, degree > 28 else { return nil }
        let high = size.height / 2 / degree * 1.4, wide = min(179, size.width / 2 / (degree * turn.d) * 1.4)
        return ["lat": [stance.lat - high, stance.lat + high], "lon": [Stance.turned(stance.lon - wide), Stance.turned(stance.lon + wide)]]
    }

    /// The land to fill, and the coasts and borders to draw over it, in parts: the system draws a long path slowly.
    func outlines(_ land: Land) -> (shape: CGPath, coast: [CGPath]) {
        let shape = CGMutablePath()
        var coast = [CGMutablePath()], count = 0
        let half = flat == 1 ? size.width / 2 / (degree * turn.d) : 180
        // the edge of the globe is out of sight once the map begins
        let far = (flat > 0 && abs(stance.lat) < 60 ? 76 : 90) * rad
        for r in land.levels[degree < 9 ? 0 : degree < 22 ? 1 : degree < 40 ? 2 : 3] {
            if flat < 1, acos(min(1, max(-1, front(r.middle)))) - r.around > far { continue }
            var line: [CGPoint] = []
            line.reserveCapacity(r.points.count)
            func lift() {
                if line.count > 1 {
                    if count > 100 {
                        coast.append(CGMutablePath())
                        count = 0
                    }
                    coast[coast.count - 1].addLines(between: line)
                    count += line.count
                }
                line.removeAll(keepingCapacity: true)
            }
            if flat == 0 {
                for p in r.points {
                    let q = place(p, east: 0)
                    if q.front <= 0 || p.seam { lift() }
                    if q.front > 0 { line.append(q.at) }
                }
                lift()
                continue
            }
            for off in [-360 - stance.lon, -stance.lon, 360 - stance.lon] where r.east + off >= -half && r.west + off <= half {
                var all: [CGPoint] = [], out = 0
                all.reserveCapacity(r.points.count)
                for p in r.points {
                    let east = p.lon + off, q = place(p, east: min(180, max(-180, east))).at
                    all.append(q)
                    // two points out of the same side of the window: nothing to draw between them
                    let side = (q.x < 0 ? 1 : q.x > size.width ? 2 : 0) | (q.y < 0 ? 4 : q.y > size.height ? 8 : 0)
                    if p.seam || abs(east) >= 180 || side & out != 0 { lift() }
                    line.append(q)
                    out = side
                }
                lift()
                shape.addLines(between: all)
                shape.closeSubpath()
            }
        }
        return (shape, coast)
    }
}

/// A place of the project, with the cards that are there.
struct GlobePlace: Identifiable, Equatable {
    let id: String
    let name: String
    /// Those of its cards, which its point goes by.
    let titles: [String]
    let country: String?
    let code: String?
    /// The country is known, not the city: the point is not where the card is.
    let only: Bool
    let lat: Double
    let lon: Double
    let count: Int
}

/// The places too close to be told apart are one, until one comes closer.
struct GlobeSpot {
    let at: CGPoint
    var places: [GlobePlace]
    var count: Int
    var only: Bool { places[0].only }
    var radius: CGFloat { count > 1 ? 11 : only ? 8 : 5 }

    static func all(_ places: [GlobePlace], in v: GlobeView) -> [GlobeSpot] {
        var spots: [GlobeSpot] = []
        for p in places.sorted(by: { $0.count > $1.count }) {
            guard let at = v.seen(lon: p.lon, lat: p.lat, over: 0.02) else { continue }
            if !p.only, let n = spots.firstIndex(where: { !$0.only && hypot($0.at.x - at.x, $0.at.y - at.y) < 20 }) {
                spots[n].places.append(p)
                spots[n].count += p.count
            } else {
                spots.append(GlobeSpot(at: at, places: [p], count: p.count))
            }
        }
        return spots
    }
}

/// Where something is written already, by squares of the screen: each name only looks around itself.
private struct Taken {
    private var squares: [SIMD2<Int32>: [CGRect]] = [:]

    private static func over(_ r: CGRect) -> [SIMD2<Int32>] {
        let side = { (n: CGFloat) in Int32((n / 48).rounded(.down)) }
        return (side(r.minX)...side(r.maxX)).flatMap { x in (side(r.minY)...side(r.maxY)).map { SIMD2(x, $0) } }
    }

    mutating func append(_ r: CGRect) { for s in Self.over(r) { squares[s, default: []].append(r) } }
    func isFree(_ r: CGRect) -> Bool { !Self.over(r).contains { squares[$0]?.contains { $0.intersects(r) } ?? false } }
}

/// Draws the whole, on a black window.
@MainActor
final class GlobePainter {
    private struct Words {
        let key: String
        let line: CTLine
        let wide: CGFloat
    }

    private var lines: [String: Words] = [:]
    /// The names with the dark around them, which is slow to draw: a picture of each is kept.
    private var pictures: [String: CGImage] = [:]

    private func line(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight) -> Words {
        let key = "\(size)|\(weight.rawValue)|\(text)"
        if let l = lines[key] { return l }
        if lines.count > 4000 { lines = [:] }
        let words = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true])
        let l = CTLineCreateWithAttributedString(words), made = Words(key: key, line: l, wide: CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)))
        lines[key] = made
        return made
    }

    /// `at`: its left end, at half its height. `edge`: what is around it, over the map.
    private func write(_ l: Words, at p: CGPoint, _ color: CGColor, in g: CGContext, edge: CGColor? = .black) {
        guard let edge else { return letters(l, at: p, color, in: g) }
        let room: CGFloat = 4, size = CGSize(width: ceil(l.wide) + room * 2, height: 22), scale = Streets.fineness(g)
        let key = "\(scale)|\(color.components ?? [])|\(edge.components ?? [])|\(l.key)"
        if pictures[key] == nil {
            if pictures.count > 1500 { pictures = [:] }
            guard let c = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
            c.translateBy(x: 0, y: size.height * scale)
            c.scaleBy(x: scale, y: -scale)
            c.setLineWidth(4)
            c.setLineJoin(.round)
            c.setStrokeColor(edge)
            c.setTextDrawingMode(.stroke)
            letters(l, at: CGPoint(x: room, y: size.height / 2), color, in: c)
            c.setTextDrawingMode(.fill)
            letters(l, at: CGPoint(x: room, y: size.height / 2), color, in: c)
            pictures[key] = c.makeImage()
        }
        guard let image = pictures[key] else { return }
        let flat = g.ctm.b == 0, snap = { (n: CGFloat) in flat ? (n * scale).rounded() / scale : n }
        g.saveGState()
        // an image is drawn from its foot, and on whole points of the screen, to stay sharp
        g.translateBy(x: snap(p.x - room), y: snap(p.y + size.height / 2))
        g.scaleBy(x: 1, y: -1)
        g.draw(image, in: CGRect(origin: .zero, size: size))
        g.restoreGState()
    }

    private func letters(_ l: Words, at p: CGPoint, _ color: CGColor, in g: CGContext) {
        g.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        g.setFillColor(color)
        g.textPosition = CGPoint(x: p.x, y: p.y + 4)
        CTLineDraw(l.line, g)
    }

    func draw(_ land: Land, _ places: [GlobePlace], chosen: Set<String>, cities: [CityName], in v: GlobeView, _ g: CGContext) {
        let white = { (a: Double) in CGColor(srgbRed: 1, green: 1, blue: 1, alpha: a) }
        let grey = { (n: Int) in CGColor(srgbRed: Double(n >> 16) / 255, green: Double(n >> 8 & 255) / 255, blue: Double(n & 255) / 255, alpha: 1) }
        let (shape, coast) = Streets.shared.hides(v) ? (CGMutablePath(), []) : v.outlines(land)
        if v.flat > 0 {
            // the dots of the globe go, those of the map come: at the end, once all of the land is in its place
            if !shape.isEmpty, v.flat > 0.7 {
                let world = v.degree * v.squeeze * 360
                g.saveGState()
                g.addPath(shape)
                g.clip()
                Streets.dots(CGPoint(x: v.centre.x - (v.stance.lon + 180) / 360 * world, y: v.centre.y - (180 - v.north) / 360 * world), world: world, in: CGRect(origin: .zero, size: v.size), light: pow((v.flat - 0.7) / 0.3, 2), g)
                g.restoreGState()
            }
        }
        g.setStrokeColor(white(0.2 + 0.08 * v.flat))
        g.setLineWidth(0.8)
        g.setLineJoin(.bevel)
        for part in coast {
            g.addPath(part)
            g.strokePath()
        }
        let streets = Streets.shared.draw(v, g)
        if v.flat < 1 {
            let size = min(1.5, sqrt(v.stance.near)) * 1.6
            // those of the same light together
            var lit = [[CGRect]](repeating: [], count: 8)
            for d in land.dots {
                let p = v.place(d, east: Stance.turned(d.lon - v.stance.lon))
                guard p.front > 0.03, v.isIn(p.at) else { continue }
                lit[min(7, Int(p.front * 8))].append(CGRect(x: p.at.x - size / 2, y: p.at.y - size / 2, width: size, height: size))
            }
            for (n, dots) in lit.enumerated() where !dots.isEmpty {
                g.setFillColor(white((0.1 + 0.24 * (Double(n) + 0.5) / 8) * (1 - v.flat)))
                g.fill(dots)
            }
        }
        if v.flat == 0 {
            g.setStrokeColor(white(0.5))
            g.setLineWidth(1)
            g.strokeEllipse(in: CGRect(x: v.centre.x - v.radius, y: v.centre.y - v.radius, width: v.radius * 2, height: v.radius * 2))
        }

        let spots = GlobeSpot.all(places, in: v), ink = grey(0x9AA1AC), picked = grey(0xF5F6F8)
        let isOn = { (s: GlobeSpot) in s.places.contains { chosen.contains($0.id) } }
        for s in spots {
            let color = isOn(s) ? picked : ink, r = s.radius
            let circle = { (r: CGFloat) in CGRect(x: s.at.x - r, y: s.at.y - r, width: r * 2, height: r * 2) }
            g.setFillColor(.black)
            g.fillEllipse(in: circle(r + 3))
            if s.only {
                g.setStrokeColor(color)
                g.setLineWidth(1.6)
                g.setLineDash(phase: 0, lengths: [3, 3])
                g.strokeEllipse(in: circle(r))
                g.setLineDash(phase: 0, lengths: [])
            } else {
                g.setFillColor(color)
                g.fillEllipse(in: circle(r))
            }
            if s.count > 1 {
                let n = line(s.count.formatted(.number.locale(appLocale)), 11, .semibold)
                write(n, at: CGPoint(x: s.at.x - n.wide / 2, y: s.at.y), s.only ? color : .black, in: g, edge: nil)
            }
        }

        // a name is written only where nothing is under it
        var taken = Taken()
        for s in spots { taken.append(CGRect(x: s.at.x - s.radius - 1, y: s.at.y - s.radius - 1, width: s.radius * 2 + 2, height: s.radius * 2 + 2)) }
        func free(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> Bool { taken.isFree(CGRect(x: x, y: y - 7, width: w, height: 14)) }
        func put(_ l: Words, _ p: CGPoint, _ color: CGColor) {
            taken.append(CGRect(x: p.x - 4, y: p.y - 9, width: l.wide + 8, height: 18))
            write(l, at: p, color, in: g)
        }
        for s in spots.sorted(by: { (isOn($0) ? 1 : 0, $0.count) > (isOn($1) ? 1 : 0, $1.count) }) {
            let name = s.places[0].titles.first ?? s.places[0].name, more = s.places.reduce(0) { $0 + max($1.titles.count, 1) } - 1, r = s.radius + 7
            let l = line((name.count > 34 ? name.prefix(33) + "…" : name) + (more > 0 ? " +\(more.formatted(.number.locale(appLocale)))" : ""), 11.5, .medium)
            let around = [CGPoint(x: s.at.x + r, y: s.at.y), CGPoint(x: s.at.x - l.wide - r, y: s.at.y), CGPoint(x: s.at.x - l.wide / 2, y: s.at.y + r + 6), CGPoint(x: s.at.x - l.wide / 2, y: s.at.y - r - 6)]
            if let p = around.first(where: { free($0.x, $0.y, l.wide) }) { put(l, p, isOn(s) ? ink : grey(0xC9CCD2)) }
        }
        guard v.flat > 0.4 else { return }
        g.setAlpha((v.flat - 0.4) / 0.6)
        func name(_ cities: ArraySlice<CityName>) {
            for c in cities where v.degree > 28 {
                guard let p = v.seen(lon: c.lon, lat: c.lat) else { continue }
                let l = line(c.name, 11, .regular)
                guard free(p.x - 3, p.y, l.wide + 12) else { continue }
                g.setFillColor(grey(0x8E939C))
                g.fill(CGRect(x: p.x - 1.5, y: p.y - 1.5, width: 3, height: 3))
                put(l, CGPoint(x: p.x + 7, y: p.y), grey(0xA5A9B1))
            }
        }
        // the largest cities, then the countries, then the others where there is room
        name(cities.prefix(12))
        if !streets.isEmpty {
            var known = Set(cities.map { $0.name.lowercased() } + places.flatMap(\.titles).map { $0.lowercased() })
            func districts(small: Bool) {
                for (p, f) in streets {
                    for n in p.places where (n.kind == .hamlet) == small && !known.contains(n.name.lowercased()) {
                        let at = CGPoint(x: f.minX + n.x * f.width / 4096, y: f.minY + n.y * f.height / 4096)
                        guard CGRect(origin: .zero, size: v.size).contains(at) else { continue }
                        let l = line(n.name, 11, .medium)
                        guard free(at.x - l.wide / 2, at.y, l.wide) else { continue }
                        known.insert(n.name.lowercased())
                        put(l, CGPoint(x: at.x - l.wide / 2, y: at.y), grey(small ? 0x7F848D : 0xA5A9B1))
                    }
                }
            }
            if v.zoom > 9.5 { districts(small: false) }
            if v.zoom > 13 { districts(small: true) }
            var near: [String: [CGPoint]] = [:]
            for (p, f) in streets {
                let by = f.width / 4096
                // those too short for any name are left at once
                for n in p.labels where n.long * by >= 30 && n.kind.look.from <= v.zoom {
                    let at = CGPoint(x: f.minX + n.x * by, y: f.minY + n.y * by)
                    guard CGRect(origin: .zero, size: v.size).contains(at) else { continue }
                    let l = line(n.name, 10.5, .regular)
                    guard n.long * by >= l.wide + 8, !(near[n.name] ?? []).contains(where: { hypot($0.x - at.x, $0.y - at.y) < 260 }) else { continue }
                    let steps = max(1, Int((l.wide / 12).rounded(.up)))
                    let along = (0...steps).map { k -> CGPoint in
                        let d = (Double(k) / Double(steps) - 0.5) * l.wide
                        return CGPoint(x: at.x + d * cos(n.angle), y: at.y + d * sin(n.angle))
                    }
                    guard along.allSatisfy({ free($0.x - 5, $0.y, 10) }) else { continue }
                    for p in along { taken.append(CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)) }
                    near[n.name, default: []].append(at)
                    g.saveGState()
                    g.translateBy(x: at.x, y: at.y)
                    g.rotate(by: n.angle)
                    write(l, at: CGPoint(x: -l.wide / 2, y: -0.5), grey(n.kind == .river ? 0x6B7078 : 0x8E939C), in: g, edge: .black)
                    g.restoreGState()
                }
            }
        }
        if v.degree < 160 {
            let bare = Set(places.filter(\.only).compactMap(\.code))
            for c in land.countries where !bare.contains(c.code) {
                guard let p = v.seen(lon: c.lon, lat: c.lat) else { continue }
                let l = line(c.name, 11, .medium)
                if c.wide * v.degree * cos(v.stance.lat * rad) > l.wide * 1.1, free(p.x - l.wide / 2, p.y, l.wide) { put(l, CGPoint(x: p.x - l.wide / 2, y: p.y), grey(0x8E939C)) }
            }
        }
        name(cities.dropFirst(12))
        g.setAlpha(1)
    }
}
