import Foundation

/// What the cards of the graph can show on a map (hush-core/src/vault/sights.rs): places, IP addresses and trips. It is read
/// on this Mac: nothing is asked of anyone.

/// A place a detail speaks of.
struct Sight: Decodable, Hashable, Sendable {
    struct Stop: Decodable, Hashable, Sendable {
        let value: String
        let name: String
        let lat: Double?
        let lon: Double?
        let country: String?
        let zone: String?
        var isKnown: Bool { lat != nil && lon != nil }
    }

    let card: String
    /// The detail it is in. None: the title of the card.
    let field: String?
    let value: String
    /// address, coordinates, quarter, district, city, commune, postal, department, region, country, continent, zone, ip or trip.
    let kind: String
    let title: String
    let lat: Double?
    let lon: Double?
    let city: String?
    let country: String?
    let countryName: String?
    let regionName: String?
    let department: String?
    let people: Int?
    let zone: String?
    let key: String?
    let part: String?
    let around: Double?
    let beside: [[Double]]?
    let stops: [Stop]?

    /// Its line on the card; that of the title has a name no detail can have.
    static let titleKey = " title"
    var line: String { field ?? Self.titleKey }

    /// A square of ground that turns, on the card; the others are flat.
    var isSquare: Bool { ["address", "coordinates", "quarter", "district"].contains(kind) }
    /// Drawn from the shape of the land, without the streets.
    var isShape: Bool { ["region", "country", "continent", "zone", "department"].contains(kind) || kind == "postal" && key != nil }
    var isTrip: Bool { kind == "trip" }
    /// There is something to draw.
    var canShow: Bool {
        if isTrip { return (stops?.count ?? 0) > 1 && stops!.allSatisfy(\.isKnown) }
        if kind == "ip" { return IPBook.look(value)?.found?.place != nil }
        return isShape || lat != nil && lon != nil
    }

    /// The street to look for on the map.
    var street: Streets.Wanted? {
        guard kind == "address", let part, let lat, let lon, let around else { return nil }
        return .init(street: part, value: value, city: city ?? "", lat: lat, lon: lon, km: around)
    }
}

/// What the land gives of a region, of a country…
struct Area: Decodable, Sendable {
    struct Cut: Decodable, Sendable {
        let country: String
        /// Longitudes and latitudes, one after the other.
        let rings: [[Double]]
    }
    let countries: [String]
    let cuts: [Cut]
    /// West, south, east, north.
    let sight: [Double]
}

extension HushCore {
    /// See `hush_map` in hush-ffi. It may take a moment: never on the main thread.
    static func map<T: Decodable>(_ ask: [String: Any]) throws -> T {
        let text = String(decoding: try JSONSerialization.data(withJSONObject: ask), as: UTF8.self)
        return try decode(take(hush_map(text)))
    }
}

/// The land with the country of each outline, read once.
final class LandShapes: Sendable {
    struct Ring: Sendable {
        let country: String
        let points: [SIMD2<Double>]
        let middle: SIMD2<Double>
        /// How far its points go from the middle, in degrees at most.
        let reach: Double
    }
    let rings: [Ring]

    private struct Raw: Decodable {
        let rings: [[Int32]]
        let owners: [String]
    }

    static let shared: LandShapes = {
        let raw: Raw? = try? HushCore.map(["op": "atlas", "lang": "en"])
        return LandShapes(raw)
    }()

    private init(_ raw: Raw?) {
        rings = zip(raw?.rings ?? [], raw?.owners ?? []).map { steps, owner in
            var at = SIMD2<Int32>(0, 0)
            let points = stride(from: 0, to: steps.count - 1, by: 2).map { i in
                at = SIMD2(at.x &+ steps[i], at.y &+ steps[i + 1])
                return SIMD2(Double(at.x) / 100, Double(at.y) / 100)
            }
            let xs = points.map(\.x), ys = points.map(\.y)
            let low = SIMD2(xs.min() ?? 0, ys.min() ?? 0), high = SIMD2(xs.max() ?? 0, ys.max() ?? 0)
            return Ring(country: owner, points: points, middle: (low + high) / 2, reach: max(high.x - low.x, high.y - low.y) / 2)
        }
    }
}

