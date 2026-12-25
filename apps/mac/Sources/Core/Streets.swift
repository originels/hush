import AppKit

/// The streets under the places, from the project's GitHub (streets.js, on Windows and Linux; core/crates/hush-streets).
/// Once the person said yes, the pieces in sight are asked for as one comes closer, and forgotten when one leaves.
/// Without a connection, the map stops at the cities.
@MainActor final class Streets: ObservableObject {
    static let shared = Streets()

    /// A tile of the usual map of the Web.
    struct Tile: Hashable, Sendable {
        let z: Int
        let x: Int
        let y: Int
    }

    /// Whether this copy knows where the streets are.
    let possible = (try? ask(["op": "ready"])).map { $0 == Data("true".utf8) } ?? false
    /// None: not asked yet.
    @Published private(set) var said = UserDefaults.standard.object(forKey: "streets") as? Bool
    /// Where there are streets, once asked: tiles of zoom 8.
    @Published private(set) var zones: Set<Tile>?
    /// The zones whose streets do arrive: one goes past the cities there.
    @Published private(set) var opened: Set<Tile> = []
    /// Goes up when there is something new to draw.
    @Published private(set) var arrived = 0

    private var pieces: [Tile: StreetPiece] = [:]
    /// When each piece was last drawn: the oldest are forgotten first.
    private var used: [Tile: Int] = [:]
    private var turn = 0
    /// The pieces in sight as they were last drawn: moving the map does not draw them again.
    private var pictures: [Tile: (image: CGImage, wide: CGFloat)] = [:]
    /// Where the view last rested, and whether what is seen is only stretched since.
    private var calm: Stance?
    private var stretched = false
    private var waiting: Set<Tile> = []
    private var asking = false
    private var failed: Date?

    nonisolated static let levels = [8, 10, 12, 14]
    private static let kept = 160
    private static let again = 20.0

    var on: Bool { possible && said == true }

    func choose(_ yes: Bool) {
        said = yes
        UserDefaults.standard.set(yes, forKey: "streets")
        if !yes { forget() }
    }

    /// Whether to ask, now that one is close enough to want them.
    func isOffered(_ v: GlobeView) -> Bool { possible && said == nil && v.degree > 250 }

    /// Nothing of what was looked at stays.
    func forget() {
        guard zones != nil || !pieces.isEmpty else { return }
        zones = nil
        opened = []
        pieces = [:]
        used = [:]
        pictures = [:]
        failed = nil
        Task.detached { _ = try? Self.ask(["op": "forget"]) }
    }

    /// Whether one is among streets that are no longer there: turned off, or without a connection.
    func isLost(_ v: GlobeView) -> Bool {
        if on && failed == nil || v.degree <= 321 { return false }
        return !Self.levels.contains { z in
            let s = Sight(v, z)
            return pieces[s.tile(Int(s.middle.x.rounded(.down)), Int(s.middle.y.rounded(.down)))] != nil
        }
    }

