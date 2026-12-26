import AppKit
import SceneKit
import simd

/// The square of ground of an address or of a quarter, that turns on its card: its streets on the ground, and what is
/// built on it. Around an address, its houses; a quarter is cut by its own streets into blocks, with dots on their roofs.
final class BlockScene: @unchecked Sendable {
    /// Where it is: the middle, and how many degrees of latitude there are from it to a side.
    struct Place: Sendable, Equatable {
        var lat: Double
        var lon: Double
        var half: Double
    }

    private static let round = 0.2, deep = -0.13
    private static let device = MTLCreateSystemDefaultDevice()
    private let scene = SCNScene()
    private let turning = SCNNode()
    private let camera = SCNNode()
    private let high: Double
    private let renderer: SCNRenderer
    private let lock = NSLock()

    /// The outline of a quarter, longitudes and latitudes, to draw it on the large map too.
    let outline: [[SIMD2<Double>]]

    // MARK: What is on it

    /// A house or a block: its rings, from -1 to 1, the first one around it.
    fileprivate struct Solid {
        let rings: [[SIMD2<Double>]]
        let low: Double
        let high: Double
    }

    /// All that is needed, taken from the map while it is there.
    struct Ground {
        let place: Place
        fileprivate let picture: CGImage?
        fileprivate let solids: [Solid]
        /// A quarter, and not houses.
        fileprivate let blocks: Bool
        fileprivate let edges: [[SIMD2<Double>]]
        let outline: [[SIMD2<Double>]]
        fileprivate let point: SIMD2<Double>?
    }

    /// The view of the map that holds the square, straight from above.
    static func view(_ p: Place, side: Double) -> GlobeView {
        let size = CGSize(width: side, height: side), one = GlobeView(Stance(lon: p.lon, lat: p.lat, near: 1), size, top: 0)
        // half a side takes `half` degrees
        let near = side / 2 / p.half / one.degree
        return GlobeView(Stance(lon: p.lon, lat: p.lat, near: near), size, top: 0)
    }

    /// A side of the picture large enough to be drawn from the nearest pieces, with their buildings.
    private static func side(_ p: Place) -> Double {
        let zoom = 14.02
        // degree * squeeze * 360 / 512 = 2^zoom, with degree = side / 2 / half
        return max(440, pow(2, zoom) * 512 / 360 / cos(p.lat * .pi / 180) * 2 * p.half)
    }

    @MainActor static func isReady(_ p: Place) -> Bool { Streets.shared.has(view(p, side: side(p))) }
    @MainActor static func ask(_ p: Place) { Streets.shared.look(view(p, side: side(p))) }

    /// The houses around a point.
    @MainActor static func houses(_ p: Place, point: Bool) -> Ground {
        let n = side(p), v = view(p, side: n), all = Streets.shared.parts(v)
        let lift = 1 / 111_320.0 / p.half
        var solids: [Solid] = []
        for (_, built, f) in all {
            for h in built?.houses ?? [] {
                let rings = h.rings.map { r in unique(r.map { c in SIMD2((f.minX + c.x * f.width / 4096) / n * 2 - 1, 1 - (f.minY + c.y * f.height / 4096) / n * 2) }) }.filter { $0.count > 2 }
                guard let first = rings.first, first.allSatisfy(isInside) else { continue }
                solids.append(Solid(rings: rings, low: h.base * lift, high: h.height * lift))
            }
        }
        return Ground(place: p, picture: picture(all, n, zoom: v.zoom, strong: false), solids: solids, blocks: false, edges: [], outline: [], point: point ? .zero : nil)
    }

    /// The streets on the ground, without the dots of the land.
    private static func picture(_ all: [(piece: StreetPiece, built: BuiltPiece?, frame: CGRect)], _ n: Double, zoom: Double, strong: Bool) -> CGImage? {
        let side = 1024.0, by = side / n
        guard let g = Ink.sheet(CGSize(width: side, height: side), 1) else { return nil }
        for (p, _, f) in all {
            let r = CGRect(x: f.minX * by, y: f.minY * by, width: f.width * by, height: f.height * by)
            p.draw(r, zoom: max(zoom, 14.6), world: r.width * 16384, dotted: false, g)
        }
        guard strong, let once = g.makeImage() else { return g.makeImage() }
        // brighter, as nothing else is on it
        g.setBlendMode(.plusLighter)
        g.translateBy(x: 0, y: side)
        g.scaleBy(x: 1, y: -1)
        g.draw(once, in: CGRect(x: 0, y: 0, width: side, height: side))
        return g.makeImage()
    }