/// Reads the cards as they come, aside, and keeps what was read.
@MainActor final class Sights: ObservableObject {
    static let shared = Sights()

    private struct Card: Hashable {
        let kind: String?
        let title: String
        let fields: [Field]
        let lang: String
    }

    /// Goes up when something new was read.
    @Published private(set) var arrived = 0
    private var known: [Card: [Sight]] = [:]
    private var waiting: Set<Card> = []
    private var asking = false

    private static func card(_ i: Item) -> Card { Card(kind: i.entityType, title: i.title, fields: i.fields ?? [], lang: appLocale.identifier) }

    /// What a card can show. None: it is not read yet, and `arrived` will tell.
    /// A value that is masked or hidden says nothing, not even to place another one.
    func of(_ item: Item, _ faces: [String: ValueFace] = [:]) -> [Sight]? {
        guard item.kind == .entity else { return [] }
        let c = Self.card(item), quiet = Set(faces.filter { $0.value.masked == true || $0.value.hidden == true }.keys)
        return read(quiet.isEmpty ? c : Card(kind: c.kind, title: c.title, fields: c.fields.filter { !quiet.contains($0.name) }, lang: c.lang))
    }

    /// What a detail being written can show.
    func of(name: String, value: String, type: String?, others: [Field]) -> Sight? {
        read(Card(kind: type == "trajet" ? nil : type, title: "", fields: [Field(name: name, value: value)] + others, lang: appLocale.identifier))?.first { $0.field == name }
    }

    /// What two ends and what is between them make.
    func trip(_ from: String, _ to: String, by stops: String) -> Sight? {
        guard !from.isEmpty, !to.isEmpty else { return nil }
        return read(Card(kind: "trajet", title: "", fields: [Field(name: "Départ", value: from), Field(name: "Arrivée", value: to), Field(name: "Étapes", value: stops)], lang: appLocale.identifier))?.first
    }

    private func read(_ c: Card) -> [Sight]? {
        if let k = known[c] { return k }
        waiting.insert(c)
        if !asking {
            asking = true
            // those of the same moment go together
            Task { await ask() }
        }
        return nil
    }

    private func ask() async {
        while !waiting.isEmpty {
            let all = Array(waiting)
            waiting = []
            let cards: [[String: Any]] = all.enumerated().map { n, c in
                ["id": String(n), "kind": c.kind ?? "", "title": c.title, "fields": c.fields.map { ["name": $0.name, "value": $0.value] }]
            }
            let body = (try? JSONSerialization.data(withJSONObject: ["op": "sights", "lang": all[0].lang, "cards": cards])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            let found = await Task.detached(priority: .userInitiated) { () -> [Sight] in
                (try? HushCore.decode(take(hush_map(body)))) ?? []
            }.value
            if known.count > 3000 { known = [:] }
            let by = Dictionary(grouping: found, by: \.card)
            for (n, c) in all.enumerated() {
                let mine = by[String(n)] ?? []
                // the title that only says what a detail says
                known[c] = mine.filter { s in s.field != nil || !mine.contains { $0.field != nil && $0.kind == s.kind && $0.title == s.title } }
            }
            arrived += 1
        }
        asking = false
    }
}

// MARK: - Time zones

enum Zones {
    /// « Europe/Paris », « UTC+1 », « CET ».
    static func read(_ text: String) -> TimeZone? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.contains("/"), let z = TimeZone(identifier: t) { return z }
        let short = t.uppercased().replacingOccurrences(of: "UTC", with: "GMT").replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "−", with: "-")
        if short == "GMT" { return TimeZone(secondsFromGMT: 0) }
        if short.hasPrefix("GMT") {
            let sign = short.dropFirst(3).first == "-" ? -1 : 1
            let p = short.dropFirst(4).split(whereSeparator: { $0 == ":" || $0 == "H" }).map { Int($0) }
            guard let h = p.first ?? nil, h <= 14 else { return nil }
            return TimeZone(secondsFromGMT: sign * (h * 3600 + ((p.count > 1 ? p[1] : 0) ?? 0) * 60))
        }
        return TimeZone(abbreviation: t.uppercased())
    }

    /// Those that have the same hour as this one, in winter and in summer.
    static func alike(_ z: TimeZone) -> [String] {
        let year = Calendar(identifier: .gregorian).component(.year, from: .now)
        let days = [1, 7].compactMap { DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: .gmt, year: year, month: $0, day: 10).date }
        let mine = days.map { z.secondsFromGMT(for: $0) }
        // « UTC+1 » says nothing of the summer: those that have it in winter
        let fixed = !z.identifier.contains("/")
        return TimeZone.knownTimeZoneIdentifiers.filter { id in
            guard let o = TimeZone(identifier: id) else { return false }
            return fixed ? zip(days, mine).contains { o.secondsFromGMT(for: $0) == $1 && o.daylightSavingTimeOffset(for: $0) == 0 } : days.map { o.secondsFromGMT(for: $0) } == mine
        }
    }

    /// « UTC+1 (UTC+2 en été) »
    static func offset(_ z: TimeZone) -> String {
        let year = Calendar(identifier: .gregorian).component(.year, from: .now)
        let all = [1, 7].compactMap { DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: .gmt, year: year, month: $0, day: 10).date }.map { z.secondsFromGMT(for: $0) }.sorted()
        let told = { (s: Int) in s == 0 ? "UTC" : "UTC" + (s < 0 ? "−" : "+") + "\(abs(s) / 3600)" + (abs(s) % 3600 == 0 ? "" : String(format: ":%02d", abs(s) % 3600 / 60)) }
        guard let low = all.first, let high = all.last, low != high else { return told(all.first ?? 0) }
        return tr("\(told(low)) (\(told(high)) en été)")
    }
}

