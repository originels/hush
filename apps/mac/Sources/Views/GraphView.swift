import AppKit
import SwiftUI

/// The investigation as a board.
/// - drag a card to move it; drag its ● handle onto another card to link them, or into the void to create a linked card
/// - double-click the background to add a card there, double-click a card to rename it (or open its file)
/// - click an arrow or its label to edit it; ⌫ deletes what is selected; scroll or drag the background to pan, ⌘-scroll or pinch to zoom
struct GraphView: View {
    @EnvironmentObject var store: VaultStore

    @State private var pan: CGSize = .zero
    @State private var panStart: CGSize?
    @State private var zoom: CGFloat = 1
    @State private var zoomStart: CGFloat?
    @State private var dragging: (UUID, CGSize)?
    @State private var linking: (from: UUID, to: CGPoint)?
    @State private var hovered: UUID?
    @State private var renaming: UUID?
    @State private var renameText = ""
    @State private var quickAdd: QuickAddRequest?
    @State private var viewSize: CGSize = .zero
    @State private var framed = false
    @State private var inside = false
    @State private var monitor: Any?
    @FocusState private var focused: Bool

    var body: some View {
        let nodes = visibleItems
        let pos = positions(for: nodes)
        let links = store.current?.tree.links ?? []
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                GridBackground(pan: pan, zoom: zoom)
                    .contentShape(Rectangle())
                    .gesture(backgroundDrag)
                    .gesture(SpatialTapGesture(count: 2, coordinateSpace: .named("graph")).onEnded { v in
                        if let l = hitLink(v.location, links: links, pos: pos, nodes: nodes) {
                            store.openLink(l)
                        } else {
                            quickAdd = QuickAddRequest(world: world(v.location), screen: v.location, linkFrom: nil)
                        }
                    }.exclusively(before: SpatialTapGesture(coordinateSpace: .named("graph")).onEnded { v in
                        focused = true
                        quickAdd = nil
                        renaming = nil
                        if let l = hitLink(v.location, links: links, pos: pos, nodes: nodes) {
                            store.selectedLink = l
                        } else {
                            store.selection = nil
                            store.selectedLink = nil
                        }
                    }))

                Group {
                    if store.selectedLink != nil {
                        // the selected arrow's dots flow; nothing animates otherwise
                        TimelineView(AnimationTimelineSchedule(minimumInterval: 1.0 / 30)) { tl in
                            edges(links: links, pos: pos, nodes: nodes,
                                  phase: CGFloat(tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000) * 0.9))
                        }
                    } else {
                        edges(links: links, pos: pos, nodes: nodes, phase: 0)
                    }
                }
                .allowsHitTesting(false)

                ForEach(nodes) { item in
                    if let r = rect(item.uuid, pos: pos, nodes: nodes) {
                        card(item, rect: r, pos: pos, nodes: nodes, links: links)
                    }
                }

                ForEach(links) { l in
                    if let g = geometry(l, pos: pos, nodes: nodes, links: links) {
                        EdgeLabel(label: l.label, selected: store.selectedLink == l, accent: edgeStyle(l, nodes: nodes).from) {
                            focused = true
                            store.selectedLink = l
                        } open: {
                            store.openLink(l)
                        }
                        .scaleEffect(max(0.72, min(zoom, 1.1)))
                        .position(g.mid)
                    }
                }

                ForEach(nodes) { item in
                    if showsHandle(item), let r = rect(item.uuid, pos: pos, nodes: nodes) {
                        LinkHandle(tint: item.tint)
                            .position(x: r.maxX, y: r.midY)
                            .gesture(handleDrag(item.uuid, pos: pos, nodes: nodes))
                            .onHover { if $0 { hovered = item.uuid } }
                            .help("Glisse vers une carte pour les relier, ou dans le vide pour créer une carte reliée")
                    }
                }

                if nodes.isEmpty && quickAdd == nil {
                    EmptyState(title: "Le tableau est vide",
                               detail: "Double-clique n'importe où pour ajouter une carte, ou glisse des fichiers ici.")
                        .allowsHitTesting(false)
                }

                if let q = quickAdd {
                    QuickAddPanel(request: q) { kind, title, entityType in
                        let u = store.addItem(kind: kind, title: title,
                                              url: kind == .link ? title : nil,
                                              entityType: entityType, at: q.world, linkFrom: q.linkFrom)
                        quickAdd = nil
                        store.selection = u
                        focused = true
                    } cancel: {
                        quickAdd = nil
                        focused = true
                    }
                    .position(x: min(max(q.screen.x + 130, 140), max(140, geo.size.width - 140)),
                              y: min(max(q.screen.y + 70, 80), max(80, geo.size.height - 80)))
                }

