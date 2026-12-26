import SwiftUI

/// The small map at the top of a card: a square of ground that turns, streets from above, a shape in dots, or a trip.

/// Where a sight is once its street, or the name of its quarter, was looked for on the map.
struct Spot: Hashable, Sendable {
    let lat: Double
    let lon: Double
    /// What was written was found, and not only its city.
    let sure: Bool
}

@MainActor final class SightArt {
    static let shared = SightArt()

    private let kept: NSCache<NSString, CGImage> = {
        let c = NSCache<NSString, CGImage>()
        c.totalCostLimit = 120_000_000
        return c
    }()
    private var blocks: [String: BlockScene] = [:]
    private var order: [String] = []
    private var quarters: [String: Spot?] = [:]

    subscript(_ key: String) -> CGImage? {
        get { kept.object(forKey: key as NSString) }
        set { if let newValue { kept.setObject(newValue, forKey: key as NSString, cost: newValue.width * newValue.height * 4) } }
    }

    func block(_ key: String) -> BlockScene? { blocks[key] }
    func keep(_ b: BlockScene, _ key: String) {
        blocks[key] = b
        order.append(key)
        // each holds a picture of its ground
        if order.count > 24 { blocks[order.removeFirst()] = nil }
    }

    /// The land, for the large maps.
    static let land = Task.detached(priority: .userInitiated) { () -> Land? in
        (try? HushCore.map(["op": "atlas", "lang": "en"]) as Atlas).map { Land($0) }
    }

    /// Where a sight is; none while it is looked for.
    func spot(_ s: Sight) -> Spot? {
        if s.kind == "ip" { return IPBook.look(s.value)?.found?.place.map { Spot(lat: $0.lat, lon: $0.lon, sure: false) } }
        guard let lat = s.lat, let lon = s.lon else { return nil }
        let streets = Streets.shared, city = Spot(lat: lat, lon: lon, sure: s.part == nil)
        guard streets.on, s.part != nil else { return city }
        if let w = s.street {
            switch streets.found[w] {
            case .at(let lat, let lon, _): return Spot(lat: lat, lon: lon, sure: true)
            case .some(.many), .some(.none): return city
            case .some(.looking): return nil
            case nil:
                streets.find([w])
                return nil
            }
        }
        guard s.kind == "quarter", let part = s.part else { return city }
        let key = "\(part)|\(lat)|\(lon)"
        if let q = quarters[key] { return q ?? city }
        // among the names the map has around the city
        let v = Self.wide(lat, lon, s.around ?? 8)
        guard streets.has(v) else {
            streets.look(v)
            return nil
        }
        let found = Self.name(part, streets.parts(v), v)
        quarters[key] = .some(found)
        return found ?? city
    }

    /// The map this many km around a point.
    private static func wide(_ lat: Double, _ lon: Double, _ km: Double) -> GlobeView {
        // the names of quarters are in the pieces of zoom 12
        let size = CGSize(width: 2 * km / 40_075 / cos(lat * .pi / 180) * 512 * 4096, height: 2 * km / 40_075 / cos(lat * .pi / 180) * 512 * 4096)
        let one = GlobeView(Stance(lon: lon, lat: lat, near: 1), size, top: 0)
        return GlobeView(Stance(lon: lon, lat: lat, near: one.near(lat, zoom: 12.05)), size, top: 0)
    }

    private static func plain(_ t: String) -> String {
        t.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .filter { !["quartier", "le", "la", "les", "l", "de", "du", "des"].contains($0) }.joined(separator: " ")
    }

    private static func name(_ part: String, _ all: [(piece: StreetPiece, built: BuiltPiece?, frame: CGRect)], _ v: GlobeView) -> Spot? {
        let asked = plain(part)
        guard !asked.isEmpty else { return nil }
        for (p, _, f) in all {
            for n in p.places where plain(n.name) == asked {
                let at = point(CGPoint(x: f.minX + n.x * f.width / 4096, y: f.minY + n.y * f.height / 4096), v)
                return Spot(lat: at.y, lon: at.x, sure: true)
            }
        }
        return nil
    }

