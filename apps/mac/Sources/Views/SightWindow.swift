import SwiftUI

/// The large map of a card. It fills its window; the name, the facts, the cross and the choice between 2D and 3D float over it.
struct SightWindow: View {
    let sight: Sight
    let item: Item
    /// What the sidebar takes on each side.
    var beside: (left: CGFloat, right: CGFloat) = (0, 0)
    let close: () -> Void
    @EnvironmentObject var store: VaultStore
    @ObservedObject private var streets = Streets.shared
    @State private var solid = true
    @State private var more: Registers.Answer?
    @State private var asking = false
    @State private var trouble: String?

    private var way: TripWay { TripWay.of(item) }
    /// Those that have a height to show.
    private var hasSolid: Bool { sight.isSquare || sight.isTrip }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HushTheme.corner, style: .continuous)
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea().onTapGesture(perform: close)
            GeometryReader { geo in
                Group {
                    if sight.isTrip { TripMap(sight: sight, way: way, size: geo.size, solid: solid) }
                    else if sight.isShape { ShapeMap(sight: sight, size: geo.size) }
                    else { StreetMap(sight: sight, size: geo.size, solid: solid && sight.isSquare) }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .background(Color.black)
            .overlay(alignment: .topLeading) { about.padding(16) }
            .overlay(alignment: .topTrailing) {
                GraphBarButton(symbol: "xmark", help: tr("Fermer"), action: close).padding(4).floating(Capsule()).padding(16)
            }
            .overlay(alignment: .bottom) { if hasSolid { choice.padding(18) } }
            .clipShape(shape)
            .overlay(shape.strokeBorder(HushTheme.edge, lineWidth: 1).allowsHitTesting(false))
            .frame(maxWidth: 1180, maxHeight: 820)
            .padding(36)
            .padding(.leading, beside.left)
            .padding(.trailing, beside.right)
        }
        .transition(.opacity)
    }

    private var choice: some View {
        HStack(spacing: 2) {
            GraphBarButton(symbol: "", words: "3D", help: tr("En relief"), on: solid) { solid = true }
            GraphBarButton(symbol: "", words: "2D", help: tr("Vu de dessus"), on: !solid) { solid = false }
        }
        .padding(4)
        .floating(Capsule())
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(verbatim: sight.title).font(.system(size: 16, weight: .semibold)).foregroundColor(HushTheme.text).lineLimit(2)
            let all = facts
            if !all.isEmpty {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 5) {
                    ForEach(all, id: \.name) { f in
                        GridRow {
                            Text(verbatim: f.name).foregroundColor(HushTheme.secondary)
                            Text(verbatim: f.value).foregroundColor(HushTheme.text).textSelection(.enabled).lineLimit(2)
                        }
                    }
                }
                .font(.system(size: 12))
            }
            if sight.kind == "ip" { asks }
        }
        .frame(maxWidth: 300, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 15).padding(.vertical, 13)
        .floatingPanel()
    }

    private var facts: [Field] {
        var all: [Field] = []
        let add = { (n: String, v: String?) in if let v, !v.isEmpty, v != sight.title { all.append(Field(name: n, value: v)) } }
        if sight.isTrip {
            let t = Trip(item, sight)
            add(tr("Transport"), way.label)
            add(tr("Durée"), t.lasts)
            add(tr("À vol d'oiseau"), TripArt(sight, air: true).map { Measurement(value: $0.km, unit: UnitLength.kilometers).formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0)).locale(appLocale))) })
            add(tr("Étapes"), sight.stops.flatMap { $0.count > 2 ? $0[1..<($0.count - 1)].map(\.name).joined(separator: ", ") : nil })
            return all
        }
        if sight.kind == "ip" {
            let a = IPBook.look(sight.value), p = a?.found?.place
            add(tr("Ville"), p?.city)
            add(tr("Région"), p?.region)
            add(tr("Pays"), p.flatMap { appLocale.localizedString(forRegionCode: $0.country) })
            add(tr("Opérateur"), a?.found?.network?.name)
            add("ASN", a?.found?.network.map { "AS\($0.asn)" })
            if let more { all += more.facts }
            return all
        }
        add(tr("Ville"), ["address", "coordinates", "quarter", "district", "postal"].contains(sight.kind) ? sight.city : nil)
        add(tr("Département"), sight.department)
        add(tr("Région"), sight.regionName?.replacingOccurrences(of: " Region", with: "").replacingOccurrences(of: "Région ", with: ""))
        add(tr("Pays"), sight.kind == "country" ? nil : sight.countryName)
        add(tr("Habitants"), sight.people.map { $0.formatted(.number.locale(appLocale)) })
        add(tr("Fuseau horaire"), (sight.zone ?? (sight.kind == "zone" ? sight.value : nil)).flatMap(Zones.read).map(Zones.offset))
        if !["continent", "zone", "country", "region", "department"].contains(sight.kind), let s = SightArt.shared.spot(sight) {
            add(tr("Coordonnées"), Self.written(s.lat, s.lon))
        }
        return all
    }

    static func written(_ lat: Double, _ lon: Double) -> String {
        let n = { (v: Double) in abs(v).formatted(.number.precision(.fractionLength(4)).locale(appLocale)) }
        return "\(n(lat))° \(lat < 0 ? "S" : "N"), \(n(lon))° \(lon < 0 ? tr("O") : "E")"
    }

    /// What is known here, and what the public registers could add.
    @ViewBuilder private var asks: some View {
        let known = IPBook.look(sight.value)
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: known?.isPublic == false ? tr("Adresse d'un réseau privé : elle n'est nulle part sur la carte.")
                : more?.relay == true ? tr("C'est un relais Tor. Le lieu est celui du relais, pas de la personne.")
                : known?.found == nil ? tr("Rien sur cette adresse sur cet appareil.")
                : tr("Trouvé sur cet appareil, sans rien demander à personne. La zone est estimée."))
                .foregroundColor(HushTheme.secondary).fixedSize(horizontal: false, vertical: true)
            if known?.isPublic == true, more == nil {
                Button(asking ? tr("Connexion par Tor…") : tr("Compléter par Tor")) { complete() }.buttonStyle(HushButtonStyle()).disabled(asking)
                    .help(tr("Demande aux registres publics à qui est cette plage d'adresses. L'adresse elle-même n'est jamais contactée."))
            }
            if let trouble { Text(verbatim: trouble).foregroundColor(HushTheme.amber).fixedSize(horizontal: false, vertical: true) }
        }
        .font(.system(size: 11.5))
    }

    private func complete() {
        asking = true
        trouble = nil
        Task {
            do { more = try await Registers.ask(sight.value, store) } catch { trouble = tr("Les registres n'ont pas répondu par Tor.") }
            asking = false
        }
    }
}