    private func fails() {
        failed = .now
        opened = []
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.again + 0.05) { self.arrived += 1 }
    }

    /// Once the view rests: what was stretched is drawn as it should be, and what is missing is asked for, the nearest to
    /// the centre first.
    func look(_ v: GlobeView) {
        calm = v.stance
        if stretched { arrived += 1 }
        guard on, v.degree >= 160, failed.map({ -$0.timeIntervalSinceNow > Self.again }) ?? true else { return }
        guard let zones else {
            guard !asking else { return }
            asking = true
            Task {
                let list = await Self.later { try JSONDecoder().decode([[Int]].self, from: Self.ask(["op": "zones"])) }
                asking = false
                guard on else { return }
                if let list { self.zones = Set(list.map { Tile(z: 8, x: $0[0], y: $0[1]) }) } else { fails() }
            }
            return
        }
        // a little before the streets, the first piece of the zone at the centre: it says whether one can go on
        let near = Self.level(v.zoom), z = near ?? Self.levels[0], s = Sight(v, z)
        let x = Int(s.middle.x.rounded(.down)), y = min(max(Int(s.middle.y.rounded(.down)), 0), (1 << z) - 1)
        var rows: [[Tile]] = []
        for y in near == nil ? y...y : s.rows {
            var row: [Tile] = []
            for x in near == nil ? x...x : s.columns {
                let t = s.tile(x, y), missing = pieces[t] == nil && !waiting.contains(t) && zones.contains(Tile(z: 8, x: t.x >> (z - 8), y: t.y >> (z - 8)))
                if !missing || row.last.map({ $0.x != t.x - 1 }) ?? false {
                    if !row.isEmpty { rows.append(row) }
                    row = []
                }
                if missing { row.append(t) }
            }
            if !row.isEmpty { rows.append(row) }
        }
        let middle = s.middle.y - 0.5
        for row in rows.sorted(by: { abs(Double($0[0].y) - middle) < abs(Double($1[0].y) - middle) }) {
            guard waiting.count <= 40 else { break }
            waiting.formUnion(row)
            let ask = ["op": "row", "z": z, "y": row[0].y, "west": row[0].x, "east": row[row.count - 1].x] as [String: any Sendable]
            Task {
                let list = await Self.later { try JSONDecoder().decode([StreetPiece?].self, from: Self.ask(ask)) }
                waiting.subtract(row)
                guard on, self.zones != nil else { return }
                if let list {
                    failed = nil
                    for (t, p) in zip(row, list) {
                        pieces[t] = p ?? .bare
                        used[t] = turn
                    }
                    opened.formUnion(row.map { Tile(z: 8, x: $0.x >> (z - 8), y: $0.y >> (z - 8)) })
                } else {
                    fails()
                }
                arrived += 1
            }
        }
    }

    /// Off the main thread: it waits on the network.
    private nonisolated static func later<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async -> T? {
        await withCheckedContinuation { done in DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: try? work()) } }
    }

    /// See `hush_streets` in hush-ffi.
    private nonisolated static func ask(_ what: [String: any Sendable]) throws -> Data {
        try HushCore.streets(String(decoding: JSONSerialization.data(withJSONObject: what), as: UTF8.self))
    }

    // MARK: Drawing

    /// The level of the pieces to draw at a zoom. None: it is too far for streets.
    nonisolated static func level(_ zoom: Double) -> Int? { zoom < 7.5 ? nil : levels[min(3, Int((zoom - 7.5) / 2))] }

    /// How many points of the screen a degree may take where there are streets.
    nonisolated static func most(_ squeeze: Double) -> Double { 131_072 * 512 / 360 / squeeze }

    /// The tiles in sight at a level.
    struct Sight {
        let z: Int
        /// The side of one, on the screen.
        let size: Double
        /// The centre of the view, in tiles.
        let middle: CGPoint
        let columns: ClosedRange<Int>
        let rows: ClosedRange<Int>
        private let v: GlobeView

        init(_ v: GlobeView, _ z: Int) {
            let n = Double(1 << z)
            self.v = v
            self.z = z
            size = v.degree * v.squeeze * 360 / n
            middle = CGPoint(x: (v.stance.lon + 180) / 360 * n, y: (180 - v.north) / 360 * n)
            let west = Int((middle.x - v.centre.x / size).rounded(.down)), top = max(0, Int((middle.y - v.centre.y / size).rounded(.down)))
            columns = west...max(west, Int((middle.x + (v.size.width - v.centre.x) / size).rounded(.down)))
            rows = top...max(top, min((1 << z) - 1, Int((middle.y + (v.size.height - v.centre.y) / size).rounded(.down))))
        }

        func tile(_ x: Int, _ y: Int) -> Tile { Tile(z: z, x: ((x % (1 << z)) + (1 << z)) % (1 << z), y: y) }

        /// On whole points, so that nothing is seen between two tiles.
        func frame(_ x: Int, _ y: Int) -> CGRect {
            let left = (v.centre.x + (Double(x) - middle.x) * size).rounded(), right = (v.centre.x + (Double(x) + 1 - middle.x) * size).rounded()
            let top = (v.centre.y + (Double(y) - middle.y) * size).rounded(), low = (v.centre.y + (Double(y) + 1 - middle.y) * size).rounded()
            return CGRect(x: left, y: top, width: right - left, height: low - top)
        }
    }

    /// Whether the pieces hide all of the land: it is not drawn then.
    func hides(_ v: GlobeView) -> Bool {
        guard on, v.flat == 1, let z = Self.level(v.zoom) else { return false }
        let s = Sight(v, z)
        return s.rows.allSatisfy { y in s.columns.allSatisfy { x in pieces[s.tile(x, y)].map { !$0.isBare } ?? false } }
    }

    /// Draws them over the land, and gives the pieces whose names can be written, with where they are.
    func draw(_ v: GlobeView, _ g: CGContext) -> [(piece: StreetPiece, frame: CGRect)] {
        guard on, zones != nil, v.flat == 1, let z = Self.level(v.zoom) else { return [] }
        let now = Sight(v, z), whole = now.rows.allSatisfy { y in now.columns.allSatisfy { pieces[now.tile($0, y)] != nil } }
        var shown: [(StreetPiece, CGRect)] = []
        turn += 1
        stretched = false
        let scale = Self.fineness(g), moves = calm != v.stance
        var seen: Set<Tile> = []
        // what is not there yet is seen from farther
        for l in whole ? [z] : Self.levels.filter({ $0 <= z }) {
            let s = l == z ? now : Sight(v, l)
            for y in s.rows {
                for x in s.columns {
                    let t = s.tile(x, y)
                    guard let p = pieces[t], !p.isBare else { continue }
                    used[t] = turn
                    let f = s.frame(x, y)
                    seen.insert(t)
                    show(p, t, f, v.zoom, scale, moves: moves, g)
                    if l == z { shown.append((p, f)) }
                }
            }
        }
        for t in pictures.keys where !seen.contains(t) { pictures[t] = nil }
        if pieces.count > Self.kept {
            for t in pieces.keys.sorted(by: { used[$0] ?? 0 < used[$1] ?? 0 }).prefix(pieces.count - Self.kept) {
                pieces[t] = nil
                used[t] = nil
            }
        }
        return shown
    }

    /// How many points of the screen there are in one of the window. A view drawn in a layer does not say it.
    static func fineness(_ g: CGContext) -> CGFloat {
        max(hypot(g.ctm.a, g.ctm.b), NSApp?.keyWindow?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
    }

    private func show(_ p: StreetPiece, _ t: Tile, _ f: CGRect, _ zoom: Double, _ scale: CGFloat, moves: Bool, _ g: CGContext) {
        let old = pictures[t], by = old.map { f.width / $0.wide } ?? 0
        if let old, abs(f.width - old.wide) <= 1 || moves && by > 0.6 && by < 1.7 {
            stretched = stretched || abs(f.width - old.wide) > 1
            g.saveGState()
            g.interpolationQuality = .low
            // an image is drawn from its foot
            g.translateBy(x: f.minX, y: f.maxY)
            g.scaleBy(x: 1, y: -1)
            g.draw(old.image, in: CGRect(origin: .zero, size: f.size))
            g.restoreGState()
            return
        }
        let wide = Int(f.width * scale), high = Int(f.height * scale)
        // so large that little of it is in sight
        guard f.width < 1100, wide > 0, high > 0, let c = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            pictures[t] = nil
            return p.draw(f, zoom: zoom, g)
        }
        c.translateBy(x: 0, y: CGFloat(high))
        c.scaleBy(x: scale, y: -scale)
        p.draw(CGRect(origin: .zero, size: f.size), zoom: zoom, c)
        guard let image = c.makeImage() else { return p.draw(f, zoom: zoom, g) }
        pictures[t] = (image, f.width)
        show(p, t, f, zoom, scale, moves: false, g)
    }
}