                HStack(alignment: .bottom) {
                    Text("Clic : sélectionner  ·  double-clic : ouvrir, ou ajouter dans le vide  ·  ● glisser : relier  ·  ⌫ : supprimer")
                        .font(.system(size: 10.5))
                        .foregroundColor(HushTheme.muted)
                        .padding(.horizontal, 10).frame(height: 26)
                        .background(Capsule().fill(Color.black.opacity(0.7)))
                    Spacer()
                    GraphControls(zoom: $zoom, fit: { fit(pos: pos, nodes: nodes, animated: true) }, arrange: { arrange(nodes: nodes, pos: pos, links: links) })
                }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            .coordinateSpace(name: "graph")
            .clipped()
            .gesture(MagnifyGesture()
                .onChanged { v in
                    let s = zoomStart ?? zoom
                    zoomStart = s
                    setZoom(s * v.magnification, around: CGPoint(x: geo.size.width / 2, y: geo.size.height / 2))
                }
                .onEnded { _ in zoomStart = nil })
            .onAppear {
                viewSize = geo.size
                if !framed { fit(pos: pos, nodes: nodes, animated: false); framed = true }
            }
            .onChange(of: geo.size) { _, s in viewSize = s }
            .onChange(of: store.currentInvestigation) { _, _ in
                framed = false
                fit(pos: positions(for: visibleItems), nodes: visibleItems, animated: false)
                framed = true
            }
        }
        .background(Color.black)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onDeleteCommand(perform: deleteSelection)
        .onExitCommand {
            if quickAdd != nil { quickAdd = nil } else if renaming != nil { renaming = nil } else {
                store.selection = nil
                store.selectedLink = nil
            }
        }
        .onHover { inside = $0 }
        .onAppear(perform: installScroll)
        .onDisappear {
            if let m = monitor { NSEvent.removeMonitor(m) }
            monitor = nil
        }
    }

    private func edges(links: [GraphLink], pos: [UUID: CGPoint], nodes: [Item], phase: CGFloat) -> some View {
        Canvas { ctx, _ in
                    for l in links {
                        guard let g = geometry(l, pos: pos, nodes: nodes, links: links) else { continue }
                        drawEdge(ctx, g, style: edgeStyle(l, nodes: nodes), phase: phase)
                    }
                    if let lk = linking, let a = rect(lk.from, pos: pos, nodes: nodes) {
                        let start = CGPoint(x: a.maxX, y: a.midY)
                        var p = Path()
                        p.move(to: start)
                        p.addCurve(to: lk.to, control1: CGPoint(x: start.x + 60, y: start.y), control2: CGPoint(x: lk.to.x - 60, y: lk.to.y))
                        ctx.stroke(p, with: .color(HushTheme.accent), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, dash: [0.001, 7.5]))
                        ctx.fill(Path(ellipseIn: CGRect(x: lk.to.x - 4, y: lk.to.y - 4, width: 8, height: 8)), with: .color(HushTheme.accent))
                    }
                }
    }

    // MARK: - Cards

    @ViewBuilder
    private func card(_ item: Item, rect r: CGRect, pos: [UUID: CGPoint], nodes: [Item], links: [GraphLink]) -> some View {
        let isTarget = linking.map { lk in lk.from != item.uuid && r.contains(lk.to) } ?? false
        GraphCard(item: item,
                  selected: store.selection == item.uuid,
                  hovered: hovered == item.uuid,
                  target: isTarget,
                  links: links.filter { $0.from == item.uuid || $0.to == item.uuid }.count,
                  renaming: renaming == item.uuid ? $renameText : nil,
                  commitRename: { commitRename(item) })
            .scaleEffect(zoom, anchor: .center)
            .frame(width: r.width, height: r.height)
            .position(x: r.midX, y: r.midY)
            .onHover { h in
                if h { hovered = item.uuid } else if hovered == item.uuid { hovered = nil }
            }
            .gesture(cardDrag(item, pos: pos, nodes: nodes))
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                renaming = nil
                store.openItem(item.uuid)
            })
            .simultaneousGesture(TapGesture().onEnded {
                focused = renaming == nil
                quickAdd = nil
                store.selection = item.uuid
            })
            .contextMenu {
                CardMenu(item: item, rename: {
                    renameText = item.title
                    renaming = item.uuid
                }, addLinked: {
                    let w = CGPoint(x: (pos[item.uuid]?.x ?? 0) + 280, y: pos[item.uuid]?.y ?? 0)
                    quickAdd = QuickAddRequest(world: w, screen: screen(w), linkFrom: item.uuid)
                })
            }
            .zIndex(store.selection == item.uuid || dragging?.0 == item.uuid ? 2 : 1)
    }

    private func showsHandle(_ item: Item) -> Bool {
        renaming != item.uuid && dragging == nil && (hovered == item.uuid || store.selection == item.uuid || linking?.from == item.uuid)
    }

    private func commitRename(_ item: Item) {
        let t = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        renaming = nil
        focused = true
        if !t.isEmpty && t != item.title { store.update(item.uuid, ["title": t]) }
    }

    private func deleteSelection() {
        guard renaming == nil, quickAdd == nil else { return }
        if let u = store.selection {
            store.delete(u)
        } else if let l = store.selectedLink {
            store.removeLink(l)
        }
    }

    // MARK: - Geometry

    /// Top-level items, plus anything linked.
    private var visibleItems: [Item] {
        let linked = Set((store.current?.tree.links ?? []).flatMap { [$0.from, $0.to] })
        return store.items.filter { $0.folder == nil || linked.contains($0.uuid) }
    }

    /// Saved positions, and free slots for the cards that have none yet.
    private func positions(for items: [Item]) -> [UUID: CGPoint] {
        let layout = store.current?.tree.layout ?? [:]
        var out: [UUID: CGPoint] = [:]
        var taken = layout.values.map { CGPoint(x: $0.x, y: $0.y) }
        var slot = 0
        for item in items {
            if let p = layout[item.uuid] {
                out[item.uuid] = CGPoint(x: p.x, y: p.y)
                continue
            }
            var c: CGPoint
            repeat {
                c = CGPoint(x: 160 + Double(slot % 4) * 270, y: 110 + Double(slot / 4) * 160)
                slot += 1
            } while taken.contains { abs($0.x - c.x) < 230 && abs($0.y - c.y) < 120 }
            taken.append(c)
            out[item.uuid] = c
        }
        return out
    }

    /// A card's frame on screen.
    private func rect(_ id: UUID, pos: [UUID: CGPoint], nodes: [Item]) -> CGRect? {
        guard var p = pos[id], let item = nodes.first(where: { $0.uuid == id }) else { return nil }
        if let (d, off) = dragging, d == id {
            p.x += off.width / zoom
            p.y += off.height / zoom
        }
        let s = GraphCard.size(item)
        let c = screen(p)
        return CGRect(x: c.x - s.width * zoom / 2, y: c.y - s.height * zoom / 2, width: s.width * zoom, height: s.height * zoom)
    }

    private func screen(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x * zoom + pan.width, y: p.y * zoom + pan.height)
    }

    private func world(_ s: CGPoint) -> CGPoint {
        CGPoint(x: (s.x - pan.width) / zoom, y: (s.y - pan.height) / zoom)
    }

    private func cardAt(_ s: CGPoint, pos: [UUID: CGPoint], nodes: [Item], except: UUID? = nil) -> UUID? {
        nodes.first { $0.uuid != except && (rect($0.uuid, pos: pos, nodes: nodes)?.contains(s) ?? false) }?.uuid
    }

    struct EdgeGeometry {
        let start: CGPoint
        let control: CGPoint
        let end: CGPoint
        var mid: CGPoint {
            CGPoint(x: 0.25 * start.x + 0.5 * control.x + 0.25 * end.x, y: 0.25 * start.y + 0.5 * control.y + 0.25 * end.y)
        }
    }

    /// From the border of one card to the border of the other; bent when two arrows go both ways.
    private func geometry(_ l: GraphLink, pos: [UUID: CGPoint], nodes: [Item], links: [GraphLink]) -> EdgeGeometry? {
        guard let a = rect(l.from, pos: pos, nodes: nodes), let b = rect(l.to, pos: pos, nodes: nodes) else { return nil }
        let ca = CGPoint(x: a.midX, y: a.midY), cb = CGPoint(x: b.midX, y: b.midY)
        let dx = cb.x - ca.x, dy = cb.y - ca.y
        let len = max(1, hypot(dx, dy))
        let bend: CGFloat = links.contains { $0.from == l.to && $0.to == l.from } ? 28 * zoom : 0
        let control = CGPoint(x: (ca.x + cb.x) / 2 - dy / len * bend, y: (ca.y + cb.y) / 2 + dx / len * bend)
        func exit(_ r: CGRect, from c: CGPoint, toward t: CGPoint, gap: CGFloat) -> CGPoint {
            let vx = t.x - c.x, vy = t.y - c.y
            let k = min((r.width / 2 + gap) / max(abs(vx), 0.001), (r.height / 2 + gap) / max(abs(vy), 0.001))
            return CGPoint(x: c.x + vx * min(k, 1), y: c.y + vy * min(k, 1))
        }
        return EdgeGeometry(start: exit(a, from: ca, toward: control, gap: 3 * zoom),
                            control: control,
                            end: exit(b, from: cb, toward: control, gap: 6 * zoom))
    }

    struct EdgeStyle {
        let from: Color
        let to: Color
        let opacity: Double
        let active: Bool
        let flowing: Bool
    }

    /// Dotted, coloured from one card's tint to the other's. Brighter around what is selected.
    private func edgeStyle(_ l: GraphLink, nodes: [Item]) -> EdgeStyle {
        let a = nodes.first { $0.uuid == l.from }?.tint ?? HushTheme.accent
        let b = nodes.first { $0.uuid == l.to }?.tint ?? HushTheme.accent
        if store.selectedLink == l { return EdgeStyle(from: a, to: b, opacity: 1, active: true, flowing: true) }
        if let s = store.selection, s == l.from || s == l.to {
            return EdgeStyle(from: a, to: b, opacity: 0.95, active: true, flowing: true)
        }
        let dim = store.selection != nil || store.selectedLink != nil
        return EdgeStyle(from: a, to: b, opacity: dim ? 0.3 : 0.85, active: false, flowing: false)
    }

    private func drawEdge(_ ctx: GraphicsContext, _ g: EdgeGeometry, style: EdgeStyle, phase: CGFloat) {
        var path = Path()
        path.move(to: g.start)
        path.addQuadCurve(to: g.end, control: g.control)
        let shade = GraphicsContext.Shading.linearGradient(
            Gradient(colors: [style.from.opacity(style.opacity), style.to.opacity(style.opacity)]),
            startPoint: g.start, endPoint: g.end)

        if style.active {
            // a soft halo under the dots
            ctx.stroke(path, with: .linearGradient(Gradient(colors: [style.from.opacity(0.14), style.to.opacity(0.14)]), startPoint: g.start, endPoint: g.end),
                       style: StrokeStyle(lineWidth: 9 * min(zoom, 1.2), lineCap: .round))
        }
        let dot = (style.active ? 2.8 : 2.3) * min(max(zoom, 0.6), 1.3)
        ctx.stroke(path, with: shade,
                   style: StrokeStyle(lineWidth: dot, lineCap: .round, dash: [0.001, dot * 3.2], dashPhase: style.flowing ? -phase * dot * 3.2 : 0))

        // ports: an open ring where it leaves, a full dot where it arrives
        let r1: CGFloat = 3.6 * min(max(zoom, 0.6), 1.3), r2: CGFloat = 4.2 * min(max(zoom, 0.6), 1.3)
        let ring = Path(ellipseIn: CGRect(x: g.start.x - r1, y: g.start.y - r1, width: 2 * r1, height: 2 * r1))
        ctx.fill(ring, with: .color(.black))
        ctx.stroke(ring, with: .color(style.from.opacity(style.opacity)), lineWidth: 1.4)
        let end = Path(ellipseIn: CGRect(x: g.end.x - r2, y: g.end.y - r2, width: 2 * r2, height: 2 * r2))
        ctx.fill(end, with: .color(style.to.opacity(style.opacity)))
        ctx.stroke(end, with: .color(.black), lineWidth: 1.5)
    }

    private func hitLink(_ s: CGPoint, links: [GraphLink], pos: [UUID: CGPoint], nodes: [Item]) -> GraphLink? {
        var best: (GraphLink, CGFloat)?
        for l in links {
            guard let g = geometry(l, pos: pos, nodes: nodes, links: links) else { continue }
            var prev = g.start
            for i in 1...24 {
                let t = CGFloat(i) / 24
                let p = CGPoint(x: (1 - t) * (1 - t) * g.start.x + 2 * (1 - t) * t * g.control.x + t * t * g.end.x,
                                y: (1 - t) * (1 - t) * g.start.y + 2 * (1 - t) * t * g.control.y + t * t * g.end.y)
                let d = distance(s, prev, p)
                if d < 7 && d < (best?.1 ?? .infinity) { best = (l, d) }
                prev = p
            }
        }
        return best?.0
    }

    private func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / max(0.001, dx * dx + dy * dy)))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    // MARK: - Gestures

    private var backgroundDrag: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                let s = panStart ?? pan
                panStart = s
                pan = CGSize(width: s.width + v.translation.width, height: s.height + v.translation.height)
            }
            .onEnded { _ in panStart = nil }
    }

    private func cardDrag(_ item: Item, pos: [UUID: CGPoint], nodes: [Item]) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("graph"))
            .onChanged { v in
                guard renaming != item.uuid else { return }
                if NSEvent.modifierFlags.contains(.option) || linking != nil {
                    linking = (item.uuid, v.location)
                } else {
                    dragging = (item.uuid, v.translation)
                }
            }
            .onEnded { v in
                if linking != nil {
                    finishLink(at: v.location, pos: pos, nodes: nodes)
                } else if let p = pos[item.uuid], dragging != nil {
                    dragging = nil
                    store.move(item.uuid, to: CGPoint(x: p.x + v.translation.width / zoom, y: p.y + v.translation.height / zoom))
                }
            }
    }

    private func handleDrag(_ id: UUID, pos: [UUID: CGPoint], nodes: [Item]) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("graph"))
            .onChanged { v in linking = (id, v.location) }
            .onEnded { v in finishLink(at: v.location, pos: pos, nodes: nodes) }
    }

    /// On a card: link and select the arrow to name it. In the void: a new card, already linked.
    private func finishLink(at s: CGPoint, pos: [UUID: CGPoint], nodes: [Item]) {
        guard let from = linking?.from else { return }
        linking = nil
        if let target = cardAt(s, pos: pos, nodes: nodes, except: from) {
            store.link(from, target, label: "")
            store.selectedLink = store.current?.tree.links.first { $0.from == from && $0.to == target }
        } else if let r = rect(from, pos: pos, nodes: nodes), hypot(s.x - r.maxX, s.y - r.midY) > 40 {
            quickAdd = QuickAddRequest(world: world(s), screen: s, linkFrom: from)
        }
    }

    // MARK: - View

    private func setZoom(_ z: CGFloat, around c: CGPoint) {
        let nz = min(2.5, max(0.3, z))
        let w = world(c)
        zoom = nz
        pan = CGSize(width: c.x - w.x * nz, height: c.y - w.y * nz)
    }

    private func fit(pos: [UUID: CGPoint], nodes: [Item], animated: Bool) {
        guard viewSize.width > 0, !nodes.isEmpty else { return }
        var minX = CGFloat.infinity, minY = CGFloat.infinity, maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
        for n in nodes {
            guard let p = pos[n.uuid] else { continue }
            let s = GraphCard.size(n)
            minX = min(minX, p.x - s.width / 2); maxX = max(maxX, p.x + s.width / 2)
            minY = min(minY, p.y - s.height / 2); maxY = max(maxY, p.y + s.height / 2)
        }
        let margin: CGFloat = 70
        let z = min(1.15, max(0.3, min((viewSize.width - 2 * margin) / max(1, maxX - minX), (viewSize.height - 2 * margin) / max(1, maxY - minY))))
        let change = {
            zoom = z
            pan = CGSize(width: viewSize.width / 2 - (minX + maxX) / 2 * z, height: viewSize.height / 2 - (minY + maxY) / 2 * z)
        }
        if animated { withAnimation(HushMotion.slide, change) } else { change() }
    }

    /// A small force layout: linked cards attract, all cards repel, everything is pulled to the middle.
    /// Repulsion counts the cards' real size, so they never end up on top of each other.
    private func arrange(nodes: [Item], pos: [UUID: CGPoint], links: [GraphLink]) {
        guard nodes.count > 1 else { return }
        let ids = nodes.map(\.uuid)
        var p = pos.filter { ids.contains($0.key) }
        let n = CGFloat(ids.count)
        let cx = p.values.map(\.x).reduce(0, +) / n, cy = p.values.map(\.y).reduce(0, +) / n
        // start from a circle in the current order, so the result does not depend on old overlaps
        for (i, id) in ids.enumerated() {
            let t = CGFloat(i) / n * 2 * .pi
            p[id] = CGPoint(x: cx + cos(t) * 140 * sqrt(n), y: cy + sin(t) * 90 * sqrt(n))
        }
        let ideal: CGFloat = 280
        let steps = 500
        for step in 0..<steps {
            var f: [UUID: CGVector] = Dictionary(uniqueKeysWithValues: ids.map { ($0, .zero) })
            for (i, a) in ids.enumerated() {
                for b in ids[(i + 1)...] {
                    var dx = p[a]!.x - p[b]!.x, dy = p[a]!.y - p[b]!.y
                    if abs(dx) < 0.01 && abs(dy) < 0.01 { dx = 1; dy = 1 }
                    // cards are wide: measure distance in a space squashed sideways
                    let d = max(10, hypot(dx * 0.62, dy))
                    // repulsion only reaches nearby cards, so lone cards stay close to the rest
                    guard d < ideal * 1.8 else { continue }
                    let rep = ideal * ideal / d * (1 - d / (ideal * 1.8))
                    f[a]!.dx += dx / d * rep; f[a]!.dy += dy / d * rep
                    f[b]!.dx -= dx / d * rep; f[b]!.dy -= dy / d * rep
                }
            }
            for l in links where f[l.from] != nil && f[l.to] != nil && l.from != l.to {
                // a spring with a rest length: linked cards sit a card-and-a-half apart, room for the label
                let dx = p[l.to]!.x - p[l.from]!.x, dy = p[l.to]!.y - p[l.from]!.y
                let d = max(1, hypot(dx * 0.62, dy))
                let pull = (d - 250) * 0.9
                f[l.from]!.dx += dx / d * pull; f[l.from]!.dy += dy / d * pull
                f[l.to]!.dx -= dx / d * pull; f[l.to]!.dy -= dy / d * pull
            }
            for a in ids {
                f[a]!.dx -= (p[a]!.x - cx) * 0.25
                f[a]!.dy -= (p[a]!.y - cy) * 0.4
            }
            let temp = 50 * (1 - CGFloat(step) / CGFloat(steps)) + 0.5
            for a in ids {
                let v = f[a]!
                let m = max(0.001, hypot(v.dx, v.dy))
                p[a]!.x += v.dx / m * min(m, temp)
                p[a]!.y += v.dy / m * min(m, temp)
            }
        }
        // last pass: push apart any two cards that still touch
        for _ in 0..<60 {
            for (i, a) in ids.enumerated() {
                for b in ids[(i + 1)...] {
                    let sa = GraphCard.size(nodes[i]), sb = GraphCard.size(nodes.first { $0.uuid == b }!)
                    let ox = (sa.width + sb.width) / 2 + 40 - abs(p[a]!.x - p[b]!.x)
                    let oy = (sa.height + sb.height) / 2 + 36 - abs(p[a]!.y - p[b]!.y)
                    guard ox > 0 && oy > 0 else { continue }
                    if ox / (sa.width + sb.width) < oy / (sa.height + sb.height) {
                        let s: CGFloat = p[a]!.x < p[b]!.x ? -1 : 1
                        p[a]!.x += s * ox / 2; p[b]!.x -= s * ox / 2
                    } else {
                        let s: CGFloat = p[a]!.y < p[b]!.y ? -1 : 1
                        p[a]!.y += s * oy / 2; p[b]!.y -= s * oy / 2
                    }
                }
            }
        }
        let snapped = p.mapValues { CGPoint(x: ($0.x / 10).rounded() * 10, y: ($0.y / 10).rounded() * 10) }
        withAnimation(HushMotion.slide) { store.moveMany(snapped) }
        fit(pos: snapped, nodes: nodes, animated: true)
    }

    private func installScroll() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            guard inside, quickAdd == nil else { return e }
            let mul: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 12
            if e.modifierFlags.contains(.command) {
                let c = CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)
                setZoom(zoom * (1 + e.scrollingDeltaY * mul * 0.006), around: c)
            } else {
                pan.width += e.scrollingDeltaX * mul
                pan.height += e.scrollingDeltaY * mul
            }
            return nil
        }
    }
}