/// A region, a country… alone, as large as it can be.
private struct ShapeMap: View {
    let sight: Sight
    let size: CGSize
    @State private var image: CGImage?

    var body: some View {
        ZStack { if let image { Image(decorative: image, scale: 2).resizable() } }
            .frame(width: size.width, height: size.height)
            .task(id: "\(sight.hashValue)\(size)") {
                let ask = try? JSONSerialization.data(withJSONObject: SightArt.area(sight)), size = size
                image = await Task.detached {
                    guard let ask, let a: Area = try? HushCore.decode(take(hush_map(String(decoding: ask, as: UTF8.self)))) else { return nil }
                    return ShapeArt.draw(a, size: size, scale: 2, big: true)
                }.value ?? image
            }
    }
}

/// A trip: pulled, it turns and leans.
private struct TripMap: View {
    let sight: Sight
    let way: TripWay
    let size: CGSize
    let solid: Bool
    @State private var look = TripArt.Look.leaning
    @State private var from: TripArt.Look?
    @State private var shown: (image: CGImage, trip: TripArt, frame: TripArt.Frame)?
    @Environment(\.accessibilityReduceMotion) private var still

    private struct Key: Equatable {
        let look: TripArt.Look
        let size: CGSize
        let way: TripWay
    }

    var body: some View {
        ZStack {
            if let shown {
                Image(decorative: shown.image, scale: 2).resizable().frame(width: shown.frame.size.width, height: shown.frame.size.height)
                if !still { Traveller(trip: shown.trip, frame: shown.frame, moves: true, radius: 4) }
            }
        }
        .frame(width: size.width, height: size.height)
        .environment(\.layoutDirection, .leftToRight)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1).onChanged { g in
            guard solid else { return }
            let was = from ?? look
            from = was
            look.turn = was.turn + g.translation.width * 0.006
            look.lean = min(1.45, max(0.35, was.lean + g.translation.height * 0.005))
        }.onEnded { _ in from = nil })
        .pointerStyle(solid ? .grabIdle : .default)
        .task(id: Key(look: solid ? look : .flat, size: size, way: way)) {
            guard let t = TripArt(sight, air: way == .plane) else { return }
            let f = t.frame(size, solid ? look : .flat, big: true)
            let i = await Task.detached(priority: .userInitiated) { t.draw(f, scale: 2, big: true) }.value
            if let i, !Task.isCancelled || from != nil { shown = (i, t, f) }
        }
    }
}