    private static func isInside(_ p: SIMD2<Double>) -> Bool {
        let a = abs(p.x), b = abs(p.y)
        return a <= 1 && b <= 1 && (a < 1 - round || b < 1 - round || hypot(a - 1 + round, b - 1 + round) <= round)
    }

    /// Without the points that are said twice.
    private static func unique(_ r: [SIMD2<Double>]) -> [SIMD2<Double>] {
        var out: [SIMD2<Double>] = []
        for p in r where out.last.map({ simd_distance($0, p) > 1e-6 }) ?? true { out.append(p) }
        while out.count > 1, simd_distance(out[0], out[out.count - 1]) < 1e-6 { out.removeLast() }
        return out
    }

    // MARK: A quarter

    /// Where a quarter is around a point: up to half way to the others that have a name, following its streets. Longitudes and latitudes.
    /// `reach`: how far it may go, in degrees of latitude.
    @MainActor static func quarter(lat: Double, lon: Double, reach: Double, beside: [SIMD2<Double>]) -> Ground? {
        let wide = Place(lat: lat, lon: lon, half: reach), n = side(wide), v = view(wide, side: n), all = Streets.shared.parts(v)
        guard !all.isEmpty else { return nil }
        let count = 640
        let squeeze = cos(lat * .pi / 180), north = Land.north(lat)
        let toSquare = { (p: SIMD2<Double>) in SIMD2((p.x - lon) * squeeze / reach, (Land.north(p.y) - north) * squeeze / reach) }
        let others = beside.map(toSquare)
        // the ground between the streets
        guard let fine = field(all, n, count, from: .minor, wide: { _ in 3 }) else { return nil }
        let (label, sizes, middles) = pieces(fine.map { $0 > 0.5 }, count)
        var mine = Set<Int>()
        for (i, m) in middles.enumerated() where sizes[i] > 12 && sizes[i] < count * count / 5 {
            let far = simd_length(m)
            if far < 0.92, !others.contains(where: { simd_distance($0, m) < far }) { mine.insert(i + 1) }
        }
        guard !mine.isEmpty else { return nil }
        // together again over the streets between them
        var on = label.map { mine.contains($0) ? Float(1) : 0 }
        on = blurred(on, count, 5).map { $0 > 0.22 ? 1 : 0 }
        on = blurred(on, count, 5).map { $0 > 0.72 ? 1 : 0 }
        let region = largest(on, count), smooth = blurred(blurred(region, count, 2), count, 2)
        let edge = contours(smooth, count).map { thin($0, 0.012) }.filter { $0.count > 2 }
        guard let main = edge.max(by: { abs(area($0)) < abs(area($1)) }) else { return nil }
        // the square around it
        let xs = main.map(\.x), ys = main.map(\.y), low = SIMD2(xs.min()!, ys.min()!), high = SIMD2(xs.max()!, ys.max()!)
        let c = (low + high) / 2, half = max(high.x - low.x, high.y - low.y) / 2 * 1.2
        let back = { (p: SIMD2<Double>) -> SIMD2<Double> in
            let m = north + p.y * reach / squeeze
            return SIMD2(lon + p.x * reach / squeeze, (2 * atan(exp(m * .pi / 180)) - .pi / 2) * 180 / .pi)
        }
        let at = back(c), place = Place(lat: at.y, lon: at.x, half: reach * half)
        let local = { (p: SIMD2<Double>) in (p - c) / half }
        // its blocks: cut by the large streets only, so that they are still seen when it is small
        let own = { (k: StreetPiece.Kind) -> Double in k.rawValue >= StreetPiece.Kind.medium.rawValue ? 9 : 0 }
        guard var cut = field(all, n, count, from: .medium, wide: own) else { return nil }
        for i in cut.indices { cut[i] *= smooth[i] > 0.5 ? 1 : 0 }
        // without the thin ends
        cut = blurred(blurred(cut, count, 2), count, 1)
        let rings = contours(cut, count).map { thin($0, 0.006) }.filter { $0.count > 2 }
        guard let largest = rings.max(by: { abs(area($0)) < abs(area($1)) }) else { return nil }
        let sign = area(largest) < 0 ? -1.0 : 1.0
        let solids = rings.filter { area($0) * sign > 0.004 * half * half }, holes = rings.filter { area($0) * sign < -0.004 * half * half }
        // as high as its houses are, on average, and more: so far, they would not be seen
        var weight = [Double](repeating: 0, count: solids.count), sum = weight
        for (_, built, f) in all {
            for h in built?.houses ?? [] {
                let m = SIMD2((f.minX + h.around.midX * f.width / 4096) / n * 2 - 1, 1 - (f.minY + h.around.midY * f.height / 4096) / n * 2)
                guard let i = solids.firstIndex(where: { within($0, m) }) else { continue }
                let a = Double(h.around.width * h.around.height)
                weight[i] += a
                sum[i] += h.height * a
            }
        }
        let lift = 1 / 111_320.0 / place.half * min(12, max(2.3, place.half / 0.0021 * 1.6))
        let blocks = solids.enumerated().map { i, r in
            let z = min(0.3, max(0.07, weight[i] > 0 ? sum[i] / weight[i] * lift : 0.12))
            return Solid(rings: [r.map(local)] + holes.filter { within(r, $0[0]) }.map { $0.map(local) }, low: 0, high: z)
        }
        let v2 = view(place, side: side(place))
        // the streets of the ground come from the same pieces
        return Ground(place: place, picture: picture(Streets.shared.parts(v2), v2.size.width, zoom: v2.zoom, strong: true), solids: blocks, blocks: true,
                      edges: [main.map(local)], outline: [main.map(back)], point: nil)
    }