// MARK: - Pieces

struct QuickAddRequest: Equatable {
    let world: CGPoint
    let screen: CGPoint
    let linkFrom: UUID?
}

struct GraphCard: View {
    let item: Item
    let selected: Bool
    let hovered: Bool
    let target: Bool
    let links: Int
    let renaming: Binding<String>?
    let commitRename: () -> Void
    @FocusState private var editing: Bool

    static let width: CGFloat = 216

    static func size(_ item: Item) -> CGSize {
        var h: CGFloat = 24 + 36
        if item.preview != nil { h += 8 + 30 }
        if item.caption != nil { h += 8 + 15 }
        return CGSize(width: width, height: h)
    }

    var body: some View {
        let tint = item.tint
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LinearGradient(colors: [tint.opacity(0.26), tint.opacity(0.1)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(tint.opacity(0.35), lineWidth: 0.75)
                    Image(systemName: item.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(tint)
                }
                .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.typeLabel.uppercased())
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.9)
                        .foregroundColor(tint.opacity(0.95))
                        .lineLimit(1)
                    if let renaming {
                        TextField("", text: renaming)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(HushTheme.text)
                            .focused($editing)
                            .onSubmit(commitRename)
                            .onAppear { editing = true }
                    } else {
                        Text(item.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(HushTheme.text)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 4) {
                    if item.starred == true {
                        Image(systemName: "star.fill").font(.system(size: 9)).foregroundColor(Color(hex: "#F5B544"))
                    }
                    if links > 0 {
                        Text("\(links)")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundColor(HushTheme.secondary)
                            .padding(.horizontal, 5).frame(minWidth: 16, minHeight: 15)
                            .background(Capsule().fill(Color.white.opacity(0.07)))
                            .help("\(links) lien\(links > 1 ? "s" : "")")
                    }
                }
            }
            if let p = item.preview {
                Text(p)
                    .font(.system(size: 11))
                    .foregroundColor(HushTheme.secondary)
                    .lineLimit(2)
                    .lineSpacing(1)
                    .frame(height: 30, alignment: .topLeading)
            }
            if let c = item.caption {
                HStack(spacing: 5) {
                    Image(systemName: item.url != nil ? "arrow.up.forward.square" : "lock.doc")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(c).lineLimit(1)
                }
                .font(.system(size: 10.5))
                .foregroundColor(HushTheme.muted)
                .frame(height: 15)
            }
        }
        .padding(12)
        .frame(width: Self.size(item).width, height: Self.size(item).height, alignment: .topLeading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: "#15171C"), Color(hex: "#0B0C10")], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(RadialGradient(colors: [tint.opacity(selected ? 0.2 : 0.11), .clear], center: .topLeading, startRadius: 0, endRadius: 170))
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(target ? tint : (selected ? tint.opacity(0.95) : (hovered ? Color.white.opacity(0.22) : .clear)),
                              style: StrokeStyle(lineWidth: selected || target ? 1.5 : 1, dash: target ? [5, 4] : []))
        )
        .shadow(color: .black.opacity(0.65), radius: 14, y: 8)
        .shadow(color: selected || target ? tint.opacity(0.35) : .clear, radius: 20)
        .scaleEffect(target ? 1.03 : 1)
        .animation(HushMotion.snap, value: selected)
        .animation(HushMotion.snap, value: hovered)
        .animation(HushMotion.snap, value: target)
        .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}

