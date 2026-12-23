import CoreGraphics
import Foundation

/// Ways to lay the cards out. Positions are the middles of the cards.
enum GraphLayout: CaseIterable {
    case grid, rows, down, across, radial

    var title: String {
        switch self {
        case .grid: tr("Grille")
        case .rows: tr("Rangées serrées")
        case .down: tr("Hiérarchie verticale")
        case .across: tr("Hiérarchie horizontale")
        case .radial: tr("Arbre en cercle")
        }
    }

    var symbol: String {
        switch self {
        case .grid: "square.grid.2x2"
        case .rows: "rectangle.grid.1x2"
        case .down, .across: "arrow.triangle.branch"
        case .radial: "point.3.connected.trianglepath.dotted"
        }
    }

    typealias Places = [UUID: CGPoint]

    func places(_ ids: [UUID], sizes: [UUID: CGSize], links: [GraphLink]) -> Places {
        switch self {
        case .grid: return Self.grid(ids, sizes)
        case .rows: return Self.rows(ids, sizes)
        case .down, .across, .radial:
            var parts: [Places] = [], alone: [UUID] = []
            let near = Self.neighbours(ids, links)
            for group in Self.groups(ids, near) {
                if group.count == 1 { alone.append(group[0]); continue }
                parts.append(self == .radial ? Self.radial(group, sizes, near) : Self.tree(group, sizes, near, links, across: self == .across))
            }
            if !alone.isEmpty { parts.append(Self.grid(alone, sizes)) }
            return Self.sideBySide(parts, sizes, stacked: self == .across)
        }
    }

    private static func grid(_ ids: [UUID], _ sizes: [UUID: CGSize]) -> Places {
        guard !ids.isEmpty else { return [:] }
        let cols = max(1, Int(ceil(sqrt(Double(ids.count)))))
        // each column and row is as large as its largest card
        var w = [CGFloat](repeating: 0, count: cols), h = [CGFloat](repeating: 0, count: (ids.count - 1) / cols + 1)
        for (i, id) in ids.enumerated() {
            w[i % cols] = max(w[i % cols], sizes[id]!.width)
            h[i / cols] = max(h[i / cols], sizes[id]!.height)
        }
        var out: Places = [:]
        for (i, id) in ids.enumerated() {
            let c = i % cols, r = i / cols
            out[id] = CGPoint(x: w[..<c].reduce(0, +) + CGFloat(c) * 50 + w[c] / 2, y: h[..<r].reduce(0, +) + CGFloat(r) * 50 + h[r] / 2)
        }
        return out
    }

    private static func rows(_ ids: [UUID], _ sizes: [UUID: CGSize]) -> Places {
        let gap: CGFloat = 24
        let area = ids.reduce(0) { $0 + (sizes[$1]!.width + gap) * (sizes[$1]!.height + gap) }
        let wide = max(sqrt(area) * 1.4, ids.map { sizes[$0]!.width }.max() ?? 0)
        var out: Places = [:]
        var x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0
        // cards of the same height together: no holes
        for id in ids.enumerated().sorted(by: { (sizes[$0.element]!.height, $1.offset) > (sizes[$1.element]!.height, $0.offset) }).map(\.element) {
            let s = sizes[id]!
            if x > 0 && x + s.width > wide { x = 0; y += tall + gap; tall = 0 }
            out[id] = CGPoint(x: x + s.width / 2, y: y + s.height / 2)
            x += s.width + gap
            tall = max(tall, s.height)
        }
        return out
    }

    private static func neighbours(_ ids: [UUID], _ links: [GraphLink]) -> [UUID: [UUID]] {
        var near = Dictionary(uniqueKeysWithValues: ids.map { ($0, [UUID]()) })
        for l in links where l.from != l.to && near[l.from] != nil && near[l.to] != nil {
            near[l.from]!.append(l.to)
            near[l.to]!.append(l.from)
        }
        return near
    }

    /// The cards that hold together, group by group.
    private static func groups(_ ids: [UUID], _ near: [UUID: [UUID]]) -> [[UUID]] {
        var seen = Set<UUID>(), out: [[UUID]] = []
        for id in ids where seen.insert(id).inserted {
            var g = [id], i = 0
            while i < g.count {
                for n in near[g[i]]! where seen.insert(n).inserted { g.append(n) }
                i += 1
            }
            out.append(g)
        }
        return out
    }

    /// Each card under the first one that leads to it.
    private static func forest(_ roots: [UUID], _ near: [UUID: [UUID]]) -> (children: [UUID: [UUID]], depth: [UUID: Int]) {
        var children: [UUID: [UUID]] = [:], depth = Dictionary(uniqueKeysWithValues: roots.map { ($0, 0) })
        var queue = roots, i = 0
        while i < queue.count {
            let a = queue[i]
            for n in near[a]! where depth[n] == nil {
                depth[n] = depth[a]! + 1
                children[a, default: []].append(n)
                queue.append(n)
            }
            i += 1
        }
        return (children, depth)
    }

