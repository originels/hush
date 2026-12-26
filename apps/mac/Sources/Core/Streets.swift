import AppKit

/// The streets under the places, from the project's GitHub (streets.js, on Windows and Linux; core/crates/hush-streets).
/// Once the person said yes, the pieces in sight are asked for as one comes closer, and forgotten when one leaves.
/// Without a connection, the map stops at the cities. From near, the buildings come too, from files of their own: seen
/// from above, or standing. The ground stays as it is then, and only what is above it is drawn higher: every point is
/// still where it was.
@MainActor final class Streets: ObservableObject {
    static let shared = Streets()

    /// A tile of the usual map of the Web.
    struct Tile: Hashable, Sendable {
        let z: Int
        let x: Int
        let y: Int
        /// Of buildings, and not of streets.
        var built = false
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

    /// The streets that were looked for.
    @Published private(set) var found: [Wanted: Found] = [:]
    /// Those that come after the ones being looked for.
    private var queue: [Wanted] = []
    /// When one could not be asked for.
    private var missed: [Wanted: Date] = [:]

    /// Whether the buildings stand.
    @Published var standing = UserDefaults.standard.bool(forKey: "standing") {
        didSet { UserDefaults.standard.set(standing, forKey: "standing") }
    }

    /// The large view of a card has its own way to show the buildings, whatever the page « Lieux » does.
    @Published var over: Bool?
    private var stand: Bool { over ?? standing }

    private var pieces: [Tile: StreetPiece] = [:]
    private var houses: [Tile: BuiltPiece] = [:]
    /// When each piece was last drawn: the oldest are forgotten first.
    private var used: [Tile: Int] = [:]
    private var turn = 0
    /// The pieces in sight as they were last drawn: moving the map does not draw them again.
    private var pictures: [Tile: (image: CGImage, wide: CGFloat)] = [:]
    /// The buildings in sight as they were last drawn, and as they are being drawn. That is slow: it is done aside.
    private var sheets: [Tile: Sheet] = [:]
    private var next: [Tile: Sheet] = [:]
    private static let aside = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 3
        q.qualityOfService = .userInitiated
        return q
    }()
    /// Where the view last rested, and whether what is seen is only stretched since.
    private var calm: Stance?
    private var stretched = false
    private var waiting: Set<Tile> = []
    private var asking = false
    private var failed: Date?
    private var noHouses: Date?