private struct LinkHandle: View {
    let tint: Color
    @State private var hover = false

    var body: some View {
        ZStack {
            Circle().fill(Color.black)
            Circle().strokeBorder(tint, lineWidth: 1.5)
            Circle().fill(tint).frame(width: hover ? 8 : 5, height: hover ? 8 : 5)
        }
        .frame(width: 16, height: 16)
        .frame(width: 28, height: 28)
        .contentShape(Circle())
        .onHover { hover = $0 }
        .animation(HushMotion.snap, value: hover)
    }
}

private struct EdgeLabel: View {
    let label: String
    let selected: Bool
    let accent: Color
    let tap: () -> Void
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        Group {
            if label.isEmpty {
                Circle()
                    .fill(Color.black)
                    .overlay(Circle().strokeBorder(selected ? HushTheme.text : Color.white.opacity(hover ? 0.6 : 0.3), lineWidth: 1))
                    .frame(width: hover || selected ? 10 : 7, height: hover || selected ? 10 : 7)
                    .frame(width: 20, height: 20)
            } else {
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(selected ? HushTheme.text : (hover ? HushTheme.body : HushTheme.secondary))
                    .lineLimit(1)
                    .padding(.horizontal, 9)
                    .frame(height: 21)
                    .background(Capsule().fill(Color(hex: "#0D0E12")))
                    .overlay(Capsule().strokeBorder(selected ? accent : Color.white.opacity(hover ? 0.22 : 0.12), lineWidth: selected ? 1.2 : 0.75))
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded(tap))
        .simultaneousGesture(TapGesture(count: 2).onEnded(open))
        .onHover { hover = $0 }
        .help("Clic : sélectionner la flèche · double-clic : la modifier")
        .animation(HushMotion.snap, value: hover)
    }
}

