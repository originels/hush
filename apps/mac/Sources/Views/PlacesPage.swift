import SwiftUI

/// A place of a card. Without a precision, Hush did not understand it, or it could be one of `choices`.
struct CardPlace: Decodable, Hashable, Sendable {
    struct Choice: Decodable, Hashable, Sendable {
        let label: String
    }

    let item: UUID
    /// The detail it is in. None: the title of the card.
    let field: String?
    /// As it was written.
    let value: String
    /// « exact », « city » or « country ».
    let precision: String?
    let lat: Double?
    let lon: Double?
    let city: String?
    let country: String?
    let countryName: String?
    let choices: [Choice]?
}

/// The cards of a project on the globe. It is made of the places in their details, and keeps nothing of its own.
struct PlacesPage: View {
    @EnvironmentObject var store: VaultStore
    @State private var found: [CardPlace]?
    @State private var land: Land?
    @State private var filter = DateFilter.all
    @State private var choosing = false
    /// The card a place is being added to.
    @State private var placing: Item?

    var body: some View {
        let shown = (found ?? []).compactMap { p in store.item(p.item).map { (p, $0) } }.filter { filter.takes($0.1) }
        let groups = Self.gathered(shown.filter { $0.0.precision != nil }), unread = shown.filter { $0.0.precision == nil }
        let countries = Set(groups.compactMap(\.place.code)).count
        PageFrame(title: tr("Lieux"), subtitle: groups.isEmpty ? store.current?.tree.title ?? ""
                  : [tr("\(groups.count) lieux"), countries > 0 ? tr("\(countries) pays") : nil].compactMap { $0 }.joined(separator: " · ")) {
            HStack(spacing: 6) {
                ForEach(DateFilter.allCases, id: \.self) { f in FilterPill(title: f.title, on: f == filter) { filter = f } }
                add.padding(.leading, 6)
            }
        } content: {
            if let land, found != nil {
                GlobeBoard(land: land, groups: groups, unread: unread, empty: filter == .all ? tr("Aucun lieu") : tr("Rien trouvé"), hint: filter == .all,
                           cities: { await store.cities(in: $0) }, open: { store.openItem($0) },
                           show: { i in if let inv = store.currentInvestigation { store.open(inv); store.toShow = i } }, settle: settle)
                    // another project: another side of the world
                    .id(store.currentInvestigation)
                    // the map goes to the edges of the window
                    .padding([.horizontal, .bottom], -GlobeBoard.margin)
            } else {
                Color.clear
            }
        }
        .task(id: store.items) {
            if land == nil, let a = await store.atlas() { land = await Task.detached { Land(a) }.value }
            found = await store.places()
        }
        .onDisappear { Streets.shared.forget() }
        .sheet(item: $placing) { CardSheet(editing: $0, asking: "Ville").environmentObject(store).background(Color.black) }
    }

    private var add: some View {
        Button { choosing = true } label: { Label("Ajouter un lieu", systemImage: "plus").fixedSize() }
            .buttonStyle(HushButtonStyle(primary: true))
            .help("Choisis une carte, puis écris sa ville")
            .popover(isPresented: $choosing, arrowEdge: .bottom) {
                GraphPicker(prompt: tr("Choisis la carte à placer"), empty: tr("Rien encore"), items: store.items) { i in
                    choosing = false
                    // the window opens once this one is gone
                    DispatchQueue.main.async { placing = i }
                } close: { choosing = false }
            }
    }

    /// Writes one of the cities a name could be in its stead, in the detail it was read in.
    private func settle(_ p: CardPlace, _ i: Item, _ label: String) {
        var all = (i.fields ?? []).map { ["name": $0.name, "value": $0.value] }
        if let n = (i.fields ?? []).firstIndex(where: { $0.name == p.field && $0.value.trimmingCharacters(in: .whitespacesAndNewlines) == p.value }) {
            all[n]["value"] = label
        } else if p.field == nil {
            all.append(["name": "Ville", "value": label])
        } else {
            return store.openItem(i.uuid)
        }
        store.update(i.uuid, ["fields": all])
    }