    nonisolated static let levels = [8, 10, 12, 14]
    private static let kept = 160
    private static let again = 20.0
    nonisolated static let built = 14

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
        guard zones != nil || !pieces.isEmpty || !found.isEmpty else { return }
        found = [:]
        missed = [:]
        queue = []
        zones = nil
        opened = []
        pieces = [:]
        houses = [:]
        used = [:]
        pictures = [:]
        sheets = [:]
        next = [:]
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
        func gather(_ s: Sight, _ columns: ClosedRange<Int>, _ lines: ClosedRange<Int>, built: Bool) {
            let z = s.z
            for y in lines {
                var row: [Tile] = []
                for x in columns {
                    var t = s.tile(x, y)
                    t.built = built
                    let missing = (built ? houses[t] == nil : pieces[t] == nil) && !waiting.contains(t) && zones.contains(Tile(z: 8, x: t.x >> (z - 8), y: t.y >> (z - 8)))
                    if !missing || row.last.map({ $0.x != t.x - 1 }) ?? false {
                        if !row.isEmpty { rows.append(row) }
                        row = []
                    }
                    if missing { row.append(t) }
                }
                if !row.isEmpty { rows.append(row) }
            }
        }
        gather(s, near == nil ? x...x : s.columns, near == nil ? y...y : s.rows, built: false)
        if hasHouses(v), noHouses.map({ -$0.timeIntervalSinceNow > Self.again }) ?? true {
            let s = Sight(v, Self.built)
            gather(s, s.columns, s.rows(below: above(v)), built: true)
        }
        let middle = s.middle.y - 0.5, far = { (r: [Tile]) in abs(Double(r[0].y) - middle) + (r[0].built ? 1 : 0) }
        for row in rows.sorted(by: { far($0) < far($1) }) {
            guard waiting.count <= 40 else { break }
            waiting.formUnion(row)
            let z = row[0].z, built = row[0].built
            let ask = ["op": built ? "buildings" : "row", "z": z, "y": row[0].y, "west": row[0].x, "east": row[row.count - 1].x] as [String: any Sendable]
            if built {
                Task {
                    let list = await Self.later { try JSONDecoder().decode([BuiltPiece?].self, from: Self.ask(ask)) }
                    waiting.subtract(row)
                    guard on, self.zones != nil else { return }
                    if let list {
                        for (t, p) in zip(row, list) {
                            houses[t] = p ?? BuiltPiece()
                            used[t] = turn
                        }
                    } else {
                        noHouses = .now
                    }
                    arrived += 1
                }
                continue
            }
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

    // MARK: The street of an address

    /// A street to look for, and the middle of its city.
    struct Wanted: Hashable, Sendable {
        let street: String
        /// All that was written, and the name of the city: a list of doors has many streets of the same name.
        let value: String
        let city: String
        let lat: Double
        let lon: Double
        let km: Double
    }
    enum Found: Equatable, Sendable {
        case at(lat: Double, lon: Double, name: String)
        case many, none, looking
    }
    private struct Answer: Decodable {
        struct At: Decodable {
            let lat: Double
            let lon: Double
            let name: String
            let number: String?
        }
        let at: At
    }

    /// Looks for them in the names of the pieces around their city: what was written stays here.
    func find(_ all: [Wanted]) {
        guard on else { return }
        for w in all where found[w] == nil && missed[w].map({ -$0.timeIntervalSinceNow > Self.again }) ?? true {
            guard found.values.count(where: { $0 == .looking }) < 4 else { return queue = all }
            found[w] = .looking
            Task {
                let r = await Self.later { () throws -> Found in
                    let d = try Self.ask(["op": "find", "street": w.street, "value": w.value, "city": w.city, "lat": w.lat, "lon": w.lon, "km": w.km])
                    if let a = try? JSONDecoder().decode(Answer.self, from: d).at {
                        // as it was written when the number is with it, and the street alone when that number is not known
                        let whole = a.number.map { w.street.contains($0) ? w.street : "\($0) \(a.name)" }
                        return .at(lat: a.lat, lon: a.lon, name: whole ?? a.name)
                    }
                    return d == Data("\"many\"".utf8) ? .many : .none
                }
                // the page was left, or the streets turned off
                guard found[w] == .looking else { return }
                found[w] = r
                if r == nil { missed[w] = .now }
                if case .at(let lat, let lon, _)? = r {
                    // they do arrive there: one can go close to it
                    let y = (1 - asinh(tan(lat * .pi / 180)) / .pi) / 2
                    opened.insert(Tile(z: 8, x: Int((lon + 180) / 360 * 256), y: Int(y * 256)))
                }
                arrived += 1
                find(queue)
            }
        }
        queue = []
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

        /// Also those just below: something of this height, in points, may reach the view from there.
        func rows(below high: Double) -> ClosedRange<Int> {
            rows.lowerBound...max(rows.lowerBound, min((1 << z) - 1, Int((middle.y + (v.size.height - v.centre.y + high) / size).rounded(.down))))
        }

        func tile(_ x: Int, _ y: Int) -> Tile { Tile(z: z, x: ((x % (1 << z)) + (1 << z)) % (1 << z), y: y) }

        /// On whole points, so that nothing is seen between two tiles.
        func frame(_ x: Int, _ y: Int) -> CGRect {
            let left = (v.centre.x + (Double(x) - middle.x) * size).rounded(), right = (v.centre.x + (Double(x) + 1 - middle.x) * size).rounded()
            let top = (v.centre.y + (Double(y) - middle.y) * size).rounded(), low = (v.centre.y + (Double(y) + 1 - middle.y) * size).rounded()
            return CGRect(x: left, y: top, width: right - left, height: low - top)
        }
    }

    /// Whether one is close enough to see them.
    func hasHouses(_ v: GlobeView) -> Bool { on && zones != nil && v.flat == 1 && v.zoom >= Double(Self.built) }
    /// The points of the screen in a metre of height, there: a little less than on the ground. 0: seen from above.
    private func metre(_ v: GlobeView) -> Double { stand ? v.degree * 360 / 40_075_017 * 0.8 : 0 }
    /// How far above its place the top of a high building is.
    private func above(_ v: GlobeView) -> Double { 100 * metre(v) }

    /// Whether all that is seen there did arrive.
    func has(_ v: GlobeView) -> Bool {
        guard on, let zones, let z = Self.level(v.zoom) else { return false }
        func whole(_ s: Sight, _ rows: ClosedRange<Int>, built: Bool) -> Bool {
            rows.allSatisfy { y in s.columns.allSatisfy { x in
                var t = s.tile(x, y)
                t.built = built
                return !zones.contains(Tile(z: 8, x: t.x >> (s.z - 8), y: t.y >> (s.z - 8))) || (built ? houses[t] != nil : pieces[t] != nil)
            } }
        }
        let s = Sight(v, z)
        guard whole(s, s.rows, built: false) else { return false }
        guard hasHouses(v), noHouses == nil else { return true }
        let b = Sight(v, Self.built)
        return whole(b, b.rows(below: above(v)), built: true)
    }

    /// Whether there are streets at a point, once the list of them is there.
    func reaches(lat: Double, lon: Double) -> Bool {
        guard let zones else { return on }
        let y = (1 - asinh(tan(lat * .pi / 180)) / .pi) / 2
        return zones.contains(Tile(z: 8, x: Int((lon + 180) / 360 * 256), y: Int(y * 256)))
    }

    /// The pieces in sight, as they are, with where they go on the screen: for the squares of the cards.
    func parts(_ v: GlobeView) -> [(piece: StreetPiece, built: BuiltPiece?, frame: CGRect)] {
        guard let z = Self.level(v.zoom) else { return [] }
        let s = Sight(v, z)
        return s.rows.flatMap { y in s.columns.compactMap { x in
            let t = s.tile(x, y)
            guard let p = pieces[t] else { return nil }
            used[t] = turn
            var b = t
            b.built = true
            return (p, z == Self.built ? houses[b] : nil, s.frame(x, y))
        } }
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
                    show(p, t, f, v, scale, moves: moves, g)
                    if l == z { shown.append((p, f)) }
                }
            }
        }
        if hasHouses(v) {
            let s = Sight(v, Self.built), up = metre(v)
            for y in s.rows(below: above(v)) {
                for x in s.columns {
                    var t = s.tile(x, y)
                    t.built = true
                    guard let p = houses[t], !p.isEmpty else { continue }
                    used[t] = turn
                    seen.insert(t)
                    show(p, t, s.frame(x, y), up, v, scale, moves: moves, g)
                }
            }
        }
        for t in pictures.keys where !seen.contains(t) { pictures[t] = nil }
        for t in sheets.keys where !seen.contains(t) { sheets[t] = nil }
        for t in next.keys where !seen.contains(t) { next[t] = nil }
        if houses.count > Self.kept {
            for t in houses.keys.sorted(by: { used[$0] ?? 0 < used[$1] ?? 0 }).prefix(houses.count - Self.kept) {
                houses[t] = nil
                used[t] = nil
            }
        }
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

    /// The land, in dots as on the globe: on squares of the world, so that they follow it, with those between them as one
    /// comes closer. `corner`: of a tile, or of the world, whose width is `world`.
    nonisolated static func dots(_ corner: CGPoint, world: Double, in r: CGRect, light: Double, _ g: CGContext) {
        guard !r.isNull, r.width > 0, r.height > 0 else { return }
        let deep = log2(world / 15), more = deep - deep.rounded(.down), wide = world / pow(2, deep.rounded(.down)), side = 1.9
        for (half, alpha) in [(false, 1.0), (true, more)] where alpha >= 0.05 {
            let step = half ? wide / 2 : wide
            let across = { (low: CGFloat, high: CGFloat, from: CGFloat) in Int(((low - side - from) / step).rounded(.up))...Int(((high + side - from) / step).rounded(.down)) }
            var all: [CGRect] = []
            for j in across(r.minY, r.maxY, corner.y) {
                for i in across(r.minX, r.maxX, corner.x) where !half || i & 1 == 1 || j & 1 == 1 {
                    all.append(CGRect(x: corner.x + Double(i) * step - side / 2, y: corner.y + Double(j) * step - side / 2, width: side, height: side))
                }
            }
            g.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.22 * alpha * light))
            g.fill(all)
        }
    }

    private func show(_ p: StreetPiece, _ t: Tile, _ f: CGRect, _ v: GlobeView, _ scale: CGFloat, moves: Bool, _ g: CGContext) {
        let zoom = v.zoom
        let old = pictures[t], by = old.map { f.width / $0.wide } ?? 0
        if let old, abs(f.width - old.wide) <= 1 || moves && by > 0.6 && by < 1.7 {
            stretched = stretched || abs(f.width - old.wide) > 1
            Self.put(old.image, f, g)
            return
        }
        let world = f.width * Double(1 << t.z)
        // so large that little of it is in sight
        guard f.width < 1100, let c = Self.sheet(f.size, scale, .noneSkipFirst) else {
            let whole = squares(t, f, 0, above: 0, v, scale, moves: moves, .noneSkipFirst, g) { at, _, c in p.draw(at, zoom: zoom, world: at.width * Double(1 << t.z), c) }
            if whole { pictures[t] = nil } else if let old { Self.put(old.image, f, g) } else { p.draw(f, zoom: zoom, world: world, g) }
            return
        }
        sheets[t] = nil
        p.draw(CGRect(origin: .zero, size: f.size), zoom: zoom, world: world, c)
        guard let image = c.makeImage() else { return p.draw(f, zoom: zoom, world: world, g) }
        pictures[t] = (image, f.width)
        Self.put(image, f, g)
    }

    private static func put(_ image: CGImage, _ f: CGRect, _ g: CGContext) {
        g.saveGState()
        g.interpolationQuality = .low
        g.setShouldAntialias(false)
        // an image is drawn from its foot
        g.translateBy(x: f.minX, y: f.maxY)
        g.scaleBy(x: 1, y: -1)
        g.draw(image, in: CGRect(origin: .zero, size: f.size))
        g.restoreGState()
    }

    private nonisolated static func sheet(_ size: CGSize, _ scale: CGFloat, _ alpha: CGImageAlphaInfo) -> CGContext? {
        let wide = Int(size.width * scale), high = Int(size.height * scale)
        guard wide > 0, high > 0, let c = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.translateBy(x: 0, y: CGFloat(high))
        c.scaleBy(x: scale, y: -scale)
        return c
    }

    /// What a tile shows, in squares: only those in sight are drawn. It is only changed on the main thread.
    private final class Sheet: @unchecked Sendable {
        struct Square: Hashable, Sendable {
            let x: Int
            let y: Int
        }

        static let side = 512.0
        /// The width of the tile it was drawn for, what is above it, and the points in a metre.
        let wide: CGFloat
        let above: CGFloat
        let up: Double
        var images: [Square: CGImage] = [:]
        var waiting: Set<Square> = []

        init(wide: CGFloat, above: CGFloat, up: Double) {
            self.wide = wide
            self.above = above
            self.up = up
        }

        /// From the corner of the tile.
        func frame(_ s: Square) -> CGRect {
            CGRect(x: Double(s.x) * Self.side, y: Double(s.y) * Self.side - above, width: Self.side, height: Self.side).intersection(CGRect(x: 0, y: -above, width: wide, height: wide + above))
        }

        /// Those a part of the tile needs.
        func squares(_ r: CGRect) -> [Square] {
            let r = r.intersection(CGRect(x: 0, y: -above, width: wide, height: wide + above))
            guard !r.isNull, r.width > 0, r.height > 0 else { return [] }
            let last = { (n: CGFloat) in Int((n / Self.side).rounded(.up)) - 1 }
            return (Int((r.minY + above) / Self.side)...last(r.maxY + above)).flatMap { y in (Int(r.minX / Self.side)...last(r.maxX)).map { Square(x: $0, y: y) } }
        }
    }

    private func show(_ p: BuiltPiece, _ t: Tile, _ f: CGRect, _ up: Double, _ v: GlobeView, _ scale: CGFloat, moves: Bool, _ g: CGContext) {
        let zoom = v.zoom
        squares(t, f, up, above: (p.tallest * up).rounded(.up), v, scale, moves: moves, .premultipliedFirst, g) { at, seen, c in p.draw(at, up, zoom: zoom, in: seen, c) }
    }

    /// Shows what is drawn of a tile, and has the rest drawn aside by `paint`, which is told where the tile is and what of it
    /// is seen. Whether nothing is missing.
    @discardableResult private func squares(_ t: Tile, _ f: CGRect, _ up: Double, above: CGFloat, _ v: GlobeView, _ scale: CGFloat, moves: Bool, _ alpha: CGImageAlphaInfo, _ g: CGContext,
                                            paint: @escaping @Sendable (CGRect, CGRect, CGContext) -> Void) -> Bool {
        /// Whether it can be shown at this size, as it is or a little stretched.
        func suits(_ s: Sheet) -> Bool {
            let by = f.width / s.wide
            return (s.up > 0) == (up > 0) && (abs(f.width - s.wide) <= 1 || moves && by > 0.6 && by < 1.7)
        }
        /// What of it is in sight, in its own points.
        func seen(_ s: Sheet, around: CGFloat = 0) -> CGRect {
            let by = s.wide / f.width
            return CGRect(x: -f.minX * by, y: -f.minY * by, width: v.size.width * by, height: v.size.height * by).insetBy(dx: -around, dy: -around)
        }
        func ask(_ s: Sheet) {
            let missing = s.squares(seen(s)).filter { s.images[$0] == nil && !s.waiting.contains($0) }
            guard !missing.isEmpty else { return }
            s.waiting.formUnion(missing)
            let work = missing.map { ($0, s.frame($0)) }, tile = CGSize(width: s.wide, height: s.wide)
            Self.aside.addOperation {
                let made = work.compactMap { square, at -> (Sheet.Square, CGImage)? in
                    guard let c = Self.sheet(at.size, scale, alpha) else { return nil }
                    paint(CGRect(origin: CGPoint(x: -at.minX, y: -at.minY), size: tile), CGRect(origin: .zero, size: at.size), c)
                    return c.makeImage().map { (square, $0) }
                }
                DispatchQueue.main.async {
                    guard self.sheets[t] === s || self.next[t] === s else { return }
                    s.waiting.subtract(missing)
                    for (square, image) in made { s.images[square] = image }
                    self.arrived += 1
                }
            }
        }
        if let now = sheets[t], suits(now) {
            next[t] = nil
            ask(now)
        } else {
            if next[t].map({ !suits($0) }) ?? true { next[t] = Sheet(wide: f.width, above: above, up: up) }
            if let new = next[t] {
                ask(new)
                // the old one is seen until this one is whole
                if new.squares(seen(new)).allSatisfy({ new.images[$0] != nil }) {
                    sheets[t] = new
                    next[t] = nil
                }
            }
        }
        guard let s = sheets[t] else { return false }
        let by = f.width / s.wide, near = Set(s.squares(seen(s, around: Sheet.side)))
        stretched = stretched || abs(f.width - s.wide) > 1
        for (square, image) in s.images {
            guard near.contains(square) else {
                s.images[square] = nil
                continue
            }
            let at = s.frame(square)
            Self.put(image, CGRect(x: f.minX + at.minX * by, y: f.minY + at.minY * by, width: at.width * by, height: at.height * by), g)
        }
        return s.squares(seen(s)).allSatisfy { s.images[$0] != nil }
    }
}