/// Created where you double-clicked: pick the kind, type, Enter.
private struct QuickAddPanel: View {
    let request: QuickAddRequest
    let create: (ItemKind, String, String?) -> Void
    let cancel: () -> Void

    @State private var kind: ItemKind = .entity
    @State private var entityType = "personne"
    @State private var text = ""
    @FocusState private var focus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                ForEach([ItemKind.entity, .text, .link], id: \.self) { k in
                    Button {
                        kind = k
                        focus = true
                    } label: {
                        Label(k.label, systemImage: k.symbol)
                            .font(.system(size: 11, weight: kind == k ? .semibold : .medium))
                            .foregroundColor(kind == k ? HushTheme.onPrimary : HushTheme.body)
                            .padding(.horizontal, 9).frame(height: 24)
                            .background(RoundedRectangle(cornerRadius: 7).fill(kind == k ? HushTheme.text : Color.white.opacity(0.05)))
                    }
                    .buttonStyle(.plain)
                }
            }
            if kind == .entity {
                Menu {
                    ForEach(EntityTypes.all, id: \.self) { t in
                        Button { entityType = t } label: { Label(EntityTypes.label(t), systemImage: EntityTypes.symbol(t)) }
                    }
                } label: {
                    Label(EntityTypes.label(entityType), systemImage: EntityTypes.symbol(entityType))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .font(.system(size: 11.5))
            }
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 10).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(HushTheme.accent.opacity(0.5), lineWidth: 1))
                .focused($focus)
                .onSubmit(submit)
                .onExitCommand(perform: cancel)
            Text(request.linkFrom == nil ? "Entrée pour ajouter · Échap pour annuler" : "Sera reliée à la carte d'origine · Entrée pour ajouter")
                .font(.system(size: 10)).foregroundColor(HushTheme.muted)
        }
        .padding(12)
        .frame(width: 260)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: "#101115")))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.7), radius: 24, y: 10)
        .onAppear { focus = true }
    }

    private var placeholder: String {
        switch kind {
        case .entity: "Nom, domaine, adresse…"
        case .link: "https://…"
        default: "Titre de la note"
        }
    }

    private func submit() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        create(kind, t, kind == .entity ? entityType : nil)
    }
}