/// The streets, to go around in: the same map as the page « Lieux ».
private struct StreetMap: View {
    let sight: Sight
    let size: CGSize
    let solid: Bool
    @ObservedObject private var streets = Streets.shared
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var land: Land?
    @State private var stance: Stance?
    @State private var spot: Spot?
    @State private var outline: [[SIMD2<Double>]] = []
    @State private var named: [CityName] = []
    @State private var painter = GlobePainter()
    @State private var pulled: CGSize?
    @State private var pinch: Double?
    @State private var monitor: Any?
    @State private var pointer = Pointer()

    private final class Pointer { var at: CGPoint? }
    private struct Looked: Equatable {
        let stance: Stance?
        let size: CGSize
        let arrived: Int
        let on: Bool
        let zones: Int?
        let solid: Bool
    }

    private func view(_ s: Stance) -> GlobeView { GlobeView(s, size, top: 0, opened: streets.opened) }

    var body: some View {
        // what arrives is drawn at once
        let _ = streets.arrived
        ZStack {
            if let land, let stance {
                let v = view(stance), ip = sight.kind == "ip", at = spot
                Canvas { ctx, _ in
                    ctx.withCGContext { g in
                        let place = at.map { GlobePlace(id: "it", name: sight.title, titles: [], country: nil, code: nil, only: false, lat: $0.lat, lon: $0.lon, count: 1) }
                        painter.draw(land, ip || !outline.isEmpty ? [] : place.map { [$0] } ?? [], chosen: ["it"], cities: named, in: v, g)
                        if ip, let at, let p = v.seen(lon: at.lon, lat: at.lat) {
                            // about 12 km, the farthest it was found to be
                            Ink.around(p, max(24, 12 / 40_075 * 360 * v.degree), g)
                        }
                        g.setStrokeColor(Ink.edge)
                        g.setLineWidth(2)
                        g.setLineJoin(.round)
                        for r in outline {
                            let l = r.compactMap { v.seen(lon: $0.x, lat: $0.y) }
                            if l.count == r.count, let first = l.first { g.addLines(between: l + [first]); g.strokePath() }
                        }
                    }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .environment(\.layoutDirection, .leftToRight)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1).onChanged { g in
            let was = pulled ?? .zero
            pulled = g.translation
            if let s = stance { stance = kept(view(s).slid(g.translation.width - was.width, g.translation.height - was.height)) }
        }.onEnded { _ in pulled = nil })
        .simultaneousGesture(MagnifyGesture().onChanged { v in
            let was = pinch ?? 1
            pinch = v.magnification
            if let s = stance { stance = kept(view(s).closer(v.magnification / max(0.01, was), to: v.startLocation)) }
        }.onEnded { _ in pinch = nil })
        .onContinuousHover { if case .active(let p) = $0 { pointer.at = p } else { pointer.at = nil } }
        .pointerStyle(pulled == nil ? .grabIdle : .grabActive)
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 2) {
                GraphBarButton(symbol: "minus", help: tr("Réduire")) { step(1 / 1.8) }
                GraphBarButton(symbol: "plus", help: tr("Agrandir")) { step(1.8) }
            }
            .padding(4).floating(Capsule()).padding(18)
        }
        .overlay(alignment: .bottom) { if streets.said == nil { StreetsOffer().padding(.bottom, 74) } }
        .task { land = await SightArt.land.value }
        .task(id: Looked(stance: pulled == nil ? stance : nil, size: size, arrived: streets.arrived, on: streets.on, zones: streets.zones?.count, solid: solid)) { await follow() }
        .onChange(of: solid, initial: true) { _, s in streets.over = s }
        .onAppear { monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: wheel) }
        .onDisappear {
            streets.over = nil
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }

    private func follow() async {
        guard size.width > 0 else { return }
        if let found = SightArt.shared.spot(sight), found != spot || stance == nil {
            // it goes there the first time, then when its street was found
            if stance == nil || spot != found {
                stance = SightPreview.view(found.lat, found.lon, found.sure || !sight.isSquare ? SightArt.zoom(sight, big: true) : 12.6, size).stance
            }
            spot = found
        } else if stance == nil, let lat = sight.lat, let lon = sight.lon {
            stance = SightPreview.view(lat, lon, 12.6, size).stance
        }
        guard let s = stance, pulled == nil else { return }
        try? await Task.sleep(for: .milliseconds(90))
        guard !Task.isCancelled else { return }
        let v = view(s)
        streets.look(v)
        if outline.isEmpty, let spot, spot.sure, ["quarter", "district"].contains(sight.kind) {
            let p = BlockScene.Place(lat: spot.lat, lon: spot.lon, half: sight.kind == "district" ? 0.0175 : 0.0085)
            if BlockScene.isReady(p) { outline = Quarter.ground(sight, spot)?.outline ?? [] } else { BlockScene.ask(p) }
        }
        if let box = v.sight {
            let lang = appLocale.identifier
            let list = await Task.detached { (try? HushCore.map(["op": "cities", "lang": lang, "lat": box["lat"] ?? [], "lon": box["lon"] ?? []]) as [CityName]) ?? [] }.value
            if !Task.isCancelled { named = list }
        }
    }

    /// One stays around the place: never farther than twice what it is seen from at first, nor beside that.
    private func kept(_ s: Stance) -> Stance {
        guard let lat = spot?.lat ?? sight.lat, let lon = spot?.lon ?? sight.lon else { return s }
        let all = SightPreview.view(lat, lon, (spot.map { $0.sure || !sight.isSquare } == true ? SightArt.zoom(sight, big: true) : 12.6) - 1, size)
        var s = s
        s.near = max(s.near, all.stance.near)
        let v = view(s), hold = { (x: Double, n: Double) in max(-n, min(n, x)) }
        let wide = max(0, size.width / 2 * (1 / (all.degree * all.squeeze) - 1 / (v.degree * v.squeeze))), high = max(0, size.height / 2 * (1 / all.degree - 1 / v.degree))
        s.lon = Stance.turned(lon + hold(Stance.turned(s.lon - lon), wide))
        s.lat = lat + hold(s.lat - lat, high)
        return s
    }

    private func step(_ f: Double) {
        guard let s = stance else { return }
        stance = kept(view(s).closer(f, to: CGPoint(x: size.width / 2, y: size.height / 2)))
    }

    private func wheel(_ e: NSEvent) -> NSEvent? {
        guard let p = pointer.at, let s = stance else { return e }
        let by = min(240, max(-240, e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 12)))
        if by != 0 { stance = kept(view(s).closer(exp(by * 0.0025), to: p)) }
        return nil
    }
}

/// Asked once, before anything is asked of GitHub.
struct StreetsOffer: View {
    var body: some View {
        VStack(spacing: 4) {
            Text("Afficher les rues ?").font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
            Text("Elles viennent du GitHub de Hush, par petits morceaux quand tu zoomes, et rien n'est gardé sur ton ordinateur. GitHub voit ton adresse IP et peut deviner la zone que tu regardes.")
                .font(.system(size: 12)).foregroundColor(HushTheme.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Non merci") { Streets.shared.choose(false) }.buttonStyle(HushButtonStyle())
                Button("Afficher les rues") { Streets.shared.choose(true) }.buttonStyle(HushButtonStyle(primary: true))
            }
            .padding(.top, 8)
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(width: 420)
        .floatingPanel()
    }
}