    /// White where one can build, black on the streets and the water. From 0 to 1, the first line at the north.
    private static func field(_ all: [(piece: StreetPiece, built: BuiltPiece?, frame: CGRect)], _ n: Double, _ count: Int, from: StreetPiece.Kind, wide: (StreetPiece.Kind) -> Double) -> [Float]? {
        var bytes = [UInt8](repeating: 0, count: count * count)
        let by = Double(count) / n
        let done = bytes.withUnsafeMutableBytes { b -> Bool in
            guard let g = CGContext(data: b.baseAddress, width: count, height: count, bitsPerComponent: 8, bytesPerRow: count, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            g.setFillColor(gray: 1, alpha: 1)
            g.fill(CGRect(x: 0, y: 0, width: count, height: count))
            g.translateBy(x: 0, y: CGFloat(count))
            g.scaleBy(x: 1, y: -1)
            g.setLineCap(.round)
            g.setLineJoin(.round)
            for (p, _, f) in all {
                let k = f.width * by / 4096
                g.saveGState()
                g.clip(to: CGRect(x: f.minX * by - 1, y: f.minY * by - 1, width: f.width * by + 2, height: f.height * by + 2))
                g.translateBy(x: f.minX * by, y: f.minY * by)
                g.scaleBy(x: k, y: k)
                g.setFillColor(gray: 0, alpha: 1)
                g.setStrokeColor(gray: 0, alpha: 1)
                for (kind, parts) in p.paths {
                    if kind == .water {
                        for q in parts { g.addPath(q); g.fillPath() }
                    } else if kind.rawValue >= from.rawValue && kind.rawValue <= StreetPiece.Kind.highway.rawValue || kind == .river || kind == .rail && from == .minor {
                        g.setLineWidth(max(2, wide(kind)) / k)
                        for q in parts { g.addPath(q); g.strokePath() }
                    }
                }
                g.restoreGState()
            }
            return true
        }
        return done ? bytes.map { Float($0) / 255 } : nil
    }

    /// The parts that hold together: the number of each point's (0: none), how large each is, and its middle, from -1 to 1.
    private static func pieces(_ on: [Bool], _ n: Int) -> ([Int], [Int], [SIMD2<Double>]) {
        var label = [Int](repeating: 0, count: n * n), sizes: [Int] = [], middles: [SIMD2<Double>] = [], stack: [Int] = []
        for start in 0..<n * n where on[start] && label[start] == 0 {
            let id = sizes.count + 1
            var size = 0, sum = SIMD2<Double>()
            label[start] = id
            stack = [start]
            while let k = stack.popLast() {
                let x = k % n, y = k / n
                size += 1
                sum += SIMD2(Double(x), Double(y))
                for (i, j) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] where i >= 0 && j >= 0 && i < n && j < n {
                    let q = j * n + i
                    if on[q], label[q] == 0 { label[q] = id; stack.append(q) }
                }
            }
            sizes.append(size)
            let m = sum / Double(size)
            middles.append(SIMD2(m.x / Double(n) * 2 - 1, 1 - m.y / Double(n) * 2))
        }
        return (label, sizes, middles)
    }