struct CardMenu: View {
    @EnvironmentObject var store: VaultStore
    let item: Item
    var rename: (() -> Void)? = nil
    var addLinked: (() -> Void)? = nil

    var body: some View {
        Button("Ouvrir…") { store.openItem(item.uuid) }
        Divider()
        if let rename { Button("Renommer", action: rename) }
        if let addLinked { Button("Ajouter une carte reliée…", action: addLinked) }
        Menu("Couleur") {
            ForEach(CardColor.allCases) { c in
                Button(c.label) { store.update(item.uuid, ["color": c.rawValue]) }
            }
            Divider()
            Button("Par défaut") { store.update(item.uuid, ["color": ""]) }
        }
        if item.kind == .entity {
            Menu("Type") {
                ForEach(EntityTypes.all, id: \.self) { t in
                    Button(EntityTypes.label(t)) { store.update(item.uuid, ["entity_type": t]) }
                }
            }
        }
        Button(item.starred == true ? "Retirer l'étoile" : "Mettre en avant") { store.update(item.uuid, ["starred": !(item.starred ?? false)]) }
        let others = store.items.filter { $0.uuid != item.uuid && $0.kind != .folder }
        if !others.isEmpty {
            Menu("Relier à") {
                ForEach(others) { o in
                    Button(o.title) { store.link(item.uuid, o.uuid, label: "") }
                }
            }
        }
        if item.file != nil {
            Divider()
            Button("Ouvrir") { store.preview(item) }
            Button("Exporter…") { store.export(item) }
        }
        if let u = item.url, let url = URL(string: u) {
            Button("Ouvrir le lien dans le navigateur") { NSWorkspace.shared.open(url) }
        }
        let links = (store.current?.tree.links ?? []).filter { $0.from == item.uuid || $0.to == item.uuid }
        if !links.isEmpty {
            Menu("Retirer un lien") {
                ForEach(links) { l in
                    let other = store.item(l.from == item.uuid ? l.to : l.from)?.title ?? "?"
                    Button(l.label.isEmpty ? other : "\(l.label) · \(other)") { store.unlink(l.from, l.to) }
                }
            }
        }
        Divider()
        Button("Mettre à la corbeille", role: .destructive) { store.delete(item.uuid) }
    }
}