/// What stands on a piece of the map, made ready to be drawn. Its points are in 4096ths of its side.
struct BuiltPiece: Decodable, @unchecked Sendable {
    struct House: Decodable {
        let height: Double
        let base: Double
        /// Each closed on its first point.
        let rings: [[CGPoint]]
        let around: CGRect

        init(from d: Decoder) throws {
            var c = try d.unkeyedContainer()
            let high = try c.decode(Double.self)
            base = try c.decode(Double.self)
            // it is not always known: that of three floors
            height = high > 0 ? high : base + 9
            rings = try c.decode([[Int32]].self).map { steps in
                var x = Int32(0), y = Int32(0)
                let ring = stride(from: 0, to: steps.count - 1, by: 2).map { i in
                    x &+= steps[i]
                    y &+= steps[i + 1]
                    return CGPoint(x: Double(x), y: Double(y))
                }
                return ring + ring.prefix(1)
            }
            let all = rings.first ?? [], xs = all.map(\.x), ys = all.map(\.y)
            around = CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 0) - (xs.min() ?? 0), height: (ys.max() ?? 0) - (ys.min() ?? 0))
        }
    }

    private(set) var houses: [House] = []
    private var lines: [(kind: StreetPiece.Kind, parts: [CGPath])] = []
    private(set) var tallest = 0.0
    /// Seen from above, by small parts, as the system draws a long path slowly: their floors, their walls, and those
    /// which are only the edge of a tile.
    private var flat: [(floor: CGPath, walls: CGPath, cuts: CGPath)] = []
    var isEmpty: Bool { houses.isEmpty && lines.isEmpty }

    init() {}

    private enum Key: CodingKey { case lines, buildings }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        lines = try c.decode([StreetPiece.Lines].self, forKey: .lines).map { ($0.kind, $0.parts) }
        houses = try c.decodeIfPresent([House].self, forKey: .buildings) ?? []
        tallest = houses.map(\.height).max() ?? 0
        flat = stride(from: 0, to: houses.count, by: 60).map { n in
            let floor = CGMutablePath(), walls = CGMutablePath(), cuts = CGMutablePath()
            for ring in houses[n..<min(n + 60, houses.count)].flatMap(\.rings) {
                floor.addLines(between: ring)
                floor.closeSubpath()
                Self.edges(ring) { a, b, cut in
                    let to = cut ? cuts : walls
                    if to.isEmpty || to.currentPoint != a { to.move(to: a) }
                    to.addLine(to: b)
                }
            }
            return (floor, walls, cuts)
        }
    }

    private static func edges(_ ring: [CGPoint], _ each: (CGPoint, CGPoint, Bool) -> Void) {
        for (a, b) in zip(ring, ring.dropFirst()) {
            each(a, b, a.x == b.x && a.x.truncatingRemainder(dividingBy: 2048) == 0 || a.y == b.y && a.y.truncatingRemainder(dividingBy: 2048) == 0)
        }
    }

    /// `up`: the points in a metre, 0 when seen from above. `seen`: what of the space of `g` is worth drawing.
    fileprivate func draw(_ f: CGRect, _ up: Double, zoom: Double, in seen: CGRect, _ g: CGContext) {
        let by = f.width / 4096, grey = StreetPiece.Kind.grey
        g.saveGState()
        // what stands is only drawn higher: it stays in its column
        g.clip(to: CGRect(x: f.minX, y: f.minY - tallest * up, width: f.width, height: f.height + tallest * up))
        g.setLineJoin(.bevel)
        g.saveGState()
        g.translateBy(x: f.minX, y: f.minY)
        g.scaleBy(x: by, y: by)
        for (kind, parts) in lines { StreetPiece.stroke(kind, parts, by, zoom: zoom, g) }
        if up == 0 {
            let inSight = CGRect(x: (seen.minX - f.minX) / by, y: (seen.minY - f.minY) / by, width: seen.width / by, height: seen.height / by).insetBy(dx: -2 / by, dy: -2 / by)
            for part in flat where part.floor.boundingBoxOfPath.intersects(inSight) {
                g.setFillColor(grey(0x0B0B0B))
                g.addPath(part.floor)
                g.fillPath()
                g.setStrokeColor(grey(0x0B0B0B))
                g.setLineWidth(1 / by)
                g.addPath(part.cuts)
                g.strokePath()
                g.setStrokeColor(grey(0x484848))
                g.setLineWidth(0.8 / by)
                g.addPath(part.walls)
                g.strokePath()
            }
        }
        g.restoreGState()
        if up > 0 {
            let west = grey(0x161616), east = grey(0x050505), top = grey(0x1F1F1F), edge = grey(0x666666)
            g.setLineWidth(0.8)
            for h in houses {
                let rise = h.height * up, foot = h.base * up
                let a = CGRect(x: f.minX + h.around.minX * by, y: f.minY + h.around.minY * by - rise, width: h.around.width * by, height: h.around.height * by + rise - foot)
                guard a.maxX >= seen.minX, a.minX <= seen.maxX, a.maxY >= seen.minY, a.minY <= seen.maxY else { continue }
                let walls = [CGMutablePath(), CGMutablePath()], roof = CGMutablePath(), edges = CGMutablePath(), seams = CGMutablePath()
                for ring in h.rings {
                    let ring = ring.map { CGPoint(x: f.minX + $0.x * by, y: f.minY + $0.y * by - rise) }
                    roof.addLines(between: ring)
                    roof.closeSubpath()
                }
                for ring in h.rings {
                    Self.edges(ring) { a, b, cut in
                        let a = CGPoint(x: f.minX + a.x * by, y: f.minY + a.y * by), b = CGPoint(x: f.minX + b.x * by, y: f.minY + b.y * by)
                        let to = cut ? seams : edges, from = CGPoint(x: a.x, y: a.y - rise)
                        if to.isEmpty || to.currentPoint != from { to.move(to: from) }
                        to.addLine(to: CGPoint(x: b.x, y: b.y - rise))
                        // the walls that look south: the others are behind
                        guard b.x < a.x, !cut else { return }
                        walls[b.y < a.y ? 0 : 1].addLines(between: [CGPoint(x: a.x, y: a.y - foot), CGPoint(x: b.x, y: b.y - foot), CGPoint(x: b.x, y: b.y - rise), from])
                    }
                }
                for (path, color) in [(walls[0], west), (walls[1], east), (roof, top)] where !path.isEmpty {
                    g.setFillColor(color)
                    g.addPath(path)
                    g.fillPath()
                }
                for (path, color) in [(seams, top), (edges, edge)] where !path.isEmpty {
                    g.setStrokeColor(color)
                    g.addPath(path)
                    g.strokePath()
                }
            }
        }
        g.restoreGState()
    }
}

