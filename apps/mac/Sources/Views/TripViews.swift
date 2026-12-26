import SwiftUI

/// How one travels, and the details that go with it. Kept in French in the detail « Transport », like the types.
enum TripWay: String, CaseIterable, Hashable, Sendable {
    case plane = "Avion", train = "Train", car = "Voiture", bus = "Bus", boat = "Bateau", foot = "À pied"

    static let field = "Transport"

    static func of(_ item: Item) -> TripWay { read(item.fields?.first { $0.name == field }?.value, item.fields ?? []) }

    /// Without it, what is written says it: a flight number is a plane's.
    static func read(_ said: String?, _ fields: [Field] = []) -> TripWay {
        if let said = said?.trimmingCharacters(in: .whitespaces), !said.isEmpty,
           let w = allCases.first(where: { said.compare($0.rawValue, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame || said.compare($0.label, options: .caseInsensitive) == .orderedSame }) { return w }
        return allCases.first { w in fields.contains { w.own.contains($0.name) } } ?? .plane
    }

    /// A detail only this one has.
    private var own: [String] {
        switch self {
        case .plane: ["Numéro de vol", "Aéroport de départ", "Aéroport d'arrivée"]
        case .train: ["Numéro de train", "Gare de départ", "Gare d'arrivée", "Voiture et place"]
        case .car: ["Plaque", "Conducteur", "Péages", "Kilométrage"]
        case .bus: ["Numéro de ligne", "Arrêt de départ", "Arrêt d'arrivée"]
        case .boat: ["Nom du bateau", "Numéro MMSI", "Port de départ", "Port d'arrivée", "Cabine"]
        case .foot: []
        }
    }

    var label: String {
        switch self {
        case .plane: tr("Avion")
        case .train: tr("Train")
        case .car: tr("Voiture")
        case .bus: tr("Bus")
        case .boat: tr("Bateau")
        case .foot: tr("À pied")
        }
    }

    var symbol: String {
        switch self {
        case .plane: "airplane"
        case .train: "tram"
        case .car: "car"
        case .bus: "bus"
        case .boat: "ferry"
        case .foot: "figure.walk"
        }
    }

    /// The stations, the airports… of both ends.
    var ends: (from: String, to: String) {
        switch self {
        case .plane: ("Aéroport de départ", "Aéroport d'arrivée")
        case .train: ("Gare de départ", "Gare d'arrivée")
        case .bus: ("Arrêt de départ", "Arrêt d'arrivée")
        case .boat: ("Port de départ", "Port d'arrivée")
        case .car, .foot: ("Adresse de départ", "Adresse d'arrivée")
        }
    }

    /// What to offer in its form, after the fields that all have.
    var details: [String] {
        let more = switch self {
        case .plane: ["Numéro de vol", "Compagnie", "Siège", "Réservation"]
        case .train: ["Numéro de train", "Compagnie", "Voiture et place", "Réservation"]
        case .car: ["Plaque", "Conducteur", "Kilométrage", "Péages"]
        case .bus: ["Numéro de ligne", "Compagnie", "Siège", "Réservation"]
        case .boat: ["Nom du bateau", "Numéro MMSI", "Compagnie", "Cabine", "Réservation"]
        case .foot: [String]()
        }
        return [ends.from, ends.to] + more + ["Voyageur"]
    }
}

/// The hours of a trip, each of its own place, and how long it lasts.
struct Trip {
    let from: String
    let to: String
    let leaves: String?
    let arrives: String?
    let gate: String?
    let end: String?
    /// How many days after it left it arrives.
    let later: Int
    /// « 13 h 45 min »
    let lasts: String?

    /// What the block of hours shows: no line repeats it.
    static func told(_ way: TripWay) -> Set<String> { ["Départ", "Arrivée", "Heure de départ", "Heure d'arrivée", way.ends.from, way.ends.to] }

    init(_ item: Item, _ sight: Sight?) {
        self.init(item.fields ?? [], sight)
    }