    static func gathered(_ all: [(CardPlace, Item)]) -> [PlaceGroup] {
        var order: [String] = [], cards: [String: [(CardPlace, Item)]] = [:]
        for (p, i) in all {
            guard let lat = p.lat, let lon = p.lon else { continue }
            let key = p.precision == "country" ? p.country ?? "" : String(format: "%.3f,%.3f", lat, lon)
            if cards[key] == nil { order.append(key) }
            cards[key, default: []].append((p, i))
        }
        return order.compactMap { key in
            guard let list = cards[key], let (p, i) = list.first, let lat = p.lat, let lon = p.lon else { return nil }
            // a point without a city goes by its card
            let name = p.city ?? (p.precision == "exact" ? i.title : p.countryName ?? p.value)
            return PlaceGroup(place: GlobePlace(id: key, name: name, country: p.countryName, code: p.country, only: p.precision == "country", lat: lat, lon: lon, count: list.count),
                              cards: list.map { PlacedCard(place: $0.0, item: $0.1) })
        }
    }
}

struct PlacedCard: Identifiable {
    let place: CardPlace
    let item: Item
    var id: String { "\(place.item) \(place.field ?? "") \(place.value)" }
    /// The detail it was read in, as the app names it.
    var label: String? { place.field.map { FieldCatalog.label($0, among: item.fields ?? []) } }
}

struct PlaceGroup: Identifiable {
    let place: GlobePlace
    let cards: [PlacedCard]
    var id: String { place.id }
}

/// The globe, and what floats over it.
struct GlobeBoard: View {
    let land: Land
    let groups: [PlaceGroup]
    let unread: [(CardPlace, Item)]
    let empty: String
    let hint: Bool
    let cities: ([String: [Double]]) async -> [CityName]
    let open: (UUID) -> Void
    let show: (UUID) -> Void
    let settle: (CardPlace, Item, String) -> Void

    @Environment(\.accessibilityReduceMotion) private var still
    @State private var stance: Stance
    /// On its way to another place: from where, to where, since when.
    @State private var trip: (from: Stance, to: Stance, since: Date)?
    @State private var chosen: Set<String> = []
    @State private var asking = false
    @State private var named: [CityName] = []
    @State private var painter = GlobePainter()
    @State private var size = CGSize.zero
    @State private var pulled: CGSize?
    @State private var pinch: Double?
    @State private var lastClick: (at: CGPoint, when: Date)?
    /// Moving it draws nothing again, unless it comes over a place.
    @State private var pointer = Pointer()
    @State private var overSpot = false
    @ObservedObject private var streets = Streets.shared
    /// The pointer is over a list, which scrolls by itself.
    @State private var overList = false
    @State private var monitor: Any?
    @FocusState private var focused: Bool

    private final class Pointer { var at: CGPoint? }

    private static let long = 0.65
    /// Of the page, which what floats keeps.
    static let margin: CGFloat = 20

    init(land: Land, groups: [PlaceGroup], unread: [(CardPlace, Item)], empty: String, hint: Bool, cities: @escaping ([String: [Double]]) async -> [CityName],
         open: @escaping (UUID) -> Void, show: @escaping (UUID) -> Void, settle: @escaping (CardPlace, Item, String) -> Void, stance: Stance? = nil) {
        self.land = land
        self.groups = groups
        self.unread = unread
        self.empty = empty
        self.hint = hint
        self.cities = cities
        self.open = open
        self.show = show
        self.settle = settle
        _stance = State(initialValue: stance ?? Self.facing(groups.map(\.place)))
    }

    /// The side of the world where most of the places are.
    private static func facing(_ places: [GlobePlace]) -> Stance {
        let sum = places.reduce(SIMD3<Double>()) { $0 + Land.point($1.lon, $1.lat, seam: false).at * Double($1.count) }
        guard (sum * sum).sum().squareRoot() > 0.1 else { return Stance() }
        let lat = atan2(sum.z, (sum.x * sum.x + sum.y * sum.y).squareRoot()) * 180 / .pi
        return Stance(lon: atan2(sum.y, sum.x) * 180 / .pi, lat: min(40, max(-40, lat)))
    }