    private static func largest(_ on: [Float], _ n: Int) -> [Float] {
        let (label, sizes, _) = pieces(on.map { $0 > 0.5 }, n)
        guard let most = sizes.max(), let id = sizes.firstIndex(of: most) else { return on }
        // without the holes inside of it
        let (out, outs, _) = pieces(label.map { $0 != id + 1 }, n)
        let around = out[0]
        return outs.isEmpty ? on : out.map { $0 == around && around != 0 ? 0 : 1 }
    }

    private static func blurred(_ f: [Float], _ n: Int, _ r: Int) -> [Float] {
        var a = f
        for (dx, dy) in [(1, 0), (0, 1)] {
            var o = [Float](repeating: 0, count: n * n)
            let step = dx + dy * n
            for j in 0..<n {
                for i in 0..<n where dx == 1 ? i >= r && i < n - r : j >= r && j < n - r {
                    var t: Float = 0
                    for k in -r...r { t += a[j * n + i + k * step] }
                    o[j * n + i] = t / Float(2 * r + 1)
                }
            }
            a = o
        }
        return a
    }

    /// The lines where the picture passes one half, from -1 to 1.
    private static func contours(_ f: [Float], _ n: Int) -> [[SIMD2<Double>]] {
        let turns: [[(Int, Int)]] = [[], [(3, 2)], [(2, 1)], [(3, 1)], [(1, 0)], [(3, 0), (1, 2)], [(2, 0)], [(3, 0)], [(0, 3)], [(0, 2)], [(0, 1), (2, 3)], [(0, 1)], [(1, 3)], [(1, 2)], [(2, 3)], []]
        let v = { (i: Int, j: Int) in Double(f[j * n + i]) - 0.5 }
        let m = { (a: Double, b: Double) in a == b ? 0.5 : a / (a - b) }
        var next: [Int: Int] = [:], spot: [Int: SIMD2<Double>] = [:]
        for j in 0..<n - 1 {
            for i in 0..<n - 1 {
                let a = v(i, j), b = v(i + 1, j), c = v(i + 1, j + 1), d = v(i, j + 1)
                let k = (a > 0 ? 8 : 0) + (b > 0 ? 4 : 0) + (c > 0 ? 2 : 0) + (d > 0 ? 1 : 0)
                if k == 0 || k == 15 { continue }
                let x = Double(i), y = Double(j)
                let side = { (e: Int) in e == 0 ? (j * n + i) * 2 : e == 2 ? ((j + 1) * n + i) * 2 : e == 3 ? (j * n + i) * 2 + 1 : (j * n + i + 1) * 2 + 1 }
                let at = { (e: Int) in e == 0 ? SIMD2(x + m(a, b), y) : e == 1 ? SIMD2(x + 1, y + m(b, c)) : e == 2 ? SIMD2(x + m(d, c), y + 1) : SIMD2(x, y + m(a, d)) }
                for (s, t) in turns[k] {
                    spot[side(s)] = at(s)
                    spot[side(t)] = at(t)
                    next[side(s)] = side(t)
                }
            }
        }
        var rings: [[SIMD2<Double>]] = []
        while let first = next.keys.first {
            var k = first, r: [SIMD2<Double>] = []
            while let to = next.removeValue(forKey: k) {
                if let p = spot[k] { r.append(SIMD2(p.x / Double(n) * 2 - 1, 1 - p.y / Double(n) * 2)) }
                k = to
            }
            if r.count > 8 { rings.append(r) }
        }
        return rings
    }