    /// The names around a point: where the quarters beside it are.
    static func neighbours(_ v: GlobeView) -> [SIMD2<Double>] {
        Streets.shared.parts(v).flatMap { p, _, f in
            p.places.map { point(CGPoint(x: f.minX + $0.x * f.width / 4096, y: f.minY + $0.y * f.height / 4096), v) }
        }
    }

    /// The longitude and the latitude of a point of a flat map.
    static func point(_ p: CGPoint, _ v: GlobeView) -> SIMD2<Double> {
        let m = v.north + (v.centre.y - p.y) / (v.degree * v.squeeze)
        return SIMD2(v.stance.lon + (p.x - v.centre.x) / (v.degree * v.squeeze), (2 * atan(exp(m * .pi / 180)) - .pi / 2) * 180 / .pi)
    }

    /// The zoom a place is seen at from above.
    static func zoom(_ s: Sight, big: Bool) -> Double {
        let more = big ? 1.1 : 0.0
        switch s.kind {
        case "ip": return big ? 9.9 : 10.2
        case "address", "coordinates": return big ? 16.2 : 14.6
        case "quarter": return big ? 15.4 : 13.6
        case "district": return big ? 14.9 : 13
        default:
            let n = s.people ?? 20_000
            return (n > 1_500_000 ? 10.4 : n > 400_000 ? 11.2 : n > 80_000 ? 12 : n > 15_000 ? 12.8 : 13.5) + more
        }
    }

    /// What to ask of the land for a shape.
    static func area(_ s: Sight) -> [String: Any] {
        var ask: [String: Any] = ["op": "area", "kind": s.kind]
        if let c = s.country { ask["country"] = c }
        if let k = s.key { ask["key"] = k }
        if s.kind == "zone", let z = Zones.read(s.zone ?? s.value) { ask["zones"] = Zones.alike(z) }
        return ask
    }

    static func size(_ v: CGSize) -> String { "\(Int(v.width))x\(Int(v.height))" }
}

/// The preview itself. `scale`: how many pixels a point takes, with the zoom of the graph.
struct SightPreview: View {
    let sight: Sight
    let size: CGSize
    var scale: CGFloat = 2
    /// It is on the screen: only then does it move.
    var seen = true
    var transport: TripWay?
    @ObservedObject private var streets = Streets.shared
    @State private var image: CGImage?
    @State private var block: BlockScene?
    @State private var trip: (art: TripArt, frame: TripArt.Frame)?
    @Environment(\.accessibilityReduceMotion) private var still

    /// What the picture depends on.
    private struct Key: Hashable {
        let sight: Sight
        let size: String
        let scale: CGFloat
        let on: Bool
        let arrived: Int
        let transport: TripWay?
    }

    private var sharp: CGFloat { min(6, max(1, (scale * 2).rounded(.up) / 2)) }

