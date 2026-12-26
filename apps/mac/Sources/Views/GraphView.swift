import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The investigation as a board.
/// - drag a card to move it; ⌥-drag it onto another card to link them, or into the void to create a linked card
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

    @State private var tool: GraphTool = .select
    @State private var selectedMark: String?
    /// The text, note or frame name being written; a new one is only saved once written.
    @State private var editingMark: GraphMark?
    @State private var markText = ""
    @State private var stroke: [CGPoint] = []
    @State private var framing: CGRect?
    @State private var markDrag: MarkDrag?
    @State private var resizing: (id: String, by: CGSize)?
    /// The value being changed, in its panel.
    @State private var valueEdit: ValueEdit?
    /// The rest of the panel is open.
    @State private var valueMore = false
    /// The card being resized, by how much on screen.
    @State private var cardResize: (id: UUID, by: CGSize)?
    @State private var adding: AddPlace?
    @State private var moreOpen = false

    /// The menu of a right-click.
    @State private var menu: GraphMenuRequest?
    /// Several cards and drawings held together.
    @State private var picked: Set<UUID> = []
    @State private var pickedMarks: Set<String> = []
    /// Only this card and those linked to it are lit.
    @State private var focusOn: UUID?
    /// The card whose details are beside the graph.
    @State private var details: Details?
    /// The file shown large.
    @State private var looking: UUID?
    @ObservedObject private var viewer = Viewer.shared
    /// When a button of a card was clicked: that click is not for the card.
    @State private var pressed = Date.distantPast
    @ObservedObject private var sights = Sights.shared
    /// The card a link is being drawn from; the next click gives the other end.
    @State private var connecting: UUID?
    @State private var picking: Picking?
    @State private var clearing = false
    @State private var copied: CopiedStyle?
    @State private var notice: Notice?
    /// The graph in the window.
    @State private var frame: CGRect = .zero
    @AppStorage("graphMinimap") private var showsMap = true
    /// The sidebar floats over one edge: panels keep clear of it.
    private let side = SidebarPlace()

    struct Details: Equatable {
        let item: UUID
        let writing: Bool
    }

    private var covered: Bool { looking != nil || viewer.large != nil }

    enum Picking { case board, everything, files }

    struct CopiedStyle {
        let color: String
        let size: CGSize?
    }

    struct Notice: Equatable {
        let id = UUID()
        let text: String
        let item: UUID?
    }

    /// A mark being moved; a frame takes what is inside along.
    struct MarkDrag {
        var by: CGSize
        let marks: Set<String>
        let cards: Set<UUID>
    }

    struct ValueEdit: Identifiable {
        let id = UUID()
        let item: UUID
        /// The detail's name; none for the address of a link.
        let name: String?
        let change: ValuePanel.Change?
        let opened = Date()
    }

    struct AddPlace: Identifiable {
        let id = UUID()
        let at: CGPoint
    }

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
                        valueEdit = nil
                        commitMark()
                        selectedMark = nil
                        moreOpen = false
                        if picking != .board { picking = nil }
                        unpick()
                        if let l = hitLink(v.location, links: links, pos: pos, nodes: nodes) {
                            store.selectedLink = l
                        } else {
                            store.selection = nil
                            store.selectedLink = nil
                        }
                    }))

                marksLayer(marks.filter(\.isBehind), pos: pos, nodes: nodes).opacity(focusOn == nil ? 1 : 0.14)

                Group {
                    if store.selectedLink != nil {
                        // light runs along the selected arrow; nothing animates otherwise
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
                        .opacity(isLit(l) ? 1 : 0.12)
                        .position(g.mid)
                    }
                }

                ForEach(nodes) { item in
                    if store.selection == item.uuid && renaming == nil && dragging == nil && !isLocked(item.uuid), let r = rect(item.uuid, pos: pos, nodes: nodes) {
                        let g = CardGrip.side(zoom)
                        CardGrip(tint: item.tint, zoom: zoom)
                            .help("Glisse pour agrandir la carte, double-clic pour sa taille d'origine")
                            .position(x: r.maxX - g / 2, y: r.maxY - g / 2)
                            .gesture(gripDrag(item, pos: pos))
                            .simultaneousGesture(TapGesture(count: 2).onEnded { resetSize(item, pos: pos) })
                            .zIndex(2.5)
                    }
                }

                // cards take 1 and 2: what follows goes over them
                marksLayer(marks.filter { !$0.isBehind }, pos: pos, nodes: nodes).opacity(focusOn == nil ? 1 : 0.14).zIndex(3)
                resizeHandle.zIndex(4)

                if tool != .select { toolLayer(pos: pos, nodes: nodes).zIndex(5) }
                if connecting != nil { connectLayer(pos: pos, nodes: nodes).zIndex(6) }

                if nodes.isEmpty && marks.isEmpty && tool == .select && quickAdd == nil {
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
                    .position(x: min(max(q.screen.x + 130, side.left + 140), max(side.left + 140, geo.size.width - side.right - 140)),
                              y: min(max(q.screen.y + 70, 80), max(80, geo.size.height - 80)))
                    .zIndex(10)
                }

                if let v = valueEdit, let item = nodes.first(where: { $0.uuid == v.item }), let r = rect(v.item, pos: pos, nodes: nodes) {
                    let y = r.minY + (GraphCard.bottom(of: v.name, item, faces(item)) - 2) * zoom
                    let tall: CGFloat = valueMore ? 455 : 195
                    let low = max(8, geo.size.height - tall)
                    // no room under the value: beside the card, not over it
                    let under = r.maxX - 45 * zoom, right = r.maxX + 14
                    let beside = right + ValuePanel.width + 8 <= geo.size.width - side.right ? right : r.minX - ValuePanel.width - 14
                    let x = y <= low ? under : beside
                    ValuePanel(item: item, name: v.name, history: v.change, face: faces(item)[v.name ?? ""] ?? ValueFace(), more: $valueMore, link: link(item, v.name), cardOf: ipCard(item, v.name)) { f in
                        if f.hidden == true { valueEdit = nil; focused = true }
                        store.setFace(item.uuid, v.name ?? "", f)
                    } done: { value in
                        valueEdit = nil
                        focused = true
                        if let value { saveValue(item, v.name, value) }
                    } remove: {
                        valueEdit = nil
                        focused = true
                        saveValue(item, v.name, nil)
                    }
                    .id(v.id)
                    .offset(x: min(max(x, side.left + 8), max(side.left + 8, geo.size.width - side.right - ValuePanel.width - 8)),
                            y: min(max(y, 8), low))
                    .zIndex(30)
                }

                HStack(alignment: .bottom) {
                    GraphZoomBar(zoom: zoom, map: $showsMap, finding: picking == .board) { k in
                        withAnimation(HushMotion.snap) {
                            setZoom(k.map { zoom * $0 } ?? 1, around: CGPoint(x: viewSize.width / 2, y: viewSize.height / 2))
                        }
                    } fit: {
                        fit(pos: pos, nodes: nodes, animated: true)
                    } find: {
                        picking = picking == .board ? nil : .board
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 8) {
                        if showsMap && !nodes.isEmpty {
                            GraphMinimap(cards: nodes.compactMap { n in
                                pos[n.uuid].map { p in
                                    let s = cardSize(n)
                                    return (CGRect(x: p.x - s.width / 2, y: p.y - s.height / 2, width: s.width, height: s.height), n.tint)
                                }
                            }, view: CGRect(origin: world(.zero), size: CGSize(width: viewSize.width / zoom, height: viewSize.height / zoom))) { look(at: $0) }
                        }
                        GraphUndoBar(canUndo: store.canUndo, canRedo: store.canRedo, undo: stepBack, redo: stepForward)
                    }
                }
                .padding(10)
                .padding(side.side.edge, side.lane)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .zIndex(8)

                GraphToolbar(tool: $tool, open: $moreOpen,
                             addEntity: { adding = AddPlace(at: freePlace(pos: pos, nodes: nodes)) },
                             attach: { picking = .files })
                    .padding(.top, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .zIndex(moreOpen ? 26 : 20)

                underBar(pos: pos, nodes: nodes)
                    .padding(.top, 70)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .zIndex(21)

                if let d = details, let item = store.item(d.item) {
                    GraphDetails(item: item, writing: d.writing, edit: { edit(item, $0) }) { u in
                        reveal(u)
                        details = Details(item: u, writing: false)
                    } close: {
                        details = nil
                        focused = true
                    }
                    .id("\(d.item)\(d.writing)")
                    .padding(.top, 66).padding(.horizontal, 10).padding(.bottom, 48)
                    // across from the sidebar
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: side.side.edge == .trailing ? .leading : .trailing)
                    .transition(.opacity)
                    .zIndex(25)
                }

                if let m = menu {
                    // a click anywhere else closes the menu
                    Color.clear.contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onEnded { _ in menu = nil })
                        .zIndex(39)
                    Group {
                        if let item = nodes.first(where: { $0.uuid == m.item }) {
                            GraphMenuPanel(kicker: item.shownType, title: item.title, groups: cardMenu(item, pos: pos, nodes: nodes), at: m.at, room: CGSize(width: geo.size.width - side.right, height: geo.size.height),
                                           color: item.color, paint: { store.update(item.uuid, ["color": $0]) }) { menu = nil }
                        } else {
                            GraphMenuPanel(kicker: tr("Topologie"), groups: boardMenu(at: m.at, pos: pos, nodes: nodes, links: links), at: m.at, room: CGSize(width: geo.size.width - side.right, height: geo.size.height)) { menu = nil }
                        }
                    }
                    .id(m.id)
                    .zIndex(40)
                }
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
            // the cards step aside for the sidebar
            .onChange(of: side.left) { old, new in withAnimation(HushMotion.slide) { pan.width += new - old } }
            .onChange(of: geo.frame(in: .global), initial: true) { _, f in frame = f }
            .onChange(of: store.currentInvestigation) { _, _ in
                unpick()
                looking = nil
                viewer.leave()
                store.revealed = []
                menu = nil; focusOn = nil; details = nil; connecting = nil; linking = nil; picking = nil; notice = nil
                framed = false
                fit(pos: positions(for: visibleItems), nodes: visibleItems, animated: false)
                framed = true
            }
        }
        .background(Color.black)
        .overlay {
            if looking != nil {
                QuickLookOverlay(files: visibleItems.filter { $0.file != nil }, current: $looking, beside: (side.left, side.right))
                    .background(PreviewKeys(handle: previewKey))
            }
        }
        .modifier(LargeView())
        .onDisappear { viewer.leave() }
        .onChange(of: viewer.large == nil) { _, closed in if closed { focused = true } }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onDeleteCommand(perform: deleteSelection)
        .onKeyPress(characters: .letters, phases: .down) { press in
            guard press.modifiers.isEmpty, quickAdd == nil, renaming == nil, valueEdit == nil, editingMark == nil, menu == nil, connecting == nil, !isTyping else { return .ignored }
            // N is also the sticky note: with a card selected, it takes its neighbours
            if press.characters.lowercased() == "n", let u = store.selection ?? picked.first {
                pickNeighbours(of: u)
                return .handled
            }
            guard let t = GraphTool.allCases.first(where: { String($0.key) == press.characters.lowercased() }) else { return .ignored }
            tool = t
            return .handled
        }
        .onKeyPress(characters: .decimalDigits, phases: .down) { press in
            guard press.characters == "0", renaming == nil, valueEdit == nil, editingMark == nil, quickAdd == nil, !isTyping else { return .ignored }
            fit(pos: pos, nodes: nodes, animated: true)
            return .handled
        }
        .confirmationDialog(tr("Vider le graphe ?"), isPresented: $clearing, titleVisibility: .visible) {
            Button(tr("Vider le graphe"), role: .destructive) {
                // a picture is a file too: without its frame it would come back as a card
                let cards = Array(Set(nodes.map(\.uuid)).union(marks.compactMap(\.item)))
                unpick()
                details = nil
                store.clear(cards: cards, marks: marks.map(\.id))
            }
            Button(tr("Annuler"), role: .cancel) {}
        } message: {
            Text(verbatim: tr("Les cartes affichées vont à la corbeille et les dessins sont effacés. L'historique garde l'état d'avant."))
        }
        .task(id: notice) {
            guard notice != nil else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { notice = nil }
        }
        .onChange(of: tool) { _, _ in
            commitMark()
            quickAdd = nil
            focused = editingMark == nil
        }
        .onChange(of: store.selection) { _, s in if s != nil { selectedMark = nil } }
        .onChange(of: store.selectedLink) { _, l in if l != nil { selectedMark = nil } }
        .onChange(of: store.toShow, initial: true) { _, u in if u != nil { showAsked() } }
        .sheet(item: $adding) { place in CardSheet(at: place.at) }
        .onExitCommand {
            if menu != nil { menu = nil } else if connecting != nil { connecting = nil; linking = nil } else if picking != nil { picking = nil } else if valueEdit != nil { valueEdit = nil } else if moreOpen { moreOpen = false } else if tool != .select { tool = .select } else if selectedMark != nil { selectedMark = nil } else if quickAdd != nil { quickAdd = nil } else if renaming != nil { renaming = nil } else if !picked.isEmpty || !pickedMarks.isEmpty { unpick() } else if focusOn != nil { focusOn = nil } else if details != nil { details = nil } else {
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
                    if let lk = linking, let g = pulled(lk.from, to: lk.to, pos: pos, nodes: nodes, links: links) {
                        let target = cardAt(lk.to, pos: pos, nodes: nodes, except: lk.from)
                        let from = nodes.first { $0.uuid == lk.from }?.tint ?? HushTheme.accent
                        let to = target.flatMap { t in nodes.first { $0.uuid == t }?.tint } ?? from
                        drawEdge(ctx, g, style: EdgeStyle(from: from, to: to, opacity: 1, active: true), phase: 0)
                    }
                }
    }

    // MARK: - Cards

    @ViewBuilder
    private func card(_ item: Item, rect r: CGRect, pos: [UUID: CGPoint], nodes: [Item], links: [GraphLink]) -> some View {
        let isTarget = linking.map { lk in lk.from != item.uuid && r.contains(lk.to) } ?? false
        GraphCard(item: item,
                  size: cardSize(item),
                  edits: store.edits[item.uuid] ?? 0,
                  selected: store.selection == item.uuid || picked.contains(item.uuid),
                  hovered: hovered == item.uuid,
                  target: isTarget,
                  locked: isLocked(item.uuid),
                  links: links.filter { $0.from == item.uuid || $0.to == item.uuid }.count,
                  renaming: renaming == item.uuid ? $renameText : nil,
                  faces: faces(item),
                  inside: item.kind == .folder ? inside(item) : nil,
                  editValue: { edit(item, $0) },
                  showAll: {
                      for (name, f) in faces(item) where f.hidden == true {
                          var f = f
                          f.hidden = nil
                          store.setFace(item.uuid, name, f)
                      }
                  },
                  commitRename: { commitRename(item) },
                  play: { look(large: item.uuid) },
                  views: views(item),
                  trip: sights.of(item, faces(item))?.first(where: \.isTrip),
                  look: { line in
                      viewer.look(item.uuid, line)
                      read(item.uuid)
                  },
                  visit: { link, line in
                      viewer.visit(item.uuid, line, link, store)
                      read(item.uuid)
                  })
            .scaleEffect(zoom, anchor: .center)
            .frame(width: r.width, height: r.height)
            .opacity(isLit(item.uuid) ? 1 : 0.14)
            .onHover { h in
                if h { hovered = item.uuid } else if hovered == item.uuid { hovered = nil }
            }
            .position(x: r.midX, y: r.midY)
            .gesture(cardDrag(item, pos: pos, nodes: nodes))
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                guard valueEdit == nil, !covered else { return }
                renaming = nil
                store.openItem(item.uuid)
            })
            .simultaneousGesture(TapGesture().onEnded {
                // this very click may have opened the panel, which takes the keyboard
                if let v = valueEdit {
                    if Date().timeIntervalSince(v.opened) < 0.2 { return }
                    valueEdit = nil
                }
                focused = renaming == nil
                quickAdd = nil
                if NSEvent.modifierFlags.contains(.shift) {
                    if let s = store.selection { picked.insert(s) }
                    store.selection = nil
                    picked.formSymmetricDifference([item.uuid])
                    return
                }
                unpick()
                store.selection = item.uuid
                // its buttons and its preview have their own use; they may speak after this
                DispatchQueue.main.async {
                    guard Date().timeIntervalSince(pressed) > 0.3, !covered, valueEdit == nil, renaming == nil else { return }
                    read(item.uuid)
                }
            })
            .accessibilityAction(.showMenu) { menu = GraphMenuRequest(at: CGPoint(x: r.midX, y: r.midY), item: item.uuid) }
            .zIndex(store.selection == item.uuid || dragging?.0 == item.uuid ? 2 : 1)
    }

    /// How many files a folder holds, in its own folders too, and what they weigh.
    private func inside(_ folder: Item) -> FolderSum {
        var sum = FolderSum(), seen: Set<UUID> = [], next = [folder.uuid]
        let held = Dictionary(grouping: store.items.filter { $0.folder != nil }) { $0.folder! }
        while let f = next.popLast() {
            guard seen.insert(f).inserted else { continue }
            for i in held[f] ?? [] {
                if i.kind == .folder { next.append(i.uuid) }
                if let file = i.file {
                    sum.files += 1
                    sum.bytes += file.size
                }
            }
        }
        return sum
    }

    /// The size on the graph: given by hand, or the one the content asks for.
    private func cardSize(_ item: Item) -> CGSize {
        let base = store.current?.tree.cardSizes[item.uuid] ?? GraphCard.size(item, faces(item))
        guard let z = cardResize, z.id == item.uuid else { return base }
        return CGSize(width: max(GraphCard.least.width, base.width + z.by.width / zoom),
                      height: max(GraphCard.least.height, base.height + z.by.height / zoom))
    }

    // MARK: Maps and sites

    /// The lines that have a map to show in the panel, with whether it is there.
    private func views(_ item: Item) -> [String: Bool] {
        guard item.kind == .entity, let all = sights.of(item, faces(item)) else { return [:] }
        let on = details?.item == item.uuid && viewer.site == nil ? viewer.sight(item, all)?.line : nil
        return Dictionary(all.filter(\.canShow).map { ($0.line, $0.line == on) }) { a, _ in a }
    }

    /// Opens the panel of a card, across from the sidebar.
    private func read(_ u: UUID) {
        pressed = .now
        quickAdd = nil
        valueEdit = nil
        store.selection = u
        withAnimation(HushMotion.snap) { details = Details(item: u, writing: false) }
        uncover(u)
    }

    private func edit(_ item: Item, _ name: String?) {
        quickAdd = nil
        renaming = nil
        store.selection = item.uuid
        valueMore = false
        valueEdit = ValueEdit(item: item.uuid, name: name, change: valueHistory(item, name))
    }

    /// The page a value leads to.
    private func link(_ item: Item, _ name: String?) -> WebLink? {
        guard faces(item)[name ?? ""]?.masked != true else { return nil }
        guard let name else { return item.url.flatMap { WebLink($0, expected: true) } }
        return item.fields?.first { $0.name == name }.flatMap(FieldCatalog.web)
    }

    /// The card to make of an IP address that is only a detail.
    private func ipCard(_ item: Item, _ name: String?) -> (() -> Void)? {
        guard let name, EntityTypes.kind(item.entityType)?.key != "ip", faces(item)[name]?.masked != true,
              let ip = item.fields?.first(where: { $0.name == name })?.value.trimmingCharacters(in: .whitespaces), IPBook.look(ip) != nil else { return nil }
        return {
            let nodes = visibleItems, at = freePlace(pos: positions(for: nodes), nodes: nodes)
            valueEdit = nil
            store.addItem(kind: .entity, title: ip, entityType: "ip", fields: IPBook.details(ip).map { ["name": $0.name, "value": $0.value] }, at: at, linkFrom: item.uuid)
        }
    }

    /// Once it is sure that no second click comes: the panel does not hide the card that was clicked.
    private func uncover(_ u: UUID) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let nodes = visibleItems
            guard details?.item == u, store.opened == nil, dragging == nil, let r = rect(u, pos: positions(for: nodes), nodes: nodes) else { return }
            let room = GraphDetails.width + 26, left = side.side.edge == .trailing
            let by = left ? max(0, room - r.minX) : min(0, viewSize.width - room - r.maxX)
            if by != 0 { withAnimation(HushMotion.slide) { pan.width += by } }
        }
    }

    /// The corner pulls while the top left stays where it is.
    private func gripDrag(_ item: Item, pos: [UUID: CGPoint]) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("graph"))
            .onChanged { v in cardResize = (item.uuid, v.translation) }
            .onEnded { _ in
                let new = cardSize(item)
                cardResize = nil
                setSize(item, new, new, pos: pos)
            }
    }

    private func resetSize(_ item: Item, pos: [UUID: CGPoint]) {
        guard store.current?.tree.cardSizes[item.uuid] != nil else { return }
        setSize(item, nil, GraphCard.size(item, faces(item)), pos: pos)
    }

    private func setSize(_ item: Item, _ saved: CGSize?, _ new: CGSize, pos: [UUID: CGPoint]) {
        guard let p = pos[item.uuid] else { return }
        let old = cardSize(item)
        store.resizeCard(item.uuid, saved, at: CGPoint(x: p.x + (new.width - old.width) / 2, y: p.y + (new.height - old.height) / 2))
    }

    private func faces(_ item: Item) -> [String: ValueFace] { store.current?.tree.faces[item.uuid] ?? [:] }

    /// Changes a detail, or the address of a link when there is no name; no value: removes it.
    private func saveValue(_ item: Item, _ name: String?, _ value: String?) {
        guard let now = store.item(item.uuid) else { return }
        if value == nil, faces(item)[name ?? ""] != nil { store.setFace(item.uuid, name ?? "", ValueFace()) }
        guard let name else { return store.update(item.uuid, ["url": value]) }
        var list = now.fields ?? []
        if let i = list.firstIndex(where: { $0.name == name }) {
            if let value { list[i].value = value } else { list.remove(at: i) }
        }
        store.update(item.uuid, ["fields": list.map { ["name": $0.name, "value": $0.value] }])
    }

    /// The last change of a value: what it was, by whom and when. None if it never changed.
    private func valueHistory(_ item: Item, _ name: String?) -> ValuePanel.Change? {
        func value(_ i: Item?) -> String? {
            guard let name else { return i?.url }
            return i?.fields?.first { $0.name == name }?.value
        }
        let list = store.itemHistory(item.uuid)
        for (now, before) in zip(list, list.dropFirst()) where value(now.1) != value(before.1) {
            return .init(before: value(before.1), author: now.0.signedBy, date: now.0.date)
        }
        return nil
    }

    private func commitRename(_ item: Item) {
        let t = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        renaming = nil
        focused = true
        if !t.isEmpty && t != item.title { store.update(item.uuid, ["title": t]) }
    }

    private func deleteSelection() {
        guard renaming == nil, quickAdd == nil, editingMark == nil, valueEdit == nil else { return }
        if !picked.isEmpty || !pickedMarks.isEmpty {
            let cards = picked.filter { !isLocked($0) && store.item($0) != nil }, drawn = pickedMarks
            unpick()
            store.clear(cards: Array(cards), marks: Array(drawn))
        } else if let m = selectedMark {
            selectedMark = nil
            store.writeMarks(remove: [m])
        } else if let u = store.selection {
            if isLocked(u) { return NSSound.beep() }
            store.delete(u)
        } else if let l = store.selectedLink {
            store.removeLink(l)
        }
    }

    // MARK: - Tools and what they draw

    /// What is drawn on the graph, with the one being written.
    private var marks: [GraphMark] {
        let saved = store.current?.tree.board ?? []
        guard let e = editingMark, !saved.contains(where: { $0.id == e.id }) else { return saved }
        return saved + [e]
    }

    private func markRect(_ m: GraphMark) -> CGRect {
        var r = CGRect(origin: screen(m.rect.origin), size: CGSize(width: m.w * zoom, height: m.h * zoom))
        if let d = markDrag, d.marks.contains(m.id) { r = r.offsetBy(dx: d.by.width, dy: d.by.height) }
        if let z = resizing, z.id == m.id {
            let w = max(80 * zoom, r.width + z.by.width)
            r.size = CGSize(width: w, height: max(50 * zoom, r.height + z.by.height))
        }
        return r
    }

    private func marksLayer(_ list: [GraphMark], pos: [UUID: CGPoint], nodes: [Item]) -> some View {
        ForEach(list) { m in
            let r = markRect(m)
            MarkView(mark: m, zoom: zoom, selected: selectedMark == m.id || pickedMarks.contains(m.id),
                     editing: editingMark?.id == m.id ? $markText : nil, commit: commitMark,
                     done: { commitMark(); focused = true })
                .frame(width: r.width, height: r.height)
                .position(x: r.midX, y: r.midY)
                .gesture(markMove(m, pos: pos, nodes: nodes))
                .simultaneousGesture(TapGesture(count: 2).onEnded { edit(m) })
                .simultaneousGesture(TapGesture().onEnded { select(m) })
                .contextMenu {
                    if m.hasText { Button(tr("Modifier le texte")) { edit(m) } }
                    Menu(tr("Couleur")) {
                        ForEach(CardColor.allCases) { c in
                            Button(c.label) { recolor(m, c.rawValue) }
                        }
                        Divider()
                        Button(tr("Par défaut")) { recolor(m, nil) }
                    }
                    Divider()
                    Button(tr("Supprimer"), role: .destructive) {
                        selectedMark = nil
                        store.writeMarks(remove: [m.id])
                    }
                }
        }
    }

    /// The corner that resizes the selected note or frame.
    @ViewBuilder
    private var resizeHandle: some View {
        if let m = marks.first(where: { $0.id == selectedMark }), m.resizes, editingMark == nil {
            let r = markRect(m)
            RoundedRectangle(cornerRadius: 3).fill(Color.black)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(HushTheme.accent, lineWidth: 1.5))
                .frame(width: 10, height: 10)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
                .pointerStyle(.frameResize(position: .bottomTrailing))
                .position(x: r.maxX, y: r.maxY)
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("graph"))
                    .onChanged { v in resizing = (m.id, v.translation) }
                    .onEnded { _ in
                        let size = markRect(m).size
                        resizing = nil
                        var n = m
                        n.w = size.width / zoom
                        n.h = size.height / zoom
                        store.writeMarks(put: [n])
                    })
        }
    }

    private func select(_ m: GraphMark) {
        guard editingMark?.id != m.id else { return }
        commitMark()
        focused = true
        quickAdd = nil
        moreOpen = false
        store.selection = nil
        store.selectedLink = nil
        unpick()
        selectedMark = m.id
    }

    private func edit(_ m: GraphMark) {
        guard m.hasText, editingMark?.id != m.id else { return }
        commitMark()
        selectedMark = nil
        markText = m.text ?? ""
        editingMark = m
    }

    /// Ends the writing: an empty text or note goes away.
    private func commitMark() {
        guard var m = editingMark else { return }
        editingMark = nil
        let saved = store.current?.tree.board.contains { $0.id == m.id } ?? false
        let t = markText.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty && !m.isBehind {
            if saved { store.writeMarks(remove: [m.id]) }
            return
        }
        guard !saved || t != (m.text ?? "") else { return }
        m.text = t
        m.fitText()
        store.writeMarks(put: [m])
    }

    private func recolor(_ m: GraphMark, _ c: String?) {
        var n = m
        n.color = c
        store.writeMarks(put: [n])
    }

    private func markMove(_ m: GraphMark, pos: [UUID: CGPoint], nodes: [Item]) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("graph"))
            .onChanged { v in
                guard editingMark?.id != m.id else { return }
                if markDrag == nil {
                    var ids: Set<String> = [m.id], cards: Set<UUID> = []
                    if pickedMarks.contains(m.id) {
                        ids = pickedMarks
                        cards = picked.filter { !isLocked($0) }
                    } else if m.type == .area {
                        ids.formUnion(marks.filter { m.rect.contains($0.rect) }.map(\.id))
                        cards = Set(nodes.map(\.uuid).filter { !isLocked($0) && pos[$0].map(m.rect.contains) ?? false })
                    }
                    markDrag = MarkDrag(by: v.translation, marks: ids, cards: cards)
                }
                markDrag?.by = v.translation
            }
            .onEnded { v in drop(v.translation, pos: pos) }
    }

    /// Leaves the drawings and cards that were moving together where they are.
    private func drop(_ by: CGSize, pos: [UUID: CGPoint]) {
        guard let d = markDrag else { return }
        markDrag = nil
        let dx = by.width / zoom, dy = by.height / zoom
        store.writeMarks(put: marks.filter { d.marks.contains($0.id) }.map { o in
            var n = o
            n.x += dx
            n.y += dy
            return n
        })
        let moved = pos.filter { d.cards.contains($0.key) }.mapValues { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        if !moved.isEmpty { store.moveMany(moved) }
    }

    /// While a tool is held, it takes the pointer over the whole graph, cards included.
    private func toolLayer(pos: [UUID: CGPoint], nodes: [Item]) -> some View {
        Canvas { ctx, _ in
            if !stroke.isEmpty {
                let marker = tool == .marker
                ctx.stroke(GraphMark.path(stroke.map(screen)),
                           with: .color(marker ? CardColor.amber.color.opacity(0.38) : HushTheme.body),
                           style: GraphMark.scaled(marker ? GraphMark.markerStyle : GraphMark.inkStyle, zoom))
            }
            if let f = framing {
                let p = tool == .oval ? Path(ellipseIn: f) : Path(roundedRect: f, cornerRadius: HushTheme.corner * zoom)
                ctx.fill(p, with: .color(HushTheme.accent.opacity(0.07)))
                ctx.stroke(p, with: .color(HushTheme.accent), lineWidth: 1.5)
            }
        }
        .contentShape(Rectangle())
        .pointerStyle(tool.pointer)
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("graph"))
            .onChanged { v in use(v, pos: pos, nodes: nodes) }
            .onEnded { v in finish(v, pos: pos, nodes: nodes) })
    }

    private func use(_ v: DragGesture.Value, pos: [UUID: CGPoint], nodes: [Item]) {
        switch tool {
        case .hand:
            let s = panStart ?? pan
            panStart = s
            pan = CGSize(width: s.width + v.translation.width, height: s.height + v.translation.height)
        case .arrow:
            if let from = linking?.from ?? cardAt(v.startLocation, pos: pos, nodes: nodes) { linking = (from, v.location) }
        case .pen, .marker:
            let p = world(v.location)
            if let l = stroke.last, hypot(p.x - l.x, p.y - l.y) * zoom < 2 { return }
            stroke.append(p)
        case .frame, .box, .oval:
            framing = CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y),
                             width: abs(v.translation.width), height: abs(v.translation.height))
        case .select, .text, .sticky:
            break
        }
    }

    private func finish(_ v: DragGesture.Value, pos: [UUID: CGPoint], nodes: [Item]) {
        let p = world(v.location)
        switch tool {
        case .hand:
            panStart = nil
        case .arrow:
            guard linking != nil else { return }
            tool = .select
            // after the tool change, which closes the panel a link into the void opens
            DispatchQueue.main.async { finishLink(at: v.location, pos: pos, nodes: nodes) }
        case .pen, .marker:
            let pts = stroke
            stroke = []
            if !pts.isEmpty { store.writeMarks(put: [.ink(pts, tool == .marker ? .marker : .ink)]) }
        case .text:
            write(GraphMark(type: .label, x: p.x, y: p.y - 11, w: 24, h: 22))
        case .sticky:
            write(GraphMark(type: .sticky, x: p.x - 90, y: p.y - 65, w: 180, h: 130))
        case .frame, .box, .oval:
            guard let f = framing, let type = tool.area else { return }
            framing = nil
            guard f.width > 20, f.height > 20 else { return }
            let o = world(f.origin)
            let m = GraphMark(type: type, x: o.x, y: o.y, w: f.width / zoom, h: f.height / zoom)
            if type == .area {
                write(m)
            } else {
                tool = .select
                store.writeMarks(put: [m])
                selectedMark = m.id
            }
        case .select:
            break
        }
    }

    /// Back to selecting, with the new text, note or frame name open for writing.
    private func write(_ m: GraphMark) {
        tool = .select
        DispatchQueue.main.async { edit(m) }
    }

    /// Images chosen on the Mac: they go into the investigation, each on a card with its own proportions.
    private func pickImages(at place: CGPoint? = nil) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK else { return }
        tool = .select
        unpick()
        selectedMark = nil
        store.addFiles(panel.urls, near: place ?? world(CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)), sizes: panel.urls.map { url in
            NSImage(contentsOf: url).map { i in
                let k = min(1, 280 / max(i.size.width, i.size.height, 1))
                return GraphCard.size(picture: CGSize(width: i.size.width * k, height: i.size.height * k))
            }
        })
    }

    /// The free place nearest to the middle of the view.
    private func freePlace(pos: [UUID: CGPoint], nodes: [Item]) -> CGPoint {
        let c = world(CGPoint(x: viewSize.width / 2, y: viewSize.height / 2))
        // what is drawn over the cards would hide a new one
        var busy = marks.filter { !$0.isBehind }.map(\.rect)
        for n in nodes {
            guard let p = pos[n.uuid] else { continue }
            let z = cardSize(n)
            busy.append(CGRect(x: p.x - z.width / 2, y: p.y - z.height / 2, width: z.width, height: z.height))
        }
        func free(_ p: CGPoint) -> Bool {
            let mine = CGRect(x: p.x - 124, y: p.y - 75, width: 248, height: 150)
            return !busy.contains { $0.intersects(mine) }
        }
        if free(c) { return c }
        for ring in 1..<60 {
            let d = CGFloat(ring) * 40
            // around the middle, as wide as the view is
            let around = (0..<24).map { i -> CGPoint in
                let a = CGFloat(i) / 24 * 2 * .pi
                return CGPoint(x: c.x + cos(a) * d * 1.5, y: c.y + sin(a) * d)
            }
            if let p = around.first(where: free) { return p }
        }
        return c
    }

    // MARK: - Geometry

    private var visibleItems: [Item] { store.current?.tree.shown(store.items) ?? store.items }

    private func positions(for items: [Item]) -> [UUID: CGPoint] { store.current?.tree.positions(for: items) ?? [:] }

    /// A card's frame on screen.
    private func rect(_ id: UUID, pos: [UUID: CGPoint], nodes: [Item]) -> CGRect? {
        guard var p = pos[id], let item = nodes.first(where: { $0.uuid == id }) else { return nil }
        if let (d, off) = dragging, d == id {
            p.x += off.width / zoom
            p.y += off.height / zoom
        }
        if let d = markDrag, d.cards.contains(id) {
            p.x += d.by.width / zoom
            p.y += d.by.height / zoom
        }
        let s = cardSize(item)
        if cardResize?.id == id {
            let base = store.current?.tree.cardSizes[id] ?? GraphCard.size(item, faces(item))
            p.x += (s.width - base.width) / 2
            p.y += (s.height - base.height) / 2
        }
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

    /// A soft curve between two cards, leaving and arriving square to their sides.
    struct EdgeGeometry {
        let start: CGPoint
        let control1: CGPoint
        let control2: CGPoint
        let end: CGPoint
        /// The plug, laid along the outline of the card where the line arrives.
        let plug: [CGPoint]
        /// The end follows the pointer: no card covers half of the plug.
        var loose = false

        func at(_ t: CGFloat) -> CGPoint {
            let u = 1 - t, a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
            return CGPoint(x: a * start.x + b * control1.x + c * control2.x + d * end.x,
                           y: a * start.y + b * control1.y + c * control2.y + d * end.y)
        }
        /// Where the name sits: the middle, or nearer the arrival when another link comes back.
        let name: CGFloat
        var mid: CGPoint { at(name) }
        var path: Path {
            var p = Path()
            p.move(to: start)
            p.addCurve(to: end, control1: control1, control2: control2)
            return p
        }
    }

    /// Each end slides around its card to face the other one; side by side when two links go both ways.
    private func geometry(_ l: GraphLink, pos: [UUID: CGPoint], nodes: [Item], links: [GraphLink]) -> EdgeGeometry? {
        guard let a = rect(l.from, pos: pos, nodes: nodes), let b = rect(l.to, pos: pos, nodes: nodes) else { return nil }
        return geometry(a, b, both: links.contains { $0.from == l.to && $0.to == l.from })
    }

    /// The link being pulled: already the final one over a card, otherwise its plug follows the pointer.
    private func pulled(_ from: UUID, to p: CGPoint, pos: [UUID: CGPoint], nodes: [Item], links: [GraphLink]) -> EdgeGeometry? {
        if let t = cardAt(p, pos: pos, nodes: nodes, except: from) {
            return geometry(GraphLink(from: from, to: t, label: ""), pos: pos, nodes: nodes, links: links)
        }
        guard let a = rect(from, pos: pos, nodes: nodes), !a.contains(p) else { return nil }
        return geometry(a, CGRect(x: p.x - 1, y: p.y - 1, width: 2, height: 2), both: false, loose: true)
    }

    private func geometry(_ a: CGRect, _ b: CGRect, both: Bool, loose: Bool = false) -> EdgeGeometry {
        let dx = b.midX - a.midX, dy = b.midY - a.midY, len = max(1, hypot(dx, dy))
        let aim = CGVector(dx: dx / len, dy: dy / len)
        // each link keeps to its own right, so the two never share a lane
        let lane: CGFloat = both ? 9 * zoom : 0
        func way(_ t: CGFloat) -> CGPoint {
            CGPoint(x: a.midX + dx * t - aim.dy * lane, y: a.midY + dy * t + aim.dx * lane)
        }

        /// The nearest point of a card's outline, round corners included, and the way out from there.
        func outline(_ p: CGPoint, _ r: CGRect) -> (point: CGPoint, out: CGVector, away: CGFloat) {
            let corner = min(HushTheme.corner * zoom, r.width / 2, r.height / 2)
            let q = CGPoint(x: max(r.minX + corner, min(r.maxX - corner, p.x)), y: max(r.minY + corner, min(r.maxY - corner, p.y)))
            let vx = p.x - q.x, vy = p.y - q.y, d = hypot(vx, vy)
            guard d > 0.001 else { return (p, .zero, -corner) }
            return (CGPoint(x: q.x + vx / d * corner, y: q.y + vy / d * corner), CGVector(dx: vx / d, dy: vy / d), d - corner)
        }
        /// Where the way, followed from one end, comes out of the card.
        func exit(_ r: CGRect, from end: CGFloat) -> CGFloat {
            var low = end, high = 1 - end
            for _ in 0..<20 {
                let t = (low + high) / 2
                if outline(way(t), r).away < 0 { low = t } else { high = t }
            }
            return high
        }
        let t = exit(a, from: 0), u = exit(b, from: 1)
        // cards that overlap leave nothing between them
        guard t < u else {
            let p = way(0.5)
            return EdgeGeometry(start: p, control1: p, control2: p, end: p, plug: [], name: 0.5)
        }
        let s = outline(way(t), a), e = outline(way(u), b)
        let span = hypot(e.point.x - s.point.x, e.point.y - s.point.y)
        // square to each outline, without ever reaching past the other card
        let r1 = span / 2 * max(0.2, s.out.dx * aim.dx + s.out.dy * aim.dy)
        let r2 = span / 2 * max(0.2, -e.out.dx * aim.dx - e.out.dy * aim.dy)
        let half = 5 * min(max(zoom, 0.6), 1.3)
        let plug = (-4...4).map { i -> CGPoint in
            let d = half * CGFloat(i) / 4
            let q = CGPoint(x: e.point.x - e.out.dy * d, y: e.point.y + e.out.dx * d)
            return loose ? q : outline(q, b).point
        }
        return EdgeGeometry(start: s.point,
                            control1: CGPoint(x: s.point.x + s.out.dx * r1, y: s.point.y + s.out.dy * r1),
                            control2: CGPoint(x: e.point.x + e.out.dx * r2, y: e.point.y + e.out.dy * r2),
                            end: e.point, plug: plug, loose: loose, name: both ? 0.68 : 0.5)
    }

    struct EdgeStyle {
        let from: Color
        let to: Color
        let opacity: Double
        /// In the cards' colours, with a halo; otherwise white.
        let active: Bool
    }

    /// White light; the cards' own colours around what is selected.
    private func edgeStyle(_ l: GraphLink, nodes: [Item]) -> EdgeStyle {
        let a = nodes.first { $0.uuid == l.from }?.tint ?? HushTheme.accent
        let b = nodes.first { $0.uuid == l.to }?.tint ?? HushTheme.accent
        if !isLit(l) { return EdgeStyle(from: a, to: b, opacity: 0.08, active: false) }
        if store.selectedLink == l { return EdgeStyle(from: a, to: b, opacity: 1, active: true) }
        if let s = store.selection, s == l.from || s == l.to { return EdgeStyle(from: a, to: b, opacity: 0.9, active: true) }
        let dim = store.selection != nil || store.selectedLink != nil
        return EdgeStyle(from: a, to: b, opacity: dim ? 0.35 : 0.85, active: false)
    }

    /// Dark where it leaves, brighter all the way to a small plug on the card where it arrives.
    private func drawEdge(_ ctx: GraphicsContext, _ g: EdgeGeometry, style: EdgeStyle, phase: CGFloat) {
        guard g.start != g.end else { return }
        let k = min(max(zoom, 0.6), 1.3)
        let path = g.path
        let from = style.active ? style.from : .white, to = style.active ? style.to : .white
        if style.active {
            ctx.stroke(path, with: .linearGradient(Gradient(colors: [from.opacity(0.03), to.opacity(0.2)]), startPoint: g.start, endPoint: g.end),
                       style: StrokeStyle(lineWidth: 8 * k, lineCap: .round))
        }
        ctx.stroke(path, with: .linearGradient(Gradient(colors: [from.opacity(style.opacity * (style.active ? 0.35 : 0.2)), to.opacity(style.opacity)]), startPoint: g.start, endPoint: g.end),
                   style: StrokeStyle(lineWidth: (style.active ? 1.8 : 1.4) * k, lineCap: .round))

        // the card covers the half of the plug that is inside it
        var plug = Path()
        plug.addLines(g.plug)
        ctx.stroke(plug, with: .color(to.opacity(style.opacity)), style: StrokeStyle(lineWidth: (g.loose ? 3.5 : 7) * k, lineCap: .round, lineJoin: .round))

        if phase != 0 && style.active {
            // light runs along the selected link
            let gap = 16 * k
            ctx.stroke(path, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 2.4 * k, lineCap: .round, dash: [0.001, gap], dashPhase: -phase * gap))
        }
    }

    private func hitLink(_ s: CGPoint, links: [GraphLink], pos: [UUID: CGPoint], nodes: [Item]) -> GraphLink? {
        var best: (GraphLink, CGFloat)?
        for l in links {
            guard let g = geometry(l, pos: pos, nodes: nodes, links: links) else { continue }
            var prev = g.start
            for i in 1...24 {
                let t = CGFloat(i) / 24
                let p = g.at(t)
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
                } else if isLocked(item.uuid) {
                    return
                } else if picked.contains(item.uuid) {
                    if markDrag == nil { markDrag = MarkDrag(by: v.translation, marks: pickedMarks, cards: picked.filter { !isLocked($0) }) }
                    markDrag?.by = v.translation
                } else {
                    dragging = (item.uuid, v.translation)
                }
            }
            .onEnded { v in
                if linking != nil {
                    finishLink(at: v.location, pos: pos, nodes: nodes)
                } else if markDrag != nil {
                    drop(v.translation, pos: pos)
                } else if let p = pos[item.uuid], dragging != nil {
                    dragging = nil
                    store.move(item.uuid, to: CGPoint(x: p.x + v.translation.width / zoom, y: p.y + v.translation.height / zoom))
                }
            }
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
        guard viewSize.width > 0, !nodes.isEmpty || !marks.isEmpty else { return }
        var minX = CGFloat.infinity, minY = CGFloat.infinity, maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
        for n in nodes {
            guard let p = pos[n.uuid] else { continue }
            let s = cardSize(n)
            minX = min(minX, p.x - s.width / 2); maxX = max(maxX, p.x + s.width / 2)
            minY = min(minY, p.y - s.height / 2); maxY = max(maxY, p.y + s.height / 2)
        }
        for m in marks {
            minX = min(minX, m.rect.minX); maxX = max(maxX, m.rect.maxX)
            minY = min(minY, m.rect.minY); maxY = max(maxY, m.rect.maxY)
        }
        let margin: CGFloat = 70
        // the middle of what the sidebar leaves free
        let wide = viewSize.width - side.lane, middle = side.left + wide / 2
        let z = min(1.15, max(0.3, min((wide - 2 * margin) / max(1, maxX - minX), (viewSize.height - 2 * margin) / max(1, maxY - minY))))
        let change = {
            zoom = z
            pan = CGSize(width: middle - (minX + maxX) / 2 * z, height: viewSize.height / 2 - (minY + maxY) / 2 * z)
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
        place(p, gap: 38, pos: pos, nodes: nodes)
    }

    private func lay(_ l: GraphLayout, pos: [UUID: CGPoint], nodes: [Item], links: [GraphLink]) {
        let free = nodes.map(\.uuid).filter { !isLocked($0) }
        let sizes = Dictionary(uniqueKeysWithValues: nodes.map { ($0.uuid, cardSize($0)) })
        let new = l.places(free, sizes: sizes, links: links)
        // around the middle the cards had
        let a = GraphLayout.bounds(pos.filter { free.contains($0.key) }, sizes), b = GraphLayout.bounds(new, sizes)
        guard !new.isEmpty else { return }
        place(new.mapValues { CGPoint(x: $0.x + a.midX - b.midX, y: $0.y + a.midY - b.midY) }, gap: 24, pos: pos, nodes: nodes)
    }

    /// Moves the cards there, without two on top of each other; the locked ones do not move.
    private func place(_ new: [UUID: CGPoint], gap: CGFloat, pos: [UUID: CGPoint], nodes: [Item], show: Bool = true) {
        let locked = Set(nodes.map(\.uuid).filter(isLocked))
        var p = new
        for u in locked { p[u] = pos[u] }
        let sizes = Dictionary(uniqueKeysWithValues: nodes.map { ($0.uuid, cardSize($0)) })
        p = GraphLayout.spread(p, sizes: sizes, fixed: locked, gap: gap)
        for u in p.keys where !locked.contains(u) { p[u] = CGPoint(x: (p[u]!.x / 10).rounded() * 10, y: (p[u]!.y / 10).rounded() * 10) }
        withAnimation(HushMotion.slide) { store.moveMany(p.filter { !locked.contains($0.key) && pos[$0.key] != $0.value }) }
        if show { fit(pos: p, nodes: nodes, animated: true) }
    }

    // MARK: - Right-click

    /// Keys typed in a box also pass through the graph.
    private var isTyping: Bool { NSApp.keyWindow?.firstResponder is NSText }

    private func isLocked(_ u: UUID) -> Bool { store.current?.tree.flags[u]?.locked == true }

    /// The cards at the other end of its arrows.
    private func neighbours(_ u: UUID) -> Set<UUID> {
        Set((store.current?.tree.links ?? []).compactMap { $0.from == u ? $0.to : ($0.to == u ? $0.from : nil) })
    }

    private func isLit(_ u: UUID) -> Bool {
        guard let f = focusOn else { return true }
        return u == f || neighbours(f).contains(u)
    }

    private func isLit(_ l: GraphLink) -> Bool { focusOn == nil || l.from == focusOn || l.to == focusOn }

    private func unpick() {
        picked = []
        pickedMarks = []
    }

    private func pickNeighbours(of u: UUID) {
        let from = picked.union([u])
        picked = from.union(from.flatMap(neighbours)).filter { id in visibleItems.contains { $0.uuid == id } }
        store.selection = nil
    }

    private func pickAll(_ nodes: [Item]) {
        store.selection = nil
        store.selectedLink = nil
        selectedMark = nil
        picked = Set(nodes.map(\.uuid))
        pickedMarks = Set(marks.map(\.id))
    }

    /// Brings a place of the graph to the middle of the view.
    private func look(at p: CGPoint) {
        pan = CGSize(width: viewSize.width / 2 - p.x * zoom, height: viewSize.height / 2 - p.y * zoom)
    }

    /// The card asked for from elsewhere. One that is not on the graph opens instead: looking changes nothing.
    private func showAsked() {
        // once the window that asked is closed, and the graph of another project is laid out
        DispatchQueue.main.async {
            guard let u = store.toShow else { return }
            store.toShow = nil
            if visibleItems.contains(where: { $0.uuid == u }) { reveal(u) } else if store.item(u) != nil { store.openItem(u) }
        }
    }

    /// Shows an item on the graph, whatever kept it away, and selects it.
    private func reveal(_ u: UUID) {
        var nodes = visibleItems
        if !nodes.contains(where: { $0.uuid == u }) {
            let p = store.current?.tree.layout?[u] == nil ? [u: freePlace(pos: positions(for: nodes), nodes: nodes)] : [:]
            store.setFlags([u], at: p) { f in
                f.bring(inFolder: store.item(u)?.folder != nil)
            }
            nodes = visibleItems
        }
        if let p = positions(for: nodes)[u] { withAnimation(HushMotion.slide) { look(at: p) } }
        if focusOn != nil && !isLit(u) { focusOn = nil }
        unpick()
        selectedMark = nil
        store.selection = u
    }

    private func copyText(_ t: String, _ said: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t, forType: .string)
        notice = Notice(text: said, item: nil)
    }

    private func copyStyle(_ item: Item) {
        copied = CopiedStyle(color: item.color ?? "", size: store.current?.tree.cardSizes[item.uuid])
        notice = Notice(text: tr("Style copié"), item: nil)
    }

    private func pasteStyle(_ item: Item, pos: [UUID: CGPoint]) {
        guard let c = copied else { return }
        if (item.color ?? "") != c.color { store.update(item.uuid, ["color": c.color]) }
        // a locked card keeps its size
        if !isLocked(item.uuid), let size = c.size, size != cardSize(item) { setSize(item, size, size, pos: pos) }
    }

    /// The line under the tools: a list to choose from, or what is going on.
    @ViewBuilder
    private func underBar(pos: [UUID: CGPoint], nodes: [Item]) -> some View {
        if picking == .board {
            GraphFindBar { hits(for: $0, pos: pos, nodes: nodes) } show: { h in
                if let u = h.item { reveal(u) } else if let m = marks.first(where: { $0.id == h.mark }) {
                    withAnimation(HushMotion.slide) { look(at: CGPoint(x: m.rect.midX, y: m.rect.midY)) }
                    store.selection = nil
                    selectedMark = m.id
                }
            } select: { all in
                store.selection = nil
                store.selectedLink = nil
                selectedMark = nil
                picked = Set(all.compactMap { h in h.item.flatMap { u in nodes.contains { $0.uuid == u } ? u : nil } })
                pickedMarks = Set(all.compactMap(\.mark))
                focused = true
            } close: {
                picking = nil
                focused = true
            }
        } else if let p = picking {
            GraphPicker(prompt: p == .files ? tr("Chercher un fichier") : tr("Rechercher dans le projet"),
                        empty: p == .files ? tr("Aucun fichier dans ce projet. Ajoute-les dans la Médiathèque.") : tr("Rien encore"),
                        items: p == .files ? store.items.filter { $0.file != nil } : store.items) { item in
                picking = nil
                focused = true
                switch p {
                case .files: reveal(item.uuid)
                case .board, .everything: store.openItem(item.uuid)
                }
            } close: {
                picking = nil
                focused = true
            }
            .id(p)
        } else if let c = connecting, let i = store.item(c) {
            GraphNotice(text: tr("Clique sur la carte à relier à « \(i.title) »")) { connecting = nil; linking = nil }
        } else if let n = notice {
            GraphNotice(text: n.text, action: n.item.map { u in (tr("Ouvrir"), { notice = nil; store.openItem(u) }) }) { notice = nil }
        } else if let f = focusOn, let i = store.item(f) {
            GraphNotice(text: tr("Liens de « \(i.title) »"), action: (tr("Tout montrer"), { focusOn = nil })) { focusOn = nil }
        }
    }

    /// What the words are on: cards, texts and notes, from top to bottom.
    private func hits(for query: String, pos: [UUID: CGPoint], nodes: [Item]) -> [GraphHit] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        var all: [(GraphHit, CGPoint)] = nodes.compactMap { n in
            n.matches(query) ? pos[n.uuid].map { (GraphHit(item: n.uuid, mark: nil), $0) } : nil
        }
        for m in marks {
            let c = CGPoint(x: m.rect.midX, y: m.rect.midY)
            if (m.text ?? "").holds(query) {
                all.append((GraphHit(item: nil, mark: m.id), c))
            }
        }
        return all.sorted { ($0.1.y, $0.1.x) < ($1.1.y, $1.1.x) }.map(\.0)
    }

    /// The arrow follows the pointer until a click gives its other end.
    private func connectLayer(pos: [UUID: CGPoint], nodes: [Item]) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .pointerStyle(.rectSelection)
            .gesture(SpatialTapGesture(coordinateSpace: .named("graph")).onEnded { v in
                guard let c = connecting else { return }
                linking = (c, v.location)
                connecting = nil
                finishLink(at: v.location, pos: pos, nodes: nodes)
            })
    }

    private func cardMenu(_ item: Item, pos: [UUID: CGPoint], nodes: [Item]) -> [[GraphMenuEntry]] {
        let u = item.uuid, locked = isLocked(u)
        var first = [GraphMenuEntry(title: tr("Modifier"), symbol: "pencil") { store.openItem(u) }]
        if item.file != nil {
            first.append(GraphMenuEntry(title: tr("Aperçu"), symbol: "eye") { look(large: u) })
            first.append(GraphMenuEntry(title: tr("Ouvrir le fichier"), symbol: "doc") { store.preview(item) })
            first.append(GraphMenuEntry(title: tr("Exporter…"), symbol: "square.and.arrow.up") { store.export(item) })
        }
        if let s = item.url, let url = URL(string: s), url.scheme != nil {
            first.append(GraphMenuEntry(title: tr("Voir le site ici, par Tor"), symbol: "arrow.up.forward.square") {
                guard let link = WebLink(url.absoluteString, expected: true) else { return }
                viewer.visit(item.uuid, "", link, store)
                read(item.uuid)
            })
        }
        first += [
            GraphMenuEntry(title: tr("Style"), symbol: "paintpalette", colors: true),
            GraphMenuEntry(title: tr("Copier le style"), symbol: "paintbrush", key: "⌥⌘C") { copyStyle(item) },
        ]
        if copied != nil { first.append(GraphMenuEntry(title: tr("Coller le style"), symbol: "paintbrush.fill", key: "⌥⌘V") { pasteStyle(item, pos: pos) }) }
        first += [
            GraphMenuEntry(title: tr("Afficher les détails"), symbol: "sidebar.right") { details = Details(item: u, writing: false) },
            GraphMenuEntry(title: tr("Centrer sur le graphe"), symbol: "scope") {
                if let p = pos[u] { withAnimation(HushMotion.slide) { look(at: p) } }
            },
            GraphMenuEntry(title: tr("Isoler ses liens"), symbol: "dot.viewfinder") { focusOn = u },
            GraphMenuEntry(title: tr("Étendre aux voisins"), symbol: "", key: "N") { pickNeighbours(of: u) },
            GraphMenuEntry(title: tr("Renommer"), symbol: "character.cursor.ibeam") {
                renameText = item.title
                renaming = u
            },
            GraphMenuEntry(title: tr("Étiquettes et notes"), symbol: "tag") { details = Details(item: u, writing: true) },
            GraphMenuEntry(title: tr("Copier le nom"), symbol: "square.on.square") { copyText(item.title, tr("Nom copié")) },
        ]
        // a file's content is not text to copy
        if item.file == nil { first.append(GraphMenuEntry(title: tr("Copier le contenu"), symbol: "doc.on.clipboard") { copyText(item.asText, tr("Contenu copié")) }) }
        first += [
            GraphMenuEntry(title: tr("Taille d'origine"), symbol: "arrow.down.left.square", disabled: locked || store.current?.tree.cardSizes[u] == nil) { resetSize(item, pos: pos) },
        ]
        var spoiler: [GraphMenuEntry] = []
        if item.file != nil {
            let on = store.isSpoiler(u)
            if on, !store.isCovered(u) {
                spoiler.append(GraphMenuEntry(title: tr("Flouter à nouveau"), symbol: "drop") { store.revealed.remove(u) })
            }
            spoiler.append(GraphMenuEntry(title: on ? tr("Retirer le spoiler") : tr("Mettre en spoiler"), symbol: on ? "drop.fill" : "drop") {
                store.setSpoiler(u, !on, at: pos[u].map { [u: $0] } ?? [:])
            })
        }
        return [first, spoiler + [
            GraphMenuEntry(title: tr("Ajouter au rapport"), symbol: "doc.badge.plus", disabled: store.current?.tree.report == u) {
                if let r = store.addToReport(item, at: freePlace(pos: pos, nodes: nodes)) { notice = Notice(text: tr("Ajouté au rapport"), item: r) }
            },
            GraphMenuEntry(title: item.file == nil ? tr("Relier la carte") : tr("Relier la pièce jointe"), symbol: "link") { connecting = u },
            GraphMenuEntry(title: item.starred == true ? tr("Retirer des favoris") : tr("Mettre en favori"), symbol: item.starred == true ? "bookmark.fill" : "bookmark") {
                store.update(u, ["starred": !(item.starred ?? false)])
            },
            GraphMenuEntry(title: locked ? tr("Déverrouiller") : tr("Verrouiller"), symbol: locked ? "lock.open" : "lock") {
                store.setFlags([u], at: pos[u].map { [u: $0] } ?? [:]) { $0.locked = locked ? nil : true }
            },
            GraphMenuEntry(title: tr("Cacher"), symbol: "eye.slash") {
                store.selection = nil
                if focusOn == u { focusOn = nil }
                store.setFlags([u], at: pos[u].map { [u: $0] } ?? [:]) { $0.hidden = true }
            },
        ], [GraphMenuEntry(title: tr("Mettre à la corbeille"), symbol: "trash", key: "⌫", danger: true) { store.delete(u) }]]
    }

    private func boardMenu(at s: CGPoint, pos: [UUID: CGPoint], nodes: [Item], links: [GraphLink]) -> [[GraphMenuEntry]] {
        let p = world(s)
        let hidden = store.items.filter { let f = store.current?.tree.flags[$0.uuid]; return f?.hidden == true && f?.aside != true }.map(\.uuid)
        var view = [GraphMenuEntry(title: tr("Tout sélectionner"), symbol: "cursorarrow", key: "⌘A") { pickAll(nodes) }]
        if !hidden.isEmpty {
            view.append(GraphMenuEntry(title: tr("Montrer les cachées · \(hidden.count)"), symbol: "eye") { store.setFlags(hidden) { $0.hidden = nil } })
        }
        view += [
            GraphMenuEntry(title: tr("Tout voir"), symbol: "viewfinder", key: "0") { fit(pos: pos, nodes: nodes, animated: true) },
            GraphMenuEntry(title: showsMap ? tr("Cacher la mini-carte") : tr("Afficher la mini-carte"), symbol: "map") { showsMap.toggle() },
            GraphMenuEntry(title: tr("Écarter les cartes"), symbol: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left", disabled: nodes.count < 2) {
                place(pos.filter { e in nodes.contains { $0.uuid == e.key } }, gap: 16, pos: pos, nodes: nodes, show: false)
            },
        ]
        return [[
            GraphMenuEntry(title: tr("Pense-bête"), symbol: "note") { write(GraphMark(type: .sticky, x: p.x, y: p.y, w: 180, h: 130)) },
            GraphMenuEntry(title: tr("Texte"), symbol: "textformat") { write(GraphMark(type: .label, x: p.x, y: p.y - 11, w: 24, h: 22)) },
            GraphMenuEntry(title: tr("Nœud personnalisé"), symbol: "") { adding = AddPlace(at: p) },
            GraphMenuEntry(title: tr("Image"), symbol: "photo") { pickImages(at: p) },
        ], [
            GraphMenuEntry(title: tr("Rechercher"), symbol: "magnifyingglass") { picking = .everything },
            GraphMenuEntry(title: tr("Trouver sur le graphe"), symbol: "text.viewfinder", key: "⌘F") { picking = .board },
        ], view,
        [GraphMenuEntry(title: tr("Ranger"), symbol: "wand.and.stars", disabled: nodes.count < 2) { arrange(nodes: nodes, pos: pos, links: links) }]
            + GraphLayout.allCases.map { l in
            GraphMenuEntry(title: l.title, symbol: l.symbol, disabled: nodes.count < 2) { lay(l, pos: pos, nodes: nodes, links: links) }
        }, [
            GraphMenuEntry(title: tr("Vider le graphe"), symbol: "trash", danger: true, disabled: nodes.isEmpty && marks.isEmpty) { clearing = true },
        ]]
    }

    /// Where an event is on the graph; none when it is elsewhere, or for another window.
    private func place(of e: NSEvent) -> CGPoint? {
        guard let w = e.window, w.sheetParent == nil, w.attachedSheet == nil, !(w is NSPanel), let h = w.contentView?.bounds.height else { return nil }
        let p = CGPoint(x: e.locationInWindow.x - frame.minX, y: h - e.locationInWindow.y - frame.minY)
        // the sidebar lies over the graph and keeps its own clicks
        if SidebarPlace.panelOpen || SidebarPlace.frame.contains(CGPoint(x: p.x + frame.minX, y: p.y + frame.minY)) { return nil }
        return CGRect(origin: .zero, size: viewSize).contains(p) ? p : nil
    }

    /// Over the panel of a card, across from the sidebar.
    private func overDetails(_ s: CGPoint) -> Bool {
        guard details != nil else { return false }
        return side.right > 0 ? s.x < GraphDetails.width + 10 : s.x > viewSize.width - GraphDetails.width - 10
    }

    /// Opens our menu for a right-click; false where the usual one, or none, belongs.
    private func rightClick(_ e: NSEvent) -> Bool {
        guard let s = place(of: e), tool == .select, renaming == nil, !covered else { return false }
        // the tools, the panels and what is written keep the click
        if s.y < 66 && abs(s.x - viewSize.width / 2) < 175 { return false }
        if picking == .board && s.y < 116 && abs(s.x - viewSize.width / 2) < 225 { return false }
        if (picking != nil && picking != .board) || valueEdit != nil || quickAdd != nil || editingMark != nil { return false }
        if overDetails(s) { return false }
        let nodes = visibleItems
        let pos = positions(for: nodes)
        // the card in front first
        let order = nodes.filter { $0.uuid == store.selection } + nodes.reversed().filter { $0.uuid != store.selection }
        let card = cardAt(s, pos: pos, nodes: order)
        if menu == nil && marks.contains(where: { (!$0.isBehind || card == nil) && markRect($0).contains(s) }) { return false }
        connecting = nil
        linking = nil
        moreOpen = false
        focused = true
        if let card {
            unpick()
            selectedMark = nil
            store.selection = card
        }
        menu = GraphMenuRequest(at: s, item: card)
        return true
    }

    private func look(large u: UUID?) {
        withAnimation(HushMotion.snap) { looking = u }
        if u == nil { focused = true }
    }

    /// The keys of the large preview: Space or Escape closes it, the arrows go to the next file.
    private func previewKey(_ key: UInt16) -> Bool {
        let files = visibleItems.filter { $0.file != nil }
        switch key {
        case KeyCode.space, KeyCode.escape: look(large: nil)
        case KeyCode.left, KeyCode.right, KeyCode.up, KeyCode.down:
            guard let i = files.firstIndex(where: { $0.uuid == looking }) else { return false }
            let j = i + (key == KeyCode.left || key == KeyCode.up ? -1 : 1)
            if files.indices.contains(j) {
                store.selection = files[j].uuid
                looking = files[j].uuid
            }
        default: return false
        }
        return true
    }

    /// The shortcuts with ⌘; false when they are not for the graph.
    private func shortcut(_ e: NSEvent) -> Bool {
        guard let w = e.window, w.isKeyWindow, w.sheetParent == nil, w.attachedSheet == nil, !(w is NSPanel), !(w.firstResponder is NSText), menu == nil, !covered else { return false }
        let nodes = visibleItems
        // Space shows the selected file large, as on the page of files
        if e.keyCode == KeyCode.space, e.modifierFlags.isDisjoint(with: [.command, .option, .shift, .control]),
           focused, renaming == nil, valueEdit == nil, editingMark == nil, quickAdd == nil, picking == nil,
           let u = store.selection, store.item(u)?.file != nil {
            look(large: u)
            return true
        }
        switch (e.modifierFlags.intersection([.command, .option, .shift, .control]), e.charactersIgnoringModifiers?.lowercased()) {
        case (.command, "a"): pickAll(nodes)
        case (.command, "f"): picking = .board
        case (.command, "z"): stepBack()
        case ([.command, .shift], "z"): stepForward()
        case ([.command, .option], "c"):
            guard let i = store.item(store.selection) else { return false }
            copyStyle(i)
        case ([.command, .option], "v"):
            guard copied != nil, let i = store.item(store.selection) else { return false }
            pasteStyle(i, pos: positions(for: nodes))
        default: return false
        }
        return true
    }

    private func stepBack() { step { store.undo() } }
    private func stepForward() { step { store.redo() } }

    /// Lets go of what may be gone after the step.
    private func step(_ move: () -> Void) {
        valueEdit = nil
        renaming = nil
        selectedMark = nil
        unpick()
        withAnimation(HushMotion.snap) { move() }
        if let u = store.selection, store.item(u) == nil { store.selection = nil }
        if let l = store.selectedLink, store.current?.tree.links.contains(l) != true { store.selectedLink = nil }
        if let d = details, store.item(d.item) == nil { details = nil }
        if let f = focusOn, store.item(f) == nil { focusOn = nil }
        focused = true
    }

    private func installScroll() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .mouseMoved, .rightMouseDown, .leftMouseDown, .keyDown]) { e in
            switch e.type {
            case .rightMouseDown: return rightClick(e) ? nil : e
            case .leftMouseDown: return e.modifierFlags.contains(.control) && rightClick(e) ? nil : e
            case .keyDown: return shortcut(e) ? nil : e
            case .mouseMoved:
                // the arrow being drawn follows the pointer
                if let c = connecting, let p = place(of: e) { linking = (c, p) }
                return e
            default: break
            }
            // lists scroll by themselves
            guard inside, !covered, place(of: e) != nil, quickAdd == nil, menu == nil, picking == nil || picking == .board else { return e }
            if let s = place(of: e), overDetails(s) { return e }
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

struct FolderSum {
    var files = 0
    var bytes: UInt64 = 0
}

struct GraphCard: View {
    let item: Item
    let size: CGSize
    /// How many times it was edited since it was added.
    let edits: Int
    let selected: Bool
    let hovered: Bool
    let target: Bool
    let locked: Bool
    let links: Int
    let renaming: Binding<String>?
    let faces: [String: ValueFace]
    /// What a folder holds.
    let inside: FolderSum?
    /// A click on a value: the detail's name, none for the link.
    let editValue: (String?) -> Void
    let showAll: () -> Void
    let commitRename: () -> Void
    /// Opens the large preview, for a video.
    let play: () -> Void
    /// The lines that have a map, and whether the panel shows it.
    let views: [String: Bool]
    let trip: Sight?
    let look: (String) -> Void
    let visit: (WebLink, String) -> Void
    @FocusState private var editing: Bool

    static let width: CGFloat = 216

    /// An entity's card: name and type, a line for each detail, then what it is.
    static let head: CGFloat = 48
    static let row: CGFloat = 25

    /// A line of the card.
    struct Row: Identifiable {
        /// The detail's name; none for the address of a link.
        let name: String?
        let label: String
        let value: String
        let face: ValueFace
        /// The page the value leads to, when it is a web address.
        var web: WebLink?
        var symbol = "link"
        /// The value as the card writes it: an address with its site, unless the label already names the service.
        var text: String { web.map { label == $0.service ? $0.page : $0.short } ?? value }
        var id: String { name ?? "" }
        var height: CGFloat { face.style == "large" ? 34 : GraphCard.row }
    }

    /// What the card shows: key facts first, without what is hidden.
    static func rows(_ item: Item, _ faces: [String: ValueFace]) -> [Row] {
        let told = hasClock(item, faces) ? Trip.told(TripWay.of(item)) : []
        var out = item.known.filter { !told.contains($0.name) }.map { f in
            let face = faces[f.name] ?? ValueFace()
            let web = face.masked == true ? nil : FieldCatalog.web(f)
            let shown = FieldCatalog.shown(f.name, value: f.value, among: item.fields ?? [])
            return Row(name: f.name, label: face.name ?? shown.label, value: f.name == TripWay.field && EntityTypes.kind(item.entityType)?.key == "trajet" ? TripWay.read(f.value).label : f.value, face: face, web: web, symbol: shown.symbol)
        }
        if let c = item.caption {
            let face = faces[""] ?? ValueFace()
            let web = face.masked == true ? nil : item.url.flatMap { WebLink($0, expected: true) }
            let shown = FieldCatalog.shown(FieldCatalog.link, value: c)
            let place = item.file == nil ? item.urlAt ?? out.count : out.count
            out.insert(Row(name: nil, label: face.name ?? shown.label, value: c, face: face, web: web, symbol: shown.symbol), at: min(max(place, 0), out.count))
        }
        out.removeAll { $0.face.hidden == true }
        return out.filter { $0.face.key == true } + out.filter { $0.face.key != true }
    }

    /// A trip shows its hours, instead of a line for each. With one that is masked or hidden, each has its line again.
    static func hasClock(_ item: Item, _ faces: [String: ValueFace]) -> Bool {
        guard EntityTypes.kind(item.entityType)?.key == "trajet", !Trip.told(TripWay.of(item)).contains(where: { faces[$0]?.masked == true || faces[$0]?.hidden == true }) else { return false }
        let has = { (n: String) in item.fields?.contains { $0.name == n } == true }
        return has("Départ") && has("Arrivée") || has("Heure de départ") || has("Heure d'arrivée")
    }

    /// Where the line of a detail ends, from the top of the card, without its preview.
    static func bottom(of name: String?, _ item: Item, _ faces: [String: ValueFace]) -> CGFloat {
        var y = head
        if hasClock(item, faces) {
            y += TripClock.height
            if let name, Trip.told(TripWay.of(item)).contains(name) { return y }
        }
        for r in rows(item, faces) {
            y += r.height
            if r.name == name { break }
        }
        return y
    }

    private static let foot: CGFloat = 25
    static let least = CGSize(width: 170, height: head + foot)

    /// A card that shows a whole picture of this size, its name under it.
    static func size(picture s: CGSize) -> CGSize {
        CGSize(width: max(least.width, s.width + 12), height: max(112, s.height + 6 + 48))
    }

    static func size(_ item: Item, _ faces: [String: ValueFace]) -> CGSize {
        if item.kind == .entity {
            let lines = rows(item, faces).prefix(9).map(\.height).reduce(0, +)
            let h = head + (hasClock(item, faces) ? TripClock.height : 0) + lines + (item.preview == nil ? 0 : 40) + foot
            return CGSize(width: 220, height: h)
        }
        if item.hasPicture { return CGSize(width: width, height: 148) }
        var h: CGFloat = 24 + 36
        if item.preview != nil { h += 8 + 30 }
        if item.caption != nil { h += 8 + 15 }
        return CGSize(width: width, height: h)
    }

    @ViewBuilder
    var body: some View {
        if item.kind == .entity {
            entityCard
        } else if item.hasPicture {
            FileFaceReader(item: item) { fileCard($0) }
        } else {
            plainCard
        }
    }

    @ViewBuilder
    private func name(size: CGFloat, weight: Font.Weight) -> some View {
        if let renaming {
            TextField("", text: renaming)
                .textFieldStyle(.plain)
                .font(.system(size: size, weight: weight))
                .foregroundColor(HushTheme.text)
                .focused($editing)
                .onSubmit(commitRename)
                .onAppear { editing = true }
        } else {
            Text(item.title)
                .font(.system(size: size, weight: weight))
                .foregroundColor(HushTheme.text)
                .lineLimit(1)
        }
    }

    private var marks: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if locked { lock }
            if item.starred == true {
                Image(systemName: "star.fill").font(.system(size: 9)).foregroundColor(Color(hex: "#F5B544"))
            }
            if links > 0 {
                Text("\(links)")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundColor(HushTheme.secondary)
                    .padding(.horizontal, 5).frame(minWidth: 16, minHeight: 15)
                    .background(Capsule().fill(Color.white.opacity(0.07)))
                    .help("\(links) liens")
            }
        }
    }

    private var lock: some View {
        Image(systemName: "lock.fill").font(.system(size: 8.5)).foregroundColor(HushTheme.secondary)
            .help(tr("Carte verrouillée")).accessibilityLabel(tr("Carte verrouillée"))
    }

    private var entityCard: some View {
        let tint = item.tint
        let shape = RoundedRectangle(cornerRadius: HushTheme.corner, style: .continuous)
        let rows = Self.rows(item, faces)
        let hidden = faces.values.filter { $0.hidden == true }.count
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                CardPhoto(item: item, size: 38) {
                    Group {
                        if item.isCustom {
                            NodesIcon().stroke(tint, style: StrokeStyle(lineWidth: 1.1, lineCap: .round)).frame(width: 12, height: 12)
                        } else {
                            Glyph(item.symbol, size: 11, weight: .medium).foregroundColor(tint)
                        }
                    }
                    .frame(width: 25, height: 25)
                    .background(Circle().fill(tint.opacity(0.15)))
                }
                VStack(alignment: .leading, spacing: 1.5) {
                    name(size: 11.5, weight: .bold)
                    Text(item.shownType)
                        .font(.system(size: 9.8))
                        .foregroundColor(HushTheme.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if locked { lock }
                if item.starred == true {
                    Image(systemName: "star.fill").font(.system(size: 8.5)).foregroundColor(Color(hex: "#F5B544"))
                }
                if let on = views[Sight.titleKey] { PinButton(on: on, size: 9.5) { look(Sight.titleKey) } }
            }
            .padding(.horizontal, 11)
            .frame(height: Self.head)
            VStack(spacing: 0) {
                if Self.hasClock(item, faces) { TripClock(trip: Trip(item, trip), way: TripWay.of(item)) { editValue($0) } }
                ForEach(rows) { detail($0) }
                if let p = item.preview {
                    Text(verbatim: p)
                        .font(.system(size: 9.8))
                        .foregroundColor(HushTheme.secondary)
                        .padding(.horizontal, 11).padding(.vertical, 7)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .overlay(alignment: .top) { rule(inset: 11) }
                }
            }
            .frame(height: max(0, size.height - Self.head - Self.foot), alignment: .top)
            .clipped()
            HStack(spacing: 4) {
                Text("Personnalisé")
                if edits > 0 {
                    Image(systemName: "pencil.line").font(.system(size: 8.5))
                    Text("Modifié · \(edits)")
                }
                if hidden > 0 {
                    Button(action: showAll) {
                        HStack(spacing: 2.5) {
                            Image(systemName: "eye.slash").font(.system(size: 8))
                            Text(verbatim: "\(hidden)")
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 3)
                    .help(tr("Afficher les détails cachés"))
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 9))
            .foregroundColor(HushTheme.secondary)
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(height: Self.foot)
            .background(Color.white.opacity(0.045))
            .overlay(alignment: .top) { rule(inset: 0) }
        }
        .frame(width: size.width, height: size.height)
        .background(HushTheme.window)
        .clipShape(shape)
        .overlay(shape.strokeBorder(selected || target ? tint : (hovered ? tint.opacity(0.65) : HushTheme.edge),
                                    style: StrokeStyle(lineWidth: selected || target ? 1.5 : 1, dash: target ? [5, 4] : [])))
        .shadow(color: selected || target ? tint.opacity(0.3) : .clear, radius: 16)
        .scaleEffect(target ? 1.03 : 1)
        .animation(HushMotion.snap, value: selected)
        .animation(HushMotion.snap, value: hovered)
        .animation(HushMotion.snap, value: target)
        .contentShape(shape)
    }

    private func arrow(_ w: WebLink, _ line: String, _ size: CGFloat) -> OpenLink {
        OpenLink(link: w, tint: item.tint, size: size, on: Viewer.shared.shows(item.uuid, line)) { visit(w, line) }
    }

    private func rule(inset: CGFloat) -> some View {
        Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.75).padding(.horizontal, inset)
    }

    /// A detail: its name on the left, its value on the right.
    private func detail(_ r: Row) -> some View {
        HStack(spacing: 5) {
            if r.face.key == true {
                Image(systemName: "star.fill").font(.system(size: 7.5)).foregroundColor(Color(hex: "#F5B544")).frame(width: 7.5)
            } else {
                Glyph(r.symbol, size: 8, weight: .medium)
                   .foregroundColor(item.tint).frame(width: 11)
            }
            Text(verbatim: r.label).font(.system(size: 9.5)).foregroundColor(HushTheme.secondary).layoutPriority(1)
            Spacer(minLength: 0)
            CardValue(value: r.text, face: r.face, tint: item.tint, least: r.web == nil && views[r.id] == nil ? 117 : 60, opens: views[r.id] != nil) { if views[r.id] != nil { look(r.id) } else { editValue(r.name) } }
                .padding(.trailing, r.web == nil && views[r.id] == nil ? -1 : -4)
            if let on = views[r.id] { PinButton(on: on, size: 9.5) { look(r.id) }.padding(.trailing, -4) }
            if let w = r.web { arrow(w, r.id, 8.5).padding(.trailing, -3) }
        }
        .lineLimit(1)
        .padding(.horizontal, 11)
        .frame(height: r.height)
        .overlay(alignment: .top) { rule(inset: 11) }
    }

    /// The size, then the format and the pages or the length; for a folder, what it holds.
    private func weight(_ face: FileFace?) -> String {
        if let inside { return inside.files == 0 ? tr("Aucun fichier") : tr("\(inside.files) fichiers") + " · " + inside.bytes.humanSize }
        return [item.caption, face?.note].compactMap { $0 }.joined(separator: " · ")
    }

    /// A large picture with the name under it; beside it when the card was made low.
    private func fileCard(_ face: FileFace?) -> some View {
        let tint = item.tint
        let shape = RoundedRectangle(cornerRadius: HushTheme.corner, style: .continuous)
        let inner = RoundedRectangle(cornerRadius: HushTheme.corner - 6, style: .continuous)
        let low = size.height < 112
        let layout = low ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return layout {
            FilePicture(item: item, face: face, play: play)
                .frame(width: low ? size.height - 12 : size.width - 12, height: low ? size.height - 12 : size.height - 6 - 48)
                .clipShape(inner)
                .overlay(inner.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
                .padding(low ? .leading : .top, 6)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2.5) {
                    name(size: 12.5, weight: .semibold).truncationMode(.middle)
                    Text(verbatim: weight(face))
                        .font(.system(size: 10.5))
                        .foregroundColor(HushTheme.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                marks
            }
            .padding(.horizontal, low ? 10 : 13)
            .frame(maxWidth: .infinity)
            .frame(height: low ? size.height : 48)
        }
        .frame(width: size.width, height: size.height)
        .background(shape.fill(HushTheme.window))
        .overlay(shape.strokeBorder(selected || target ? tint : (hovered ? tint.opacity(0.65) : HushTheme.edge),
                                    style: StrokeStyle(lineWidth: selected || target ? 1.5 : 1, dash: target ? [5, 4] : [])))
        .shadow(color: selected || target ? tint.opacity(0.3) : .clear, radius: 16)
        .scaleEffect(target ? 1.03 : 1)
        .animation(HushMotion.snap, value: selected)
        .animation(HushMotion.snap, value: hovered)
        .animation(HushMotion.snap, value: target)
        .contentShape(shape)
    }

    private var plainCard: some View {
        let tint = item.tint
        let shape = RoundedRectangle(cornerRadius: HushTheme.corner, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                CardPhoto(item: item, size: 36) {
                    ZStack {
                        Circle()
                            .fill(LinearGradient(colors: [tint.opacity(0.26), tint.opacity(0.1)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Circle()
                            .strokeBorder(tint.opacity(0.35), lineWidth: 0.75)
                        Glyph(item.symbol, size: 14, weight: .semibold)
                            .foregroundColor(tint)
                    }
                    .frame(width: 36, height: 36)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.typeLabel.uppercased())
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.9)
                        .foregroundColor(tint.opacity(0.95))
                        .lineLimit(1)
                    name(size: 13, weight: .semibold)
                }
                Spacer(minLength: 0)
                marks
            }
            if let p = item.preview {
                Text(p)
                    .font(.system(size: 11))
                    .foregroundColor(HushTheme.secondary)
                    .lineSpacing(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if let w = item.url.flatMap({ WebLink($0, expected: true) }) {
                HStack(spacing: 5) {
                    Glyph("link", size: 9.5, weight: .semibold)
                    Text(verbatim: w.short).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    arrow(w, "", 9.5)
                }
                .font(.system(size: 10.5))
                .foregroundColor(HushTheme.muted)
                .frame(height: 15)
            } else if let c = item.caption {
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
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(shape.fill(HushTheme.window))
        .overlay(shape.strokeBorder(selected || target ? tint : (hovered ? tint.opacity(0.65) : HushTheme.edge),
                                    style: StrokeStyle(lineWidth: selected || target ? 1.5 : 1, dash: target ? [5, 4] : [])))
        .shadow(color: .black.opacity(0.65), radius: 14, y: 8)
        .shadow(color: selected || target ? tint.opacity(0.35) : .clear, radius: 20)
        .scaleEffect(target ? 1.03 : 1)
        .animation(HushMotion.snap, value: selected)
        .animation(HushMotion.snap, value: hovered)
        .animation(HushMotion.snap, value: target)
        .contentShape(shape)
    }
}

/// A value on a card: a dashed box under the pointer, and a click to change it.
private struct CardValue: View {
    let value: String
    let face: ValueFace
    let tint: Color
    let least: CGFloat
    /// It leads to its map rather than to a change.
    var opens = false
    let edit: () -> Void
    @State private var hover = false

    var body: some View {
        look
            .lineLimit(1).truncationMode(.middle)
            .padding(.horizontal, 3)
            .frame(minWidth: least, alignment: .trailing)
            .frame(height: face.style == "large" ? 25 : 17)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(tint.opacity(hover ? 0.7 : 0), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            .contentShape(Rectangle())
            .pointerStyle(.link)
            .onHover { hover = $0 }
            .onTapGesture(perform: edit)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, edit)
            .help(opens ? tr("Voir sur la carte") : tr("Clique pour modifier"))
    }

    private var text: Text {
        Text(verbatim: face.masked == true ? String(repeating: "•", count: 8) : value)
    }

    @ViewBuilder
    private var look: some View {
        let color = face.tint ?? HushTheme.text
        switch face.style {
        case "badge":
            text.font(.system(size: 9, weight: .semibold)).foregroundColor(face.tint ?? tint)
                .padding(.horizontal, 7).frame(height: 15)
                .background(Capsule().fill((face.tint ?? tint).opacity(0.18)))
        case "large":
            text.font(.system(size: 15, weight: .bold)).foregroundColor(color)
        case "code":
            text.font(.system(size: 9, design: .monospaced)).foregroundColor(color)
                .padding(.horizontal, 5).frame(height: 15)
                .background(RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Color.white.opacity(0.1)))
        case "bar":
            HStack(spacing: 6) {
                if face.masked != true, let part = Self.part(value) {
                    Capsule().fill(Color.white.opacity(0.12)).frame(width: 60, height: 4)
                        .overlay(alignment: .leading) { Capsule().fill(face.tint ?? tint).frame(width: 60 * part, height: 4) }
                }
                text.font(.system(size: 9.5, weight: .medium, design: .monospaced)).foregroundColor(color)
            }
        default:
            text.font(.system(size: 9.5, weight: .medium, design: .monospaced)).foregroundColor(color)
        }
    }

    /// How full the bar is: « 40 », « 40 % » or « 2/5 »; nothing for a value that is not a number.
    static func part(_ v: String) -> CGFloat? {
        let n = v.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "%", with: "")
            .split(separator: "/").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard let a = n.first ?? nil else { return nil }
        if n.count == 2 {
            guard let b = n[1], b > 0 else { return nil }
            return min(max(a / b, 0), 1)
        }
        return n.count == 1 ? min(max(a / 100, 0), 1) : nil
    }
}

/// The arrow at the end of a web address: opens it in the browser. The whole address shows under the pointer.
struct OpenLink: View {
    let link: WebLink
    let tint: Color
    let size: CGFloat
    /// It is shown on its card.
    var on = false
    /// To see it here, through Tor, rather than in the browser.
    var visit: (() -> Void)?
    @State private var hover = false

    var body: some View {
        Button { if let visit { visit() } else { NSWorkspace.shared.open(link.url) } } label: {
            Image(systemName: "arrow.up.right").font(.system(size: size, weight: .bold))
                .foregroundColor(hover || on ? HushTheme.text : tint)
                .frame(width: size * 2, height: size * 2)
                .background(RoundedRectangle(cornerRadius: size * 0.5, style: .continuous).fill(tint.opacity(hover ? 0.35 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { hover = $0 }
        .help((visit == nil ? tr("Ouvrir dans le navigateur") : on ? tr("Affiché dans les détails") : tr("Voir le site ici, par Tor")) + "\n" + link.url.absoluteString)
        .accessibilityLabel(tr("Ouvrir le lien"))
    }
}

/// The panel to change a value of a card: the box, what it was before, then Remove, More and Save.
struct ValuePanel: View {
    struct Change {
        let before: String?
        let author: String
        let date: Date
    }

    static let width: CGFloat = 320
    let item: Item
    let name: String?
    let change: Change?
    let face: ValueFace
    @Binding var more: Bool
    let link: WebLink?
    let cardOf: (() -> Void)?
    let setFace: (ValueFace) -> Void
    /// The new value; none: nothing changes.
    let done: (String?) -> Void
    let remove: () -> Void
    @State private var draft: String
    @State private var cardName: String
    @State private var copied = false
    @FocusState private var focus: Bool

    init(item: Item, name: String?, history: Change?, face: ValueFace, more: Binding<Bool>, link: WebLink? = nil, cardOf: (() -> Void)? = nil, setFace: @escaping (ValueFace) -> Void,
         done: @escaping (String?) -> Void, remove: @escaping () -> Void) {
        self.item = item
        self.name = name
        change = history
        self.done = done
        self.remove = remove
        self.face = face
        self.link = link
        self.cardOf = cardOf
        _more = more
        self.setFace = setFace
        _cardName = State(initialValue: face.name ?? "")
        _draft = State(initialValue: Self.value(item, name))
    }

    private static func value(_ item: Item, _ name: String?) -> String {
        guard let name else { return item.url ?? "" }
        return item.fields?.first { $0.name == name }?.value ?? ""
    }

    private var clean: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                Text(verbatim: label)
                    .font(.system(size: 12.5, weight: .medium)).foregroundColor(HushTheme.secondary)
                TextField("", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14.5))
                    .foregroundColor(HushTheme.text)
                    .focused($focus)
                    .onSubmit(save)
                    .onExitCommand { done(nil) }
                    .padding(.horizontal, 11)
                    .frame(height: 37)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.black))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(focus ? HushTheme.accent.opacity(0.9) : Color.white.opacity(0.16), lineWidth: 1))
                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(HushTheme.accent.opacity(focus ? 0.28 : 0), lineWidth: 2).padding(-2))
                if let change {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Avant : \(Text(verbatim: change.before ?? "—").foregroundColor(HushTheme.text)) · \(change.author), \(change.date.formatted(.dateTime.locale(Shown.now.formats).day().month(.abbreviated).year().hour().minute()))")
                            .foregroundColor(HushTheme.secondary)
                            .lineLimit(2)
                        Button {
                            if let b = change.before { done(b) } else { remove() }
                        } label: {
                            Text("Annuler cette modification").foregroundColor(HushTheme.accent).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .padding(.top, 2)
                }
                if more { options }
            }
            .padding(.horizontal, 12).padding(.top, 13).padding(.bottom, 14)
            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.75)
            HStack(spacing: 8) {
                Button(action: remove) {
                    HStack(spacing: 7) {
                        Image(systemName: "trash").font(.system(size: 12.5))
                        Text("Supprimer")
                    }
                    .foregroundColor(Color(hex: "#F0696B")).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button { more.toggle() } label: {
                    HStack(spacing: 6) {
                        Text("Plus")
                        Image(systemName: more ? "chevron.up" : "chevron.down").font(.system(size: 9.5, weight: .semibold))
                    }
                    .foregroundColor(more ? HushTheme.accent : HushTheme.secondary)
                    .padding(.horizontal, 9).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(HushTheme.accent.opacity(more ? 0.16 : 0)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
                Button(action: save) {
                    Text("Enregistrer").foregroundColor(HushTheme.onPrimary)
                        .padding(.horizontal, 15).frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(HushTheme.accent))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(clean.isEmpty)
                .opacity(clean.isEmpty ? 0.45 : 1)
            }
            .font(.system(size: 12.5, weight: .semibold))
            .lineLimit(1)
            .padding(.leading, 18).padding(.trailing, 10)
            .frame(height: 49)
        }
        .frame(width: Self.width)
        .floatingPanel()
        .shadow(color: .black.opacity(0.6), radius: 16, y: 8)
        .contentShape(Rectangle())
        .onTapGesture {}
        .onAppear { DispatchQueue.main.async { focus = true } }
    }

    private var label: String { name.map { FieldCatalog.label($0, among: item.fields ?? []) } ?? tr("Lien") }

    private func change(_ f: (inout ValueFace) -> Void) {
        var n = face
        f(&n)
        setFace(n)
    }

    /// How the value looks on this card: applied at once, the name with Save.
    private var options: some View {
        VStack(alignment: .leading, spacing: 12) {
            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.75)
            HStack(spacing: 9) {
                Text("Nom sur cette carte").foregroundColor(HushTheme.secondary).fixedSize()
                TextField(label, text: $cardName)
                    .textFieldStyle(.plain).font(.system(size: 13.5)).foregroundColor(HushTheme.text)
                    .onSubmit(save)
                    .onExitCommand { done(nil) }
                    .padding(.horizontal, 10).frame(height: 32)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
            }
            HStack(spacing: 8) {
                Text("Couleur").foregroundColor(HushTheme.secondary)
                Spacer()
                ForEach(ValueFace.colors, id: \.name) { c in
                    Button { change { $0.color = face.color == c.name ? nil : c.name } } label: {
                        Circle().fill(c.color).frame(width: 20, height: 20)
                            .overlay(Circle().strokeBorder(Color.white, lineWidth: face.color == c.name ? 2 : 0).padding(-3))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 0) {
                ForEach([(nil, tr("Texte")), ("badge", tr("Badge")), ("large", tr("Grand")), ("code", tr("Code")), ("bar", tr("Barre"))]
                        as [(String?, String)], id: \.1) { k, title in
                    Button { change { $0.style = k } } label: {
                        Text(verbatim: title).font(.system(size: 11.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundColor(face.style == k ? HushTheme.accent : HushTheme.secondary)
                            .frame(maxWidth: .infinity).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HushTheme.accent.opacity(face.style == k ? 0.16 : 0)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2.5)
            .overlay(RoundedRectangle(cornerRadius: 10.5, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                GridRow {
                    option(copied ? "checkmark" : "square.on.square", tr("Copier"), on: false) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Self.value(item, name), forType: .string)
                        copied = true
                    }
                    option(face.key == true ? "star.fill" : "star", tr("Point clé"), on: face.key == true) {
                        change { $0.key = face.key == true ? nil : true }
                    }
                }
                GridRow {
                    option("theatermasks", tr("Masquer la valeur"), on: face.masked == true) {
                        change { $0.masked = face.masked == true ? nil : true }
                    }
                    option("eye.slash", tr("Cacher sur la carte"), on: false) { change { $0.hidden = true } }
                }
            }
            if let link { option("arrow.up.forward.square", tr("Ouvrir dans le navigateur, sans Tor"), on: false) { NSWorkspace.shared.open(link.url) } }
            if let cardOf { option("network", tr("Créer la carte de cette IP"), on: false, cardOf) }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.top, 5)
    }

    private func option(_ symbol: String, _ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 11.5)).frame(width: 15)
                    .foregroundColor(on ? HushTheme.accent : HushTheme.secondary)
                Text(verbatim: title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    .foregroundColor(on ? HushTheme.accent : HushTheme.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func save() {
        guard !clean.isEmpty else { return }
        let n = cardName.trimmingCharacters(in: .whitespacesAndNewlines)
        if n != (face.name ?? "") { change { $0.name = n.isEmpty ? nil : n } }
        done(clean == Self.value(item, name) ? nil : clean)
    }
}

/// Four points joined by lines: a thing of no listed type.
struct NodesIcon: Shape {
    func path(in r: CGRect) -> Path {
        let k = r.width * 0.13
        let at = [(0.5, 0.13), (0.13, 0.5), (0.87, 0.5), (0.5, 0.87)].map {
            CGPoint(x: r.minX + r.width * $0.0, y: r.minY + r.height * $0.1)
        }
        var p = Path()
        for c in at { p.addEllipse(in: CGRect(x: c.x - k, y: c.y - k, width: 2 * k, height: 2 * k)) }
        for (a, b) in [(0, 1), (1, 2), (2, 3)] {
            let d = hypot(at[b].x - at[a].x, at[b].y - at[a].y)
            let v = CGPoint(x: (at[b].x - at[a].x) / d * k, y: (at[b].y - at[a].y) / d * k)
            p.move(to: CGPoint(x: at[a].x + v.x, y: at[a].y + v.y))
            p.addLine(to: CGPoint(x: at[b].x - v.x, y: at[b].y - v.y))
        }
        return p
    }
}

/// Two arcs that follow the bottom right corner of a card, to make it larger.
private struct CardGrip: View {
    let tint: Color
    let zoom: CGFloat
    /// The square it takes in the corner; big enough to be caught when the card is small.
    static func side(_ zoom: CGFloat) -> CGFloat { max(HushTheme.corner * zoom, 16) }
    @State private var hover = false

    var body: some View {
        let side = Self.side(zoom), corner = HushTheme.corner * zoom, gap = min(max(4 * zoom, 2.5), 6)
        Path { p in
            // the same centre as the card's own corner
            let c = CGPoint(x: side - corner, y: side - corner)
            for (i, spread) in [30.0, 24.0].enumerated() {
                let r = corner - gap * CGFloat(i + 1)
                guard r > 1 else { continue }
                let from = Angle.degrees(45 - spread)
                p.move(to: CGPoint(x: c.x + r * cos(from.radians), y: c.y + r * sin(from.radians)))
                p.addArc(center: c, radius: r, startAngle: from, endAngle: .degrees(45 + spread), clockwise: false)
            }
        }
        .stroke(hover ? tint : HushTheme.secondary, style: StrokeStyle(lineWidth: min(max(1.1 * zoom, 0.8), 1.6), lineCap: .round))
        .frame(width: side, height: side)
        .contentShape(Rectangle())
        .pointerStyle(.frameResize(position: .bottomTrailing))
        .onHover { hover = $0 }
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
                // nothing on a plain line until the pointer comes
                Circle()
                    .fill(HushTheme.window)
                    .overlay(Circle().strokeBorder(selected ? accent : HushTheme.text, lineWidth: 1.2))
                    .frame(width: 9, height: 9)
                    .opacity(hover || selected ? 1 : 0)
                    .frame(width: 20, height: 20)
            } else {
                Text(label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(selected ? HushTheme.text : (hover ? HushTheme.body : HushTheme.secondary))
                    .lineLimit(1)
                    .padding(.horizontal, 9)
                    .frame(height: 21)
                    .background(Capsule().fill(HushTheme.window))
                    // the name sits in the line; an outline only when it is pointed at or selected
                    .overlay(Capsule().strokeBorder(selected ? accent : HushTheme.edge, lineWidth: 1).opacity(hover || selected ? 1 : 0))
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
                    EntityTypeItems { entityType = $0 }
                } label: {
                    GlyphLabel(EntityTypes.label(entityType), symbol: EntityTypes.symbol(entityType))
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
        .floatingPanel()
        .shadow(color: .black.opacity(0.7), radius: 24, y: 10)
        .onAppear { focus = true }
    }

    private var placeholder: String {
        switch kind {
        case .entity: tr("Nom, domaine, adresse…")
        case .link: "https://…"
        default: tr("Titre de la note")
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

    var body: some View {
        Button("Ouvrir…") { store.openItem(item.uuid) }
        Divider()
        Menu("Couleur") {
            ForEach(CardColor.allCases) { c in
                Button(c.label) { store.update(item.uuid, ["color": c.rawValue]) }
            }
            Divider()
            Button("Par défaut") { store.update(item.uuid, ["color": ""]) }
        }
        if item.kind == .entity {
            Menu("Type") {
                EntityTypeItems { t in store.update(item.uuid, ["entity_type": t]) }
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

/// Bottom left: zoom, the whole graph, find a card, the minimap.
private struct GraphZoomBar: View {
    let zoom: CGFloat
    @Binding var map: Bool
    let finding: Bool
    /// Multiplies the zoom; nil is back to 100 %.
    let scale: (CGFloat?) -> Void
    let fit: () -> Void
    let find: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            GraphBarButton(symbol: "minus", help: tr("Réduire")) { scale(1 / 1.2) }
            Button { scale(nil) } label: {
                Text(verbatim: "\(Int((zoom * 100).rounded()))%").font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(HushTheme.text).frame(width: 46, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Revenir à 100 %")
            GraphBarButton(symbol: "plus", help: tr("Agrandir")) { scale(1.2) }
            Rectangle().fill(Color.white.opacity(0.14)).frame(width: 1, height: 16).padding(.horizontal, 4)
            GraphBarButton(symbol: "viewfinder", help: tr("Tout voir")) { fit() }
            GraphBarButton(symbol: "", help: tr("Trouver sur le graphe"), on: finding) { find() }
            GraphBarButton(symbol: "map", help: map ? tr("Cacher la mini-carte") : tr("Afficher la mini-carte"), on: map) { map.toggle() }
        }
        .modifier(GraphBar())
    }
}

private struct GraphHit: Hashable {
    let item: UUID?
    let mark: String?
}

/// Under the tools: goes from one result to the next on the graph.
private struct GraphFindBar: View {
    let search: (String) -> [GraphHit]
    let show: (GraphHit) -> Void
    let select: ([GraphHit]) -> Void
    let close: () -> Void
    @State private var text = ""
    @State private var at = 0
    @FocusState private var focus: Bool

    var body: some View {
        let list = search(text)
        HStack(spacing: 2) {
            FindIcon().foregroundColor(HushTheme.secondary).frame(width: 22).padding(.trailing, 7)
            TextField(tr("Trouver sur le graphe"), text: $text)
                .textFieldStyle(.plain).font(.system(size: 13.5)).foregroundColor(HushTheme.text)
                .focused($focus)
                .onSubmit {
                    move(NSEvent.modifierFlags.contains(.shift) ? -1 : 1, list)
                    focus = true
                }
                .onExitCommand(perform: close)
            if !text.isEmpty {
                Text(verbatim: list.isEmpty ? tr("Rien trouvé") : "\(min(at, list.count - 1) + 1)/\(list.count)")
                    .font(.system(size: 11.5)).monospacedDigit().foregroundColor(HushTheme.muted).lineLimit(1).fixedSize().padding(.trailing, 4)
            }
            Group {
                GraphBarButton(symbol: "chevron.up", help: tr("Résultat précédent")) { move(-1, list) }
                GraphBarButton(symbol: "chevron.down", help: tr("Résultat suivant")) { move(1, list) }
                GraphBarButton(symbol: "cursorarrow", help: tr("Sélectionner les résultats")) { select(list) }
            }
            .disabled(list.isEmpty)
            GraphBarButton(symbol: "xmark", help: tr("Fermer"), action: close)
        }
        .padding(.leading, 13).padding(.trailing, 7)
        .frame(width: 440, height: 42)
        .floating(Capsule())
        .contentShape(Rectangle())
        .onTapGesture {}
        .onAppear { DispatchQueue.main.async { focus = true } }
        .onChange(of: text) { _, t in
            at = 0
            if let f = search(t).first { show(f) }
        }
    }

    private func move(_ d: Int, _ list: [GraphHit]) {
        guard !list.isEmpty else { return }
        at = (min(at, list.count - 1) + d + list.count) % list.count
        show(list[at])
    }
}

private struct FindIcon: View {
    var body: some View {
        ZStack {
            Image(systemName: "viewfinder").font(.system(size: 13, weight: .medium))
            Image(systemName: "magnifyingglass").font(.system(size: 6.5, weight: .bold))
        }
    }
}

/// Bottom right: back and forth through what was just done.
private struct GraphUndoBar: View {
    let canUndo: Bool
    let canRedo: Bool
    let undo: () -> Void
    let redo: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            GraphBarButton(symbol: "arrow.uturn.backward", help: tr("Annuler") + " — ⌘Z") { undo() }.disabled(!canUndo)
            GraphBarButton(symbol: "arrow.uturn.forward", help: tr("Rétablir") + " — ⇧⌘Z") { redo() }.disabled(!canRedo)
        }
        .modifier(GraphBar())
    }
}

private struct GraphBar: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(4)
            .floating(Capsule())
    }
}

struct GraphBarButton: View {
    let symbol: String
    /// Instead of a symbol.
    var words = ""
    let help: String
    var on = false
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Group {
                if !words.isEmpty { Text(verbatim: words).font(.system(size: 12, weight: .semibold)) } else if symbol.isEmpty { FindIcon() } else { Image(systemName: symbol).font(.system(size: 13, weight: .medium)) }
            }
            .foregroundColor(on ? HushTheme.accent : HushTheme.text.opacity(enabled ? 1 : 0.35))
            .frame(width: 30, height: 30)
            .background(Circle()
                .fill(on ? HushTheme.accent.opacity(0.16) : Color.white.opacity(hover && enabled ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(Text(verbatim: help))
        .accessibilityLabel(Text(verbatim: help))
    }
}