/// A piece of the map, made ready to be drawn. Its points are in 4096ths of its side.
struct StreetPiece: Decodable, @unchecked Sendable {
    /// As in piece.rs.
    enum Kind: Int, Decodable {
        case water, green, border, river, path, rail, minor, medium, major, highway, village, hamlet

        /// Its colour, how wide it is at zoom 14, and the zoom it is first seen at.
        var look: (color: CGColor, wide: Double, from: Double) {
            switch self {
            case .water, .green: (Self.grey(0x191B20), 0, 0)
            case .border: (Self.grey(0x5B5F68), 1.4, 0)
            case .river: (Self.grey(0), 1.6, 10)
            case .path: (Self.grey(0x24262B), 0.9, 14.2)
            case .rail: (Self.grey(0x2C2F36), 1, 11.5)
            case .minor: (Self.grey(0x2A2D33), 1.9, 11.5)
            case .medium: (Self.grey(0x363A42), 2.8, 9.5)
            case .major: (Self.grey(0x454952), 3.6, 7)
            case .highway: (Self.grey(0x5F646E), 4.6, 7)
            case .village, .hamlet: (Self.grey(0), 0, 0)
            }
        }

        static func grey(_ n: Int) -> CGColor { CGColor(srgbRed: Double(n >> 16) / 255, green: Double(n >> 8 & 255) / 255, blue: Double(n & 255) / 255, alpha: 1) }
    }