    var body: some View {
        let moving = sight.isTrip || sight.isShape
        ZStack {
            Color.black
            if let block { Turning(scene: block, size: size, scale: sharp, moves: seen && !still) }
            else if let image { Image(decorative: image, scale: sharp).resizable().frame(width: size.width, height: size.height) }
            if let trip, !still { Traveller(trip: trip.art, frame: trip.frame, moves: seen, radius: 2.6) }
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .bottom) {
            if !moving, streets.said == nil {
                Text("Afficher les rues ?").font(.system(size: 9.5, weight: .semibold)).foregroundColor(HushTheme.text)
                    .padding(.horizontal, 8).frame(height: 18).floating(Capsule()).padding(.bottom, 6)
            }
        }
        .clipped()
        .task(id: Key(sight: sight, size: SightArt.size(size), scale: sharp, on: streets.on, arrived: moving ? 0 : streets.arrived &+ (streets.zones == nil ? 0 : 1), transport: transport)) { await draw() }
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: sight.title))
        .accessibilityAddTraits(.isImage)
    }

    private func draw() async {
        let art = SightArt.shared, size = size, scale = sharp, end = "\(SightArt.size(size))@\(scale)"
        if sight.isTrip {
            guard let t = TripArt(sight, air: (transport ?? .plane) == .plane) else { (trip, image) = (nil, nil); return }
            let f = t.frame(size, .flat, big: false), key = "trip|\(sight.stops?.map { "\($0.name)\($0.lat ?? 0),\($0.lon ?? 0)" } ?? [])|\(t.air)|\(end)"
            if art[key] == nil { art[key] = await Task.detached { t.draw(f, scale: scale, big: false) }.value }
            guard !Task.isCancelled else { return }
            image = art[key]
            trip = (t, f)
            return
        }
        trip = nil
        let place = "\(sight.kind)|\(sight.country ?? "")|\(sight.key ?? "")|\(sight.zone ?? "")|\(sight.value)|\(sight.lat ?? 0),\(sight.lon ?? 0)"
        if sight.isShape {
            let key = "\(place)|\(end)"
            if art[key] == nil {
                let ask = try? JSONSerialization.data(withJSONObject: SightArt.area(sight))
                art[key] = await Task.detached {
                    guard let ask, let a: Area = try? HushCore.decode(take(hush_map(String(decoding: ask, as: UTF8.self)))) else { return nil }
                    return ShapeArt.draw(a, size: size, scale: scale, big: false)
                }.value
            }
            guard !Task.isCancelled else { return }
            image = art[key]
            return
        }
        // several pieces come at once
        try? await Task.sleep(for: .milliseconds(60))
        guard !Task.isCancelled else { return }
        if streets.on {
            if streets.zones == nil { streets.look(Self.view(0, 0, 9, size)) }
            guard let spot = art.spot(sight) else { return await country(place, end) }
            if streets.reaches(lat: spot.lat, lon: spot.lon) {
                if sight.isSquare, spot.sure {
                    if await square(place, spot) { return }
                } else if await flat(place, spot, end) {
                    return
                }
            }
        }
        block = nil
        await country(place, end)
    }

    static func view(_ lat: Double, _ lon: Double, _ zoom: Double, _ size: CGSize) -> GlobeView {
        let one = GlobeView(Stance(lon: lon, lat: lat, near: 1), size, top: 0)
        return GlobeView(Stance(lon: lon, lat: lat, near: one.near(lat, zoom: zoom)), size, top: 0)
    }

    /// Without the streets, or before them: its country, and where it is there.
    private func country(_ place: String, _ end: String) async {
        guard image == nil, block == nil else { return }
        let art = SightArt.shared, key = "\(place)|land|\(end)", size = size, scale = sharp
        let ip = sight.kind == "ip" ? IPBook.look(sight.value)?.found?.place : nil
        guard let code = sight.country ?? ip?.country else { return }
        let point = (sight.lon ?? ip?.lon).flatMap { x in (sight.lat ?? ip?.lat).map { SIMD2(x, $0) } }, ring = ip != nil
        if art[key] == nil {
            art[key] = await Task.detached {
                guard let a: Area = try? HushCore.map(["op": "area", "kind": "country", "country": code]) else { return nil }
                return ShapeArt.draw(a, point: point, ring: ring, size: size, scale: scale, big: false)
            }.value
        }
        if !Task.isCancelled, block == nil { image = art[key] }
    }

    /// The streets from above, as on the page « Lieux ».
    private func flat(_ place: String, _ spot: Spot, _ end: String) async -> Bool {
        let art = SightArt.shared, key = "\(place)|streets|\(spot.lat),\(spot.lon)|\(end)"
        if art[key] == nil {
            let zoom = SightArt.zoom(sight, big: false), v = Self.view(spot.lat, spot.lon, zoom, size)
            guard streets.has(v) else {
                streets.look(v)
                return false
            }
            let parts = streets.parts(v).map { ($0.piece, $0.frame) }, size = size, scale = sharp, ip = sight.kind == "ip", centre = v.centre
            art[key] = await Task.detached {
                guard let g = Ink.sheet(size, scale) else { return nil }
                for (p, f) in parts {
                    g.saveGState()
                    p.draw(f, zoom: zoom, world: f.width * pow(2, Double(Streets.level(zoom) ?? 12)), g)
                    g.restoreGState()
                }
                if ip { Ink.around(centre, min(size.width, size.height) * 0.3, g) } else { Ink.point(centre, g, radius: 4.5) }
                return g.makeImage()
            }.value
        }
        guard !Task.isCancelled else { return true }
        block = nil
        image = art[key]
        return image != nil
    }

    /// The square of ground.
    private func square(_ place: String, _ spot: Spot) async -> Bool {
        let art = SightArt.shared, key = "\(place)|\(spot.lat),\(spot.lon)|\(SightArt.size(size))", size = size
        if let b = art.block(key) {
            block = b
            return true
        }
        let ground: BlockScene.Ground
        if sight.kind == "address" || sight.kind == "coordinates" {
            let p = BlockScene.Place(lat: spot.lat, lon: spot.lon, half: sight.kind == "address" ? 0.0021 : 0.0031)
            guard BlockScene.isReady(p) else {
                BlockScene.ask(p)
                return false
            }
            ground = BlockScene.houses(p, point: true)
        } else {
            let far = sight.kind == "district" ? 0.0175 : 0.0085, p = BlockScene.Place(lat: spot.lat, lon: spot.lon, half: far)
            guard BlockScene.isReady(p) else {
                BlockScene.ask(p)
                return false
            }
            guard let g = Quarter.ground(sight, spot) else { return await flat(place, spot, "\(SightArt.size(size))@\(sharp)") }
            ground = g
        }
        let b = await Task.detached { BlockScene(ground, room: size) }.value
        guard let b else { return false }
        art.keep(b, key)
        guard !Task.isCancelled else { return true }
        block = b
        return true
    }
}