    private func now(_ date: Date = .now) -> Stance {
        guard let trip else { return stance }
        return trip.from.toward(trip.to, min(1, max(0, date.timeIntervalSince(trip.since) / Self.long)))
    }
    private func view(_ s: Stance) -> GlobeView { GlobeView(s, size, top: 0, opened: streets.opened) }

    var body: some View {
        let places = groups.map(\.place)
        TimelineView(.animation(paused: trip == nil)) { time in
            // what arrives is drawn at once
            let opened = streets.opened, _ = streets.arrived
            Canvas { ctx, size in
                let v = GlobeView(now(time.date), size, top: 0, opened: opened)
                ctx.withCGContext { painter.draw(land, places, chosen: chosen, cities: named, in: v, $0) }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .contentShape(Rectangle())
        .gesture(pull)
        .simultaneousGesture(MagnifyGesture()
            .onChanged { v in
                rest()
                let was = pinch ?? 1
                pinch = v.magnification
                stance = view(stance).closer(v.magnification / max(0.01, was), to: v.startLocation)
            }
            .onEnded { _ in pinch = nil })
        .onContinuousHover { phase in
            if case .active(let p) = phase { pointer.at = p } else { pointer.at = nil }
            let over = pointer.at.flatMap(spot) != nil
            if over != overSpot { overSpot = over }
        }
        .pointerStyle(pulled != nil ? .grabActive : overSpot ? .link : .grabIdle)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: [.down, .repeat], action: key)
        .accessibilityLabel(Text(verbatim: tr("Lieux")))
        .accessibilityChildren {
            ForEach(places) { p in
                Button { chosen = [p.id] } label: { Text(verbatim: "\(p.name), " + tr("\(p.count) éléments")) }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .overlay(alignment: .trailing) { card.padding(.trailing, Self.margin) }
        .overlay(alignment: .bottomLeading) { misread.padding([.leading, .bottom], Self.margin) }
        .overlay(alignment: .bottomTrailing) { bar.padding([.trailing, .bottom], Self.margin) }
        .overlay(alignment: .bottom) { if places.isEmpty { nothing } }
        .overlay(alignment: .bottom) { if size != .zero { offer(view(trip == nil ? stance : now())) } }
        .clipped()
        .task(id: trip?.since) {
            guard trip != nil else { return }
            try? await Task.sleep(for: .seconds(Self.long))
            if !Task.isCancelled { rest() }
        }
        .task(id: trip == nil ? size == .zero ? nil : view(stance).sight : nil) {
            guard trip == nil, size != .zero, let box = view(stance).sight else { return }
            // once the view rests
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            let list = await cities(box)
            if !Task.isCancelled { named = list }
        }
        .task(id: trip == nil && size != .zero ? Looked(stance: stance, size: size, zones: streets.zones?.count, arrived: streets.arrived, on: streets.on) : nil) {
            guard trip == nil, size != .zero else { return }
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            let v = view(stance)
            // back to the cities, rather than nothing at all
            if stance.near > v.most * 1.01, streets.isLost(v) {
                var to = stance
                to.near = v.most
                fly(to)
            } else {
                streets.look(v)
            }
        }
        .onChange(of: groups.map(\.id)) { _, now in chosen.formIntersection(now) }
        .onAppear {
            focused = true
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: wheel)
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }

    // MARK: Moving

    /// Stops where it is.
    private func rest() {
        guard trip != nil else { return }
        stance = now()
        trip = nil
    }

    private func fly(_ to: Stance) {
        var to = to
        to.lat = min(78, max(-78, to.lat))
        rest()
        to.near = min(max(stance.near, view(to).most), max(0.7, to.near))
        if still { stance = to } else { trip = (stance, to, .now) }
    }
    private func toGlobe() { fly(Stance(lon: now().lon, lat: min(45, max(-45, now().lat)))) }
    private func step(_ f: Double) {
        var s = trip?.to ?? stance
        s.near *= f
        fly(s)
    }

    private func spot(_ p: CGPoint) -> GlobeSpot? {
        guard size != .zero else { return nil }
        return GlobeSpot.all(groups.map(\.place), in: view(now())).first { hypot($0.at.x - p.x, $0.at.y - p.y) < 16 }
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                rest()
                focused = true
                if pulled == nil, hypot(g.translation.width, g.translation.height) < 3 { return }
                let was = pulled ?? .zero
                pulled = g.translation
                stance = view(stance).slid(g.translation.width - was.width, g.translation.height - was.height)
            }
            .onEnded { g in
                defer { pulled = nil }
                guard pulled == nil else { return }
                let double = lastClick.map { g.time.timeIntervalSince($0.when) < NSEvent.doubleClickInterval && hypot($0.at.x - g.location.x, $0.at.y - g.location.y) < 6 } ?? false
                lastClick = double ? nil : (g.location, g.time)
                click(g.location, double: double)
            }
    }

    private func click(_ p: CGPoint, double: Bool) {
        let v = view(stance)
        guard let s = spot(p) else {
            if double {
                var to = v.slid(v.centre.x - p.x, v.centre.y - p.y)
                to.near *= 2.5
                fly(to)
            }
            chosen = []
            return
        }
        // several places in one: closer, until they come apart
        if s.places.count > 1, stance.near < v.most * 0.95 {
            fly(Stance(lon: s.places[0].lon, lat: s.places[0].lat, near: max(v.end, stance.near * 2.2)))
        } else {
            chosen = Set(s.places.map(\.id))
        }
    }

    private func wheel(_ e: NSEvent) -> NSEvent? {
        guard let p = pointer.at, !overList, let w = e.window, w.attachedSheet == nil, !w.isSheet else { return e }
        rest()
        let by = min(240, max(-240, e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 12)))
        if by != 0 { stance = view(stance).closer(exp(by * 0.0025), to: p) }
        return nil
    }

    private func key(_ k: KeyPress) -> KeyPress.Result {
        guard k.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
        let arrows: [KeyEquivalent: (Double, Double)] = [.leftArrow: (60, 0), .rightArrow: (-60, 0), .upArrow: (0, 60), .downArrow: (0, -60)]
        if let a = arrows[k.key] {
            rest()
            stance = view(stance).slid(a.0, a.1)
            return .handled
        }
        switch k.characters {
        case "+", "=": step(1.4)
        case "-": step(1 / 1.4)
        case "0": toGlobe()
        default:
            guard k.key == .escape, !chosen.isEmpty || asking else { return .ignored }
            chosen = []
            asking = false
        }
        return .handled
    }

    // MARK: What floats

    /// What the streets on the screen depend on.
    private struct Looked: Equatable {
        let stance: Stance
        let size: CGSize
        let zones: Int?
        let arrived: Int
        let on: Bool
    }

    /// Asked once, before anything is asked of GitHub; then who made the map.
    @ViewBuilder private func offer(_ v: GlobeView) -> some View {
        if streets.isOffered(v) {
            VStack(spacing: 4) {
                Text("Afficher les rues ?").font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
                Text("Elles viennent du GitHub de Hush, par petits morceaux quand tu zoomes, et rien n'est gardé sur ton ordinateur. GitHub voit ton adresse IP et peut deviner la zone que tu regardes.")
                    .font(.system(size: 12)).foregroundColor(HushTheme.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Non merci") { streets.choose(false) }.buttonStyle(HushButtonStyle())
                    Button("Afficher les rues") { streets.choose(true) }.buttonStyle(HushButtonStyle(primary: true))
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .frame(width: 420)
            .floatingPanel()
            .padding(.bottom, Self.margin + 52)
        } else if streets.on, !streets.opened.isEmpty, Streets.level(v.zoom) != nil {
            Text(verbatim: "© OpenStreetMap").font(.system(size: 10)).foregroundColor(HushTheme.secondary).shadow(color: .black, radius: 2).padding(.bottom, 8).allowsHitTesting(false)
        }
    }

    private var bar: some View {
        HStack(spacing: 2) {
            if (trip?.to ?? stance).near > 1.05 { GraphBarButton(symbol: "globe", help: tr("Revenir au globe")) { toGlobe() } }
            GraphBarButton(symbol: "minus", help: tr("Réduire")) { step(1 / 1.8) }
            GraphBarButton(symbol: "plus", help: tr("Agrandir")) { step(1.8) }
        }
        .padding(4)
        .floating(Capsule())
    }

    @ViewBuilder private var card: some View {
        let mine = groups.filter { chosen.contains($0.id) }
        if let first = mine.first {
            let countries = mine.compactMap(\.place.country).filter { $0 != first.place.name }
            let about = mine.allSatisfy(\.place.only) ? tr("Le pays est connu, pas la ville") : countries.enumerated().filter { countries.firstIndex(of: $1) == $0 }.map(\.element).joined(separator: ", ")
            let cards = mine.flatMap(\.cards)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: mine.map(\.place.name).joined(separator: ", ")).font(.system(size: 15, weight: .semibold)).foregroundColor(HushTheme.text)
                        if !about.isEmpty { Text(verbatim: about).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary) }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    GraphBarButton(symbol: "xmark", help: tr("Fermer")) { chosen = [] }
                }
                .padding(.leading, 8).padding(.vertical, 4)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(cards) { c in PlacedRow(card: c, open: { open(c.item.uuid) }, show: { show(c.item.uuid) }) }
                    }
                }
                .frame(height: min(CGFloat(cards.count) * 48, max(96, size.height - 260)))
            }
            .padding(6)
            .frame(width: 290)
            .floatingPanel()
            .onHover { overList = $0 }
            .onDisappear { overList = false }
        }
    }

    /// What was not understood is shown as it was written, never guessed.
    @ViewBuilder private var misread: some View {
        if !unread.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if asking {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(unread.enumerated()), id: \.offset) { n, x in
                                if n > 0 { Rectangle().fill(HushTheme.line).frame(height: 1) }
                                line(PlacedCard(place: x.0, item: x.1))
                            }
                        }
                    }
                    .frame(height: min(CGFloat(unread.count) * 53, 320))
                    .padding(.horizontal, 14).padding(.vertical, 4)
                    .frame(width: 420)
                    .floatingPanel()
                    .onHover { overList = $0 }
                    .onDisappear { overList = false }
                }
                Button { asking.toggle() } label: {
                    HStack(spacing: 8) {
                        Circle().fill(HushTheme.amber).frame(width: 8, height: 8)
                        Text(verbatim: tr("\(unread.count) lieux à préciser")).font(.system(size: 12, weight: .medium)).foregroundColor(HushTheme.text)
                    }
                    .padding(.horizontal, 12).frame(height: 28)
                    .floating(Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func line(_ c: PlacedCard) -> some View {
        let choices = c.place.choices ?? []
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: c.place.value).font(.system(size: 13, weight: .medium)).foregroundColor(HushTheme.text)
                Text(verbatim: [c.item.title, c.label, choices.isEmpty ? tr("pas compris") : tr("plusieurs villes ont ce nom")].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if choices.isEmpty {
                Button("Corriger") { open(c.item.uuid) }.buttonStyle(HushButtonStyle())
            } else {
                Menu("Choisir") {
                    ForEach(choices, id: \.self) { o in Button { settle(c.place, c.item, o.label) } label: { Text(verbatim: o.label) } }
                }
                .menuStyle(.button).buttonStyle(HushButtonStyle()).menuIndicator(.hidden).fixedSize()
            }
        }
        .frame(height: 52)
    }

    private var nothing: some View {
        VStack(spacing: 4) {
            Text(verbatim: empty).font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
            if hint {
                Text("Écris une ville, un pays ou des coordonnées dans les détails d'une carte : elle se place ici toute seule.")
                    .font(.system(size: 12)).foregroundColor(HushTheme.secondary).multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(maxWidth: 380)
        .floatingPanel()
        .padding(.bottom, Self.margin + 8)
    }
}

private struct PlacedRow: View {
    let card: PlacedCard
    let open: () -> Void
    let show: () -> Void
    @State private var hover = false

    var body: some View {
        let item = card.item
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Glyph(item.symbol, size: 13).foregroundColor(item.tint)
                        .frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(item.tint.opacity(0.14)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.title).font(.system(size: 13, weight: .medium)).foregroundColor(HushTheme.text).truncationMode(.middle)
                        Text(verbatim: [item.shownType, card.label].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8).frame(height: 48)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(hover ? 0.06 : 0)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .onHover { hover = $0 }
            GraphBarButton(symbol: "point.3.connected.trianglepath.dotted", help: tr("Voir sur le graphe"), action: show)
        }
    }
}