/// A piece of the map, made ready to be drawn. Its points are in 4096ths of its side.
struct StreetPiece: Decodable, @unchecked Sendable {
    /// As in piece.rs.
    enum Kind: Int, Decodable {
        case water, green, border, river, path, rail, minor, medium, major, highway, village, hamlet, runway, taxiway, pier

        /// Its colour, how wide it is at zoom 14, and the zoom it is first seen at.
        var look: (color: CGColor, wide: Double, from: Double) {
            switch self {
            case .water, .green: (CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.045), 0, 0)
            case .border: (Self.grey(0x707070), 1, 0)
            case .river: (Self.grey(0), 1.6, 10)
            case .path: (Self.grey(0x262626), 0.7, 14.2)
            case .rail: (Self.grey(0x2E2E2E), 0.8, 11.5)
            case .minor: (Self.grey(0x3A3A3A), 1, 11.5)
            case .medium: (Self.grey(0x525252), 1.4, 9.5)
            case .major: (Self.grey(0x757575), 1.7, 7)
            case .highway: (Self.grey(0x9C9C9C), 2.1, 7)
            case .runway: (Self.grey(0x525252), 4, 0)
            case .taxiway: (Self.grey(0x3A3A3A), 1.2, 0)
            case .pier: (Self.grey(0x3A3A3A), 1.2, 0)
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

    fileprivate struct Lines: Decodable {
        let kind: Kind
        /// In parts, as the system draws a long path slowly.
        let parts: [CGPath]

        init(from d: Decoder) throws {
            var c = try d.unkeyedContainer()
            kind = try c.decode(Kind.self)
            let isArea = kind.rawValue <= Kind.green.rawValue
            var parts = [CGMutablePath()], count = 0
            for steps in try c.decode([[Int32]].self) {
                var (x, y) = (Int32(0), Int32(0))
                let line = stride(from: 0, to: steps.count - 1, by: 2).map { i in
                    x &+= steps[i]
                    y &+= steps[i + 1]
                    return CGPoint(x: Double(x), y: Double(y))
                }
                // an area may be the hole of another: they stay together
                if !isArea, count > 100 {
                    parts.append(CGMutablePath())
                    count = 0
                }
                parts[parts.count - 1].addLines(between: line)
                if isArea { parts[parts.count - 1].closeSubpath() }
                count += line.count
            }
            self.parts = parts
        }
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        labels = try c.decode([Label].self, forKey: .labels)
        places = try c.decode([Place].self, forKey: .places)
        paths = try c.decode([Lines].self, forKey: .lines).map { ($0.kind, $0.parts) }
    }

    /// `dotted`: the land has its dots.
    func draw(_ f: CGRect, zoom: Double, world: Double, dotted: Bool = true, _ g: CGContext) {
        let by = f.width / 4096
        g.saveGState()
        g.clip(to: f)
        g.setFillColor(.black)
        g.fill(f)
        if dotted { Streets.dots(f.origin, world: world, in: f.intersection(g.boundingBoxOfClipPath), light: 1, g) }
        g.translateBy(x: f.minX, y: f.minY)
        g.scaleBy(x: by, y: f.height / 4096)
        g.setLineJoin(.bevel)
        for (kind, parts) in paths {
            let look = kind.look
            if kind == .water || kind == .green {
                // the shore first: where two waters meet, the one covers the line of the other
                if kind == .water {
                    g.addPath(parts[0])
                    g.setStrokeColor(Kind.grey(0x5C5C5C))
                    g.setLineWidth(1.6 / by)
                    g.strokePath()
                }
                g.addPath(parts[0])
                g.setFillColor(kind == .water ? .black : look.color)
                g.fillPath()
                continue
            }
            Self.stroke(kind, parts, by, zoom: zoom, g)
        }
        g.restoreGState()
    }

    fileprivate static func stroke(_ kind: Kind, _ parts: [CGPath], _ by: Double, zoom: Double, _ g: CGContext) {
        let look = kind.look
        guard zoom >= look.from else { return }
        g.setStrokeColor(look.color)
        g.setLineWidth(max(0.6, look.wide * pow(1.55, zoom - 14)) / by)
        for p in parts {
            g.addPath(p)
            g.strokePath()
        }
    }
}

extension HushCore {
    static func streets(_ request: String) throws -> Data { try take(hush_streets(request)) }
}