    init(_ fields: [Field], _ sight: Sight?) {
        let get = { (n: String) in fields.first { $0.name == n }?.value.trimmingCharacters(in: .whitespaces).nonEmpty }
        let way = TripWay.read(get(TripWay.field), fields)
        from = sight?.stops?.first?.name ?? get("Départ") ?? ""
        to = sight?.stops?.last?.name ?? get("Arrivée") ?? ""
        (gate, end) = (get(way.ends.from), get(way.ends.to))
        let a = get("Heure de départ").flatMap(Self.hour), b = get("Heure d'arrivée").flatMap(Self.hour)
        leaves = a.map(Self.shown) ?? get("Heure de départ")
        arrives = b.map(Self.shown) ?? get("Heure d'arrivée")
        guard let a, let b, let za = sight?.stops?.first?.zone.flatMap(TimeZone.init(identifier:)), let zb = sight?.stops?.last?.zone.flatMap(TimeZone.init(identifier:)) else {
            (later, lasts) = (b?.days ?? 0, nil)
            return
        }
        let day = get("Date").flatMap(Self.day) ?? Calendar.current.dateComponents([.year, .month, .day], from: .now)
        func at(_ h: (minutes: Int, days: Int?), _ z: TimeZone, _ plus: Int) -> Date? {
            var c = Calendar(identifier: .gregorian)
            c.timeZone = z
            guard let d = c.date(from: DateComponents(year: day.year, month: day.month, day: day.day)), let e = c.date(byAdding: .day, value: plus, to: d) else { return nil }
            return c.date(bySettingHour: h.minutes / 60, minute: h.minutes % 60, second: 0, of: e)
        }
        guard let start = at(a, za, 0) else { (later, lasts) = (0, nil); return }
        // without « +1 », the first time it can be: across the date line, that may be the day before
        let tries = b.days.map { [$0] } ?? [-1, 0, 1, 2]
        guard let (n, stop) = tries.lazy.compactMap({ n in at(b, zb, n).map { (n, $0) } }).first(where: { $0.1 > start }) else { (later, lasts) = (b.days ?? 0, nil); return }
        later = n
        let m = Int(stop.timeIntervalSince(start) / 60)
        lasts = Duration.seconds(m * 60).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow).locale(appLocale))
    }

    /// « 14:30 », « 14h30 », « 2:30 PM », « 06:15 +1 »: minutes, and days after.
    static func hour(_ text: String) -> (minutes: Int, days: Int?)? {
        guard let m = text.firstMatch(of: #/^\s*(\d{1,2})\s*(?:[:hH.]\s*(\d{2})?)?\s*([aApP]\.?[mM]\.?)?\s*(?:\(?\+\s*(\d)\s*\p{L}*\)?)?\s*$/#), var h = Int(m.1) else { return nil }
        let min = m.2.flatMap { Int($0) } ?? 0
        if let half = m.3?.lowercased().first {
            guard h <= 12 else { return nil }
            h = h % 12 + (half == "p" ? 12 : 0)
        }
        guard h < 24, min < 60 else { return nil }
        return (h * 60 + min, m.4.flatMap { Int($0) })
    }
    private static func shown(_ h: (minutes: Int, days: Int?)) -> String { String(format: "%02d:%02d", h.minutes / 60, h.minutes % 60) }

    /// Only to know whether it is summer time there.
    private static func day(_ text: String) -> DateComponents? {
        for l in [appLocale, Locale(identifier: "fr"), Locale(identifier: "en")] {
            for f in ["yyyy-MM-dd", "dd/MM/yyyy", "d MMMM yyyy", "d MMM yyyy", "MMMM d, yyyy"] {
                let d = DateFormatter()
                d.locale = l
                d.dateFormat = f
                if let x = d.date(from: text) { return Calendar.current.dateComponents([.year, .month, .day], from: x) }
            }
        }
        return nil
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// On the card: when it leaves, how long it lasts, when it arrives. A click changes a value.
struct TripClock: View {
    let trip: Trip
    let way: TripWay
    let edit: (String) -> Void
    static let height: CGFloat = 58

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            side(trip.leaves, trip.gate ?? trip.from, trip.leaves == nil ? "Départ" : "Heure de départ", way.ends.from, trip.gate != nil, .leading)
            VStack(spacing: 3) {
                Image(systemName: way.symbol).font(.system(size: 10, weight: .medium))
                Text(verbatim: trip.lasts ?? "—").font(.system(size: 8.5, weight: .medium)).lineLimit(1).fixedSize()
            }
            .foregroundColor(HushTheme.secondary)
            side(trip.arrives, trip.end ?? trip.to, trip.arrives == nil ? "Arrivée" : "Heure d'arrivée", way.ends.to, trip.end != nil, .trailing)
        }
        .padding(.horizontal, 11)
        .frame(height: Self.height)
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.75).padding(.horizontal, 11) }
    }

    private func side(_ hour: String?, _ place: String, _ field: String, _ gate: String, _ hasGate: Bool, _ edge: HorizontalAlignment) -> some View {
        VStack(alignment: edge, spacing: 2) {
            HStack(alignment: .top, spacing: 2) {
                Text(verbatim: hour ?? "—").font(.system(size: 16, weight: .bold)).foregroundColor(hour == nil ? HushTheme.muted : HushTheme.text)
                if edge == .trailing, trip.later != 0 {
                    Text(verbatim: "\(trip.later > 0 ? "+" : "−")\(abs(trip.later)) \(tr("j"))").font(.system(size: 8, weight: .semibold)).foregroundColor(HushTheme.secondary)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { edit(field) }
            Text(verbatim: place).font(.system(size: 9)).foregroundColor(HushTheme.secondary).lineLimit(1)
                .contentShape(Rectangle())
                .onTapGesture { edit(hasGate ? gate : edge == .leading ? "Départ" : "Arrivée") }
        }
        .frame(maxWidth: .infinity, alignment: edge == .leading ? .leading : .trailing)
        .pointerStyle(.link)
        .help(tr("Clique pour modifier"))
    }
}

/// The form of a trip: how, from where, to where, when, with its map that follows.
struct TripForm: View {
    @Binding var drafts: [DetailDraft]
    @ObservedObject private var sights = Sights.shared

    static let fields: [String] = [TripWay.field, "Départ", "Arrivée", "Date", "Heure de départ", "Heure d'arrivée", "Étapes"]

    private func get(_ name: String) -> String { drafts.first { FieldCatalog.stored($0.name) == name }?.value ?? "" }
    private func set(_ name: String, _ value: String) {
        if let i = drafts.firstIndex(where: { FieldCatalog.stored($0.name) == name }) { drafts[i].value = value }
        // before the others: they have no line of their own below
        else if !value.isEmpty { drafts.insert(DetailDraft(name: FieldCatalog.label(name), value: value), at: 0) }
    }
    private func field(_ name: String) -> Binding<String> { Binding { get(name) } set: { set(name, $0) } }

    private var fields: [Field] { drafts.map { Field(name: FieldCatalog.stored($0.name), value: $0.value) } }
    private var way: TripWay { TripWay.read(get(TripWay.field), fields) }

    var body: some View {
        let sight = sights.trip(get("Départ").trimmingCharacters(in: .whitespaces), get("Arrivée").trimmingCharacters(in: .whitespaces), by: get("Étapes"))
        let _ = sights.arrived
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(TripWay.allCases, id: \.self) { w in
                    Button { set(TripWay.field, w.rawValue) } label: {
                        VStack(spacing: 5) {
                            Image(systemName: w.symbol).font(.system(size: 14)).frame(height: 16)
                            Text(verbatim: w.label).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .foregroundColor(way == w ? HushTheme.text : HushTheme.secondary)
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(way == w ? 0.14 : 0)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(way == w ? 0.85 : 0.16), lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(way == w ? .isSelected : [])
                }
            }
            HStack(spacing: 8) {
                input("Départ", tr("Paris"))
                Button {
                    let (a, b) = (get("Départ"), get("Arrivée")), ends = way.ends, (c, d) = (get(ends.from), get(ends.to))
                    set("Départ", b); set("Arrivée", a)
                    set(ends.from, d); set(ends.to, c)
                } label: {
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: 12, weight: .semibold)).foregroundColor(HushTheme.text)
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.top, 19)
                .help(tr("Inverser le départ et l'arrivée"))
                input("Arrivée", tr("Tokyo"))
            }
            HStack(spacing: 8) {
                input("Date", tr("12/03/2026"))
                input("Heure de départ", "14:30")
                input("Heure d'arrivée", "09:15 +1")
            }
            input("Étapes", tr("Une escale, ou plusieurs séparées par des virgules"))
            if let sight, sight.stops?.allSatisfy(\.isKnown) == true {
                SightPreview(sight: sight, size: CGSize(width: 528, height: 190), transport: way)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                if let t = Trip(fields, sight).lasts {
                    Text(verbatim: tr("Durée") + " · " + t + " · " + tr("chaque heure est celle du lieu")).font(.system(size: 12)).foregroundColor(HushTheme.secondary)
                }
            } else if let unknown = sight?.stops?.filter({ !$0.isKnown }), !unknown.isEmpty {
                Text(verbatim: tr("Lieu inconnu : \(unknown.map(\.value).joined(separator: ", "))")).font(.system(size: 12)).foregroundColor(HushTheme.amber)
            }
        }
    }

    private func input(_ name: String, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: FieldCatalog.label(name)).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
            TextField(hint, text: field(name)).textFieldStyle(.plain).font(.system(size: 13)).foregroundColor(HushTheme.text)
                .padding(.horizontal, 12).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
        }
        .frame(maxWidth: .infinity)
    }
}