    /// The name of a street, at the middle of its longest straight part.
    struct Label: Decodable {
        let kind: Kind
        let name: String
        let x: Double
        let y: Double
        let angle: Double
        let long: Double
    }

    struct Place: Decodable {
        let kind: Kind
        let name: String
        let x: Double
        let y: Double
    }

    /// By kind, in the order they are drawn; in parts, as the system draws a long path slowly.
    private(set) var paths: [(kind: Kind, parts: [CGPath])] = []
    private(set) var labels: [Label] = []
    private(set) var places: [Place] = []

    /// Where there are no streets: the land is seen.
    static let bare: StreetPiece = {
        var p = StreetPiece()
        p.isBare = true
        return p
    }()
    private(set) var isBare = false

    private init() {}

    private enum Key: CodingKey { case lines, labels, places }

    private struct Lines: Decodable {
        let kind: Kind
        let all: [[Int32]]

        init(from d: Decoder) throws {
            var c = try d.unkeyedContainer()
            kind = try c.decode(Kind.self)
            all = try c.decode([[Int32]].self)
        }
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        labels = try c.decode([Label].self, forKey: .labels)
        places = try c.decode([Place].self, forKey: .places)
        paths = try c.decode([Lines].self, forKey: .lines).map { l in
            var parts = [CGMutablePath()], count = 0
            for steps in l.all {
                var (x, y) = (Int32(0), Int32(0))
                let line = stride(from: 0, to: steps.count - 1, by: 2).map { i in
                    x &+= steps[i]
                    y &+= steps[i + 1]
                    return CGPoint(x: Double(x), y: Double(y))
                }
                // an area may be the hole of another: they stay together
                if l.kind.rawValue > Kind.green.rawValue, count > 100 {
                    parts.append(CGMutablePath())
                    count = 0
                }
                parts[parts.count - 1].addLines(between: line)
                if l.kind.rawValue <= Kind.green.rawValue { parts[parts.count - 1].closeSubpath() }
                count += line.count
            }
            return (l.kind, parts)
        }
    }

    fileprivate func draw(_ f: CGRect, zoom: Double, _ g: CGContext) {
        let by = f.width / 4096
        g.saveGState()
        g.clip(to: f)
        g.setFillColor(Kind.grey(0x141519))
        g.fill(f)
        g.translateBy(x: f.minX, y: f.minY)
        g.scaleBy(x: by, y: f.height / 4096)
        g.setLineJoin(.bevel)
        for (kind, parts) in paths {
            let look = kind.look
            if kind == .water || kind == .green {
                // the shore first: where two waters meet, the one covers the line of the other
                if kind == .water {
                    g.addPath(parts[0])
                    g.setStrokeColor(Kind.grey(0x3A3D44))
                    g.setLineWidth(1.6 / by)
                    g.strokePath()
                }
                g.addPath(parts[0])
                g.setFillColor(kind == .water ? .black : look.color)
                g.fillPath()
                continue
            }
            guard zoom >= look.from else { continue }
            g.setStrokeColor(look.color)
            g.setLineWidth(max(0.6, look.wide * pow(1.55, zoom - 14)) / by)
            for p in parts {
                g.addPath(p)
                g.strokePath()
            }
        }
        g.restoreGState()
    }
}

extension HushCore {
    static func streets(_ request: String) throws -> Data { try take(hush_streets(request)) }
}