private struct GridBackground: View {
    let pan: CGSize
    let zoom: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let step = 24 * zoom
            guard step > 5 else { return }
            var x = pan.width.truncatingRemainder(dividingBy: step) - step
            var col = Int((-pan.width / step).rounded(.down)) - 1
            while x < size.width + step {
                var y = pan.height.truncatingRemainder(dividingBy: step) - step
                var row = Int((-pan.height / step).rounded(.down)) - 1
                while y < size.height + step {
                    let major = col % 5 == 0 && row % 5 == 0
                    let r: CGFloat = major ? 1.2 : 0.7
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)),
                             with: .color(Color.white.opacity(major ? 0.09 : 0.045)))
                    y += step
                    row += 1
                }
                x += step
                col += 1
            }
        }
    }
}

private struct GraphControls: View {
    @Binding var zoom: CGFloat
    let fit: () -> Void
    let arrange: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: arrange) {
                Label("Ranger", systemImage: "wand.and.stars").font(.system(size: 11, weight: .medium))
                    .foregroundColor(HushTheme.body).padding(.horizontal, 10).frame(height: 28)
            }
            .buttonStyle(.plain)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: "#0D0E12")))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.75))
            .help("Disposer les cartes automatiquement selon leurs liens")

            HStack(spacing: 0) {
                control("minus") { zoom = max(0.3, zoom / 1.2) }
                Text("\(Int(zoom * 100)) %").font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(HushTheme.secondary).frame(width: 46, height: 28)
                control("plus") { zoom = min(2.5, zoom * 1.2) }
                Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 16)
                control("arrow.up.left.and.arrow.down.right", action: fit).help("Tout voir")
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: "#0D0E12")))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.75))
        }
        .animation(HushMotion.snap, value: zoom)
    }

    private func control(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: { withAnimation(HushMotion.snap) { action() } }) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundColor(HushTheme.body).frame(width: 30, height: 28)
        }
        .buttonStyle(.plain)
    }
}