    private static func tree(_ ids: [UUID], _ sizes: [UUID: CGSize], _ near: [UUID: [UUID]], _ links: [GraphLink], across: Bool) -> Places {
        let reached = Set(links.filter { $0.from != $0.to }.map(\.to))
        var roots = ids.filter { !reached.contains($0) }
        if roots.isEmpty { roots = [ids.max { near[$0]!.count < near[$1]!.count }!] }
        let (children, depth) = forest(roots, near)
        func breadth(_ id: UUID) -> CGFloat { across ? sizes[id]!.height : sizes[id]!.width }
        func thick(_ id: UUID) -> CGFloat { across ? sizes[id]!.width : sizes[id]!.height }
        var spans: [UUID: CGFloat] = [:]
        for id in ids.sorted(by: { depth[$0]! > depth[$1]! }) {
            spans[id] = max(breadth(id) + 40, (children[id] ?? []).reduce(0) { $0 + spans[$1]! })
        }
        var levels = [CGFloat](repeating: 0, count: (depth.values.max() ?? 0) + 1)
        for id in ids { levels[depth[id]!] = max(levels[depth[id]!], thick(id)) }
        var out: Places = [:]
        func put(_ id: UUID, _ start: CGFloat) {
            let d = depth[id]!, b = start + spans[id]! / 2
            let t = levels[..<d].reduce(0, +) + CGFloat(d) * 90 + levels[d] / 2
            out[id] = across ? CGPoint(x: t, y: b) : CGPoint(x: b, y: t)
            let kids = children[id] ?? []
            var at = b - kids.reduce(0) { $0 + spans[$1]! } / 2
            for k in kids { put(k, at); at += spans[k]! }
        }
        var at: CGFloat = 0
        for r in roots { put(r, at); at += spans[r]! }
        return out
    }

    private static func radial(_ ids: [UUID], _ sizes: [UUID: CGSize], _ near: [UUID: [UUID]]) -> Places {
        let root = ids.max { near[$0]!.count < near[$1]!.count }!
        let (children, depth) = forest([root], near)
        var leaves: [UUID: CGFloat] = [:]
        for id in ids.sorted(by: { depth[$0]! > depth[$1]! }) {
            leaves[id] = max(1, (children[id] ?? []).reduce(0) { $0 + leaves[$1]! })
        }
        // a circle long enough for the cards that stand on it
        var radius: [CGFloat] = [0]
        for d in 1...max(1, depth.values.max() ?? 1) {
            let around = ids.filter { depth[$0] == d }.reduce(0) { $0 + max(sizes[$1]!.width, sizes[$1]!.height) + 30 }
            radius.append(max(radius[d - 1] + 290, around / (2 * .pi)))
        }
        var out: Places = [:]
        func put(_ id: UUID, _ from: CGFloat, _ to: CGFloat) {
            let a = (from + to) / 2 - .pi / 2, r = radius[depth[id]!]
            out[id] = CGPoint(x: cos(a) * r, y: sin(a) * r)
            var at = from
            for k in children[id] ?? [] {
                let w = (to - from) * leaves[k]! / leaves[id]!
                put(k, at, at + w)
                at += w
            }
        }
        put(root, 0, 2 * .pi)
        return out
    }

    static func bounds(_ p: Places, _ sizes: [UUID: CGSize]) -> CGRect {
        p.reduce(CGRect.null) { r, e in
            let s = sizes[e.key] ?? .zero
            return r.union(CGRect(x: e.value.x - s.width / 2, y: e.value.y - s.height / 2, width: s.width, height: s.height))
        }
    }

    private static func sideBySide(_ parts: [Places], _ sizes: [UUID: CGSize], stacked: Bool) -> Places {
        var out: Places = [:], at: CGFloat = 0
        for p in parts {
            let b = bounds(p, sizes)
            for (id, c) in p {
                out[id] = CGPoint(x: c.x - b.minX + (stacked ? 0 : at), y: c.y - b.minY + (stacked ? at : 0))
            }
            at += (stacked ? b.height : b.width) + 90
        }
        return out
    }

    /// Pushes apart the cards that touch; those in `fixed` stay where they are.
    static func spread(_ places: Places, sizes: [UUID: CGSize], fixed: Set<UUID> = [], gap: CGFloat = 24) -> Places {
        var p = places
        let ids = places.keys.sorted { $0.uuidString < $1.uuidString }
        for _ in 0..<300 {
            var moved = false
            for (i, a) in ids.enumerated() {
                for b in ids[(i + 1)...] where !(fixed.contains(a) && fixed.contains(b)) {
                    let sa = sizes[a] ?? .zero, sb = sizes[b] ?? .zero
                    let ox = (sa.width + sb.width) / 2 + gap - abs(p[a]!.x - p[b]!.x)
                    let oy = (sa.height + sb.height) / 2 + gap - abs(p[a]!.y - p[b]!.y)
                    guard ox > 0.5 && oy > 0.5 else { continue }
                    moved = true
                    let ka: CGFloat = fixed.contains(a) ? 0 : (fixed.contains(b) ? 1 : 0.5)
                    if ox < oy {
                        let s: CGFloat = p[a]!.x < p[b]!.x ? -1 : 1
                        p[a]!.x += s * ox * ka; p[b]!.x -= s * ox * (1 - ka)
                    } else {
                        let s: CGFloat = p[a]!.y < p[b]!.y ? -1 : 1
                        p[a]!.y += s * oy * ka; p[b]!.y -= s * oy * (1 - ka)
                    }
                }
            }
            if !moved { break }
        }
        return p
    }
}