    /// Only the points where it turns.
    private static func thin(_ p: [SIMD2<Double>], _ e: Double) -> [SIMD2<Double>] {
        guard p.count > 4, let far = p.indices.max(by: { simd_distance(p[$0], p[0]) < simd_distance(p[$1], p[0]) }), far > 0 else { return p }
        func cut(_ l: [SIMD2<Double>]) -> [SIMD2<Double>] {
            guard l.count > 2 else { return l }
            let a = l[0], b = l[l.count - 1], d = b - a, long = max(1e-12, simd_length_squared(d))
            var most = 0.0, at = 0
            for i in 1..<l.count - 1 {
                let t = min(1, max(0, simd_dot(l[i] - a, d) / long)), w = simd_distance(l[i], a + d * t)
                if w > most { (most, at) = (w, i) }
            }
            return most < e ? [a, b] : cut(Array(l[...at])).dropLast() + cut(Array(l[at...]))
        }
        return cut(Array(p[...far])).dropLast() + cut(Array(p[far...]) + [p[0]]).dropLast()
    }

    private static func area(_ p: [SIMD2<Double>]) -> Double {
        zip(p, p.dropFirst() + p.prefix(1)).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y } / 2
    }

    private static func within(_ r: [SIMD2<Double>], _ p: SIMD2<Double>) -> Bool {
        var inside = false
        for (a, b) in zip(r, r.dropFirst() + r.prefix(1)) where (a.y > p.y) != (b.y > p.y) && p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
        return inside
    }

    // MARK: The scene

    /// Triangles with a colour for each point.
    private struct Mesh {
        var points: [SIMD3<Float>] = []
        var colors: [SIMD3<Float>] = []
        var index: [Int32] = []

        mutating func add(_ x: Double, _ y: Double, _ z: Double, _ k: Double) -> Int32 {
            // up is y in the scene; the light of a grey is not its number
            points.append(SIMD3(Float(x), Float(z), Float(-y)))
            let l = Float(pow(k, 2.2))
            colors.append(SIMD3(l, l, l))
            return Int32(points.count - 1)
        }
        mutating func quad(_ a: Int32, _ b: Int32, _ c: Int32, _ d: Int32) { index += [a, b, c, a, c, d] }

        /// A line on the ground or on a roof, as wide as it is asked.
        mutating func line(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ z: Double, _ w: Double, _ k: Double) {
            let d = b - a, l = max(1e-9, simd_length(d)), u = d / l * w, s = SIMD2(u.y, -u.x)
            quad(add((a - s - u).x, (a - s - u).y, z, k), add((a + s - u).x, (a + s - u).y, z, k), add((b + s + u).x, (b + s + u).y, z, k), add((b - s + u).x, (b - s + u).y, z, k))
        }
        /// One that stands.
        mutating func post(_ a: SIMD2<Double>, _ low: Double, _ high: Double, _ w: Double, _ k: Double) {
            for s in [SIMD2(w, 0), SIMD2(0, w)] {
                quad(add((a - s).x, (a - s).y, low, k), add((a + s).x, (a + s).y, low, k), add((a + s).x, (a + s).y, high, k), add((a - s).x, (a - s).y, high, k))
            }
        }

        func node(_ type: SCNGeometryPrimitiveType = .triangles, wide: CGFloat = 0) -> SCNNode {
            let positions = SCNGeometrySource(vertices: points.map { SCNVector3($0) })
            let tints = colors.withUnsafeBytes { SCNGeometrySource(data: Data($0), semantic: .color, vectorCount: colors.count, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<SIMD3<Float>>.stride) }
            let e = SCNGeometryElement(indices: index, primitiveType: type)
            if type == .point {
                e.pointSize = 1
                e.minimumPointScreenSpaceRadius = wide
                e.maximumPointScreenSpaceRadius = wide
            }
            let g = SCNGeometry(sources: [positions, tints], elements: [e]), m = SCNMaterial()
            m.lightingModel = .constant
            m.isDoubleSided = true
            m.diffuse.contents = NSColor.white
            g.materials = [m]
            return SCNNode(geometry: g)
        }
    }

    /// `room`: the size of the picture, in points.
    init?(_ ground: Ground, room: CGSize) {
        guard let device = Self.device else { return nil }
        outline = ground.outline
        renderer = SCNRenderer(device: device)
        high = ground.solids.map(\.high).max() ?? 0
        scene.background.contents = NSColor.black
        scene.rootNode.addChildNode(turning)
        let small = ground.blocks

        // the ground: a rounded square with its picture
        let r = Self.round, rim: [SIMD2<Double>] = [(1.0, -1.0, -90.0), (1, 1, 0), (-1, 1, 90), (-1, -1, 180)].flatMap { x, y, a in
            (0...16).map { i in
                let t = (a + Double(i) / 16 * 90) * .pi / 180
                return SIMD2(x * (1 - r) + cos(t) * r, y * (1 - r) + sin(t) * r)
            }
        }
        let top = [SCNVector3(0, 0, 0)] + rim.map { SCNVector3($0.x, 0, -$0.y) }
        let texture = [CGPoint(x: 0.5, y: 0.5)] + rim.map { CGPoint(x: ($0.x + 1) / 2, y: (1 - $0.y) / 2) }
        let fan = rim.indices.flatMap { i in [Int32(0), Int32(i + 1), Int32((i + 1) % rim.count + 1)] }
        let floor = SCNGeometry(sources: [SCNGeometrySource(vertices: top), SCNGeometrySource(textureCoordinates: texture)], elements: [SCNGeometryElement(indices: fan, primitiveType: .triangles)])
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.isDoubleSided = true
        m.diffuse.contents = ground.picture ?? NSColor.black
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        floor.materials = [m]
        turning.addChildNode(SCNNode(geometry: floor))

        var solid = Mesh(), light = Mesh(), dots = Mesh()
        // its sides, and the line around it
        for (a, b) in zip(rim, rim.dropFirst() + rim.prefix(1)) {
            solid.quad(solid.add(a.x, a.y, 0, 0), solid.add(b.x, b.y, 0, 0), solid.add(b.x, b.y, Self.deep, 0), solid.add(a.x, a.y, Self.deep, 0))
            light.line(a, b, 0.0015, 0.0045, 0.4)
            let o = 1.004
            light.line(a * o, b * o, Self.deep, 0.0045, 0.4)
        }
        for s in ground.solids {
            let (p, t) = Self.triangles(s.rings), first = solid.points.count
            for q in p { _ = solid.add(q.x, q.y, s.high, small ? 0.055 : 0.122) }
            solid.index += t.map { Int32($0 + first) }
            for (n, w) in s.rings.enumerated() {
                let way = (n == 0 ? 1.0 : -1) * (Self.area(w) < 0 ? -1 : 1)
                for (a, b) in zip(w, w.dropFirst() + w.prefix(1)) {
                    let d = b - a, l = simd_length(d)
                    if l < 1e-7 { continue }
                    let side = SIMD2(d.y, -d.x) / l * way, k = small ? 0.1 + 0.075 * (0.8 * side.x - 0.6 * side.y) : 0.05 + 0.05 * max(0, -side.x)
                    solid.quad(solid.add(a.x, a.y, s.low, k), solid.add(b.x, b.y, s.low, k), solid.add(b.x, b.y, s.high, k), solid.add(a.x, a.y, s.high, k))
                    if small {
                        light.line(a, b, s.high + 0.002, 0.0065, 0.72)
                    } else {
                        light.line(a, b, s.high + 0.0015, 0.0026, 0.5)
                        light.post(a, s.low, s.high, 0.0015, 0.28)
                    }
                }
            }
            if small {
                // dots at the same distance on all of the roofs
                let gap = 0.066, xs = s.rings[0].map(\.x), ys = s.rings[0].map(\.y)
                for j in Int(ys.min()! / gap)...max(Int(ys.min()! / gap), Int(ys.max()! / gap)) {
                    for i in Int(xs.min()! / gap)...max(Int(xs.min()! / gap), Int(xs.max()! / gap)) {
                        let q = SIMD2(Double(i) * gap, Double(j) * gap)
                        if Self.within(s.rings[0], q), !s.rings.dropFirst().contains(where: { Self.within($0, q) }) { dots.index.append(dots.add(q.x, q.y, s.high + 0.004, 0.75)) }
                    }
                }
            }
        }
        for e in ground.edges { for (a, b) in zip(e, e.dropFirst() + e.prefix(1)) { light.line(a, b, 0.004, 0.012, 0.97) } }
        turning.addChildNode(solid.node())
        turning.addChildNode(light.node())
        if !dots.points.isEmpty { turning.addChildNode(dots.node(.point, wide: 1.5)) }
        if ground.point != nil {
            // over the roof it is under
            let on = ground.solids.filter { Self.within($0.rings[0], .zero) }.map(\.high).max() ?? 0
            for (radius, color, order) in [(0.075, NSColor.black, 10), (0.048, NSColor.white, 11)] {
                let s = SCNNode(geometry: SCNSphere(radius: radius))
                s.geometry!.firstMaterial!.lightingModel = .constant
                s.geometry!.firstMaterial!.diffuse.contents = color
                s.geometry!.firstMaterial!.readsFromDepthBuffer = false
                s.renderingOrder = order
                s.position = SCNVector3(0, on + 0.02, 0)
                turning.addChildNode(s)
            }
        }

        // it keeps its size and its place while it turns: the room it takes in any direction
        let lean = 0.62, reach = (1 - r) * 2.0.squareRoot() + r
        let tall = 2 * reach * sin(lean) + (high - Self.deep) * cos(lean), w = room.width - 16, h = room.height - 14
        let scale = min(w / (2 * reach), h / tall)
        let eye = SCNCamera()
        eye.usesOrthographicProjection = true
        eye.orthographicScale = room.height / 2 / scale
        eye.zNear = 0.1
        eye.zFar = 20
        camera.camera = eye
        let look = SCNVector3(0, (high + Self.deep) / 2, 0), far = 6.0
        camera.position = SCNVector3(0, look.y + far * sin(lean), far * cos(lean))
        camera.look(at: look)
        scene.rootNode.addChildNode(camera)
        renderer.scene = scene
        renderer.pointOfView = camera
    }

    /// The square turned this much. Off the main thread.
    func picture(_ turn: Double, _ size: CGSize, scale: CGFloat) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        turning.eulerAngles.y = turn
        let i = renderer.snapshot(atTime: 0, with: CGSize(width: size.width * scale, height: size.height * scale), antialiasingMode: .multisampling4X)
        return i.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    /// A roof cut into triangles; a yard is joined to the outer ring first.
    private static func triangles(_ rings: [[SIMD2<Double>]]) -> ([SIMD2<Double>], [Int]) {
        var p = rings[0]
        if area(p) < 0 { p.reverse() }
        for hole in rings.dropFirst() where hole.count > 2 {
            let q = area(hole) > 0 ? hole.reversed() : hole
            var best = Double.infinity, a = 0, b = 0
            for (i, u) in p.enumerated() { for (j, w) in q.enumerated() where simd_distance_squared(u, w) < best { (best, a, b) = (simd_distance_squared(u, w), i, j) } }
            p = Array(p[...a]) + Array(q[b...]) + Array(q[...b]) + Array(p[a...])
        }
        var ix = Array(p.indices), out: [Int] = [], miss = 0, i = 0
        let turn = { (a: SIMD2<Double>, b: SIMD2<Double>, c: SIMD2<Double>) in (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }
        while ix.count > 3, miss < ix.count {
            let n = ix.count, a = p[ix[(i + n - 1) % n]], b = p[ix[i % n]], c = p[ix[(i + 1) % n]], t = turn(a, b, c)
            var ear = t >= 0
            if t > 0 {
                for k in ix {
                    let q = p[k]
                    if q == a || q == b || q == c { continue }
                    if turn(a, b, q) >= 0, turn(b, c, q) >= 0, turn(c, a, q) >= 0 { ear = false; break }
                }
            }
            if ear {
                if t > 0 { out += [ix[(i + n - 1) % n], ix[i % n], ix[(i + 1) % n]] }
                ix.remove(at: i % n)
                miss = 0
                if i >= ix.count { i = 0 }
            } else {
                i = (i + 1) % n
                miss += 1
            }
        }
        if ix.count == 3 { out += ix }
        return (p, out)
    }
}