// MARK: - IP addresses

/// What a file on this Mac says of IP addresses: the city they are thought to be in, and who runs them. The address is never
/// sent, to anyone.
enum IPBook {
    struct Found: Decodable, Hashable, Sendable {
        struct Place: Decodable, Hashable, Sendable {
            let country: String
            let region: String
            let city: String
            let lat: Double
            let lon: Double
        }
        struct Network: Decodable, Hashable, Sendable {
            let asn: Int
            let name: String
        }
        let place: Place?
        let network: Network?
    }
    struct Answer: Decodable, Hashable, Sendable {
        /// public, private, local or reserved.
        let kind: String
        let found: Found?
        var isPublic: Bool { kind.lowercased() == "public" }
    }
    private struct Answers: Decodable { let month: String?; let ips: [Answer?] }

    /// The file: beside the account of Hush, or in the app. `HUSH_IP` chooses another.
    static let file: String? = {
        let home = ProcessInfo.processInfo.environment["HUSH_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Hush")
        let all = [ProcessInfo.processInfo.environment["HUSH_IP"], home?.appendingPathComponent("hush.ip").path, Bundle.main.path(forResource: "hush", ofType: "ip")]
        return all.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0) }
    }()

    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: Answer] = [:]

    /// A tenth of a millisecond: it can be asked at any time.
    static func look(_ ip: String) -> Answer? {
        lock.lock()
        defer { lock.unlock() }
        if let k = known[ip] { return k }
        var ask: [String: Any] = ["op": "ip", "ips": [ip]]
        if let file { ask["file"] = file }
        guard let a = (try? HushCore.map(ask) as Answers)?.ips.first ?? nil else { return nil }
        known[ip] = a
        return a
    }

    /// The details it gives to the card of an address, by their usual names.
    static func details(_ ip: String) -> [Field] {
        guard let a = look(ip) else { return [] }
        guard a.isPublic else { return [] }
        var all: [Field] = []
        let add = { (n: String, v: String?) in if let v, !v.isEmpty { all.append(Field(name: n, value: v)) } }
        add("Ville", a.found?.place?.city)
        add("Région", a.found?.place?.region)
        add("Pays", a.found?.place.flatMap { appLocale.localizedString(forRegionCode: $0.country) })
        add("Opérateur", a.found?.network?.name)
        add("ASN", a.found?.network.map { "AS\($0.asn)" })
        return all
    }
}