/// Where a quarter ends: half way to those beside it.
enum Quarter {
    @MainActor static func ground(_ s: Sight, _ spot: Spot) -> BlockScene.Ground? {
        let district = s.kind == "district", reach = district ? 0.0175 : 0.0085
        var beside = (s.beside ?? []).filter { $0.count == 2 }.map { SIMD2($0[1], $0[0]) }
        if !district {
            let v = BlockScene.view(BlockScene.Place(lat: spot.lat, lon: spot.lon, half: reach), side: 1000)
            // its own name is there too
            beside += SightArt.neighbours(v).filter { abs($0.x - spot.lon) + abs($0.y - spot.lat) > 0.0012 }
        }
        return BlockScene.quarter(lat: spot.lat, lon: spot.lon, reach: reach, beside: beside)
    }
}

/// A square that turns by itself, once in 36 seconds. It rests when nobody can see it.
private struct Turning: View {
    let scene: BlockScene
    let size: CGSize
    let scale: CGFloat
    let moves: Bool
    @State private var image: CGImage?

    private struct Key: Hashable {
        let scene: ObjectIdentifier
        let size: String
        let scale: CGFloat
        let moves: Bool
    }

    var body: some View {
        ZStack {
            if let image { Image(decorative: image, scale: scale).resizable().frame(width: size.width, height: size.height) }
        }
        .frame(width: size.width, height: size.height)
        .task(id: Key(scene: ObjectIdentifier(scene), size: SightArt.size(size), scale: scale, moves: moves)) {
            let scene = scene, size = size, scale = scale
            while !Task.isCancelled {
                let began = Date.now
                if image == nil || NSApp.occlusionState.contains(.visible) {
                    // the same moment for all of them, so that one that comes back does not jump
                    let turn = moves ? began.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 36) / 36 * 2 * .pi : 0.5
                    let i = await Task.detached(priority: .utility) { scene.picture(turn, size, scale: scale) }.value
                    if Task.isCancelled { return }
                    image = i
                }
                if !moves { return }
                try? await Task.sleep(for: .seconds(max(0.012, 1.0 / 24 + began.timeIntervalSinceNow)))
            }
        }
    }
}

/// A small dot that goes along the line of a trip.
struct Traveller: View {
    let trip: TripArt
    let frame: TripArt.Frame
    let moves: Bool
    let radius: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moves)) { t in
            Canvas { g, _ in
                let k = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 7) / 5.6
                guard k <= 1 else { return }
                let p = trip.along(frame, k), r = radius
                g.fill(Path(ellipseIn: CGRect(x: p.x - r - 2, y: p.y - r - 2, width: r * 2 + 4, height: r * 2 + 4)), with: .color(.black))
                g.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(.white))
            }
        }
        .allowsHitTesting(false)
    }
}
