import Foundation

/// The services someone connected, with the searches they made. Their keys never come back from the core: only whether there is one.
struct ExploreBook: Decodable {
    var services: [ExploreService]
    /// The vault has no password: it cannot keep a key.
    var plain: Bool
}

struct ExploreService: Codable, Identifiable, Equatable {
    var id = ""
    var name = ""
    var base = "https://"
    /// « head », « url » or « none ».
    var place = "head"
    var field = "X-Api-Key"
    /// Only on its way in.
    var key: String?
    var tor = true
    var heads: [[String]] = []
    var searches: [ExploreSearch] = []
    var hasKey: Bool? = false
    var host: String? = ""

    enum CodingKeys: String, CodingKey { case id, name, base, place, field, key, tor, heads, searches, host, hasKey = "has_key" }
}

struct ExploreSearch: Codable, Identifiable, Equatable {
    var id = ""
    var name = ""
    var icon = "globe"
    var post = false
    var path = "/"
    var body = ""
    var boxes: [String: ExploreBox] = [:]
    var on: [String] = []
    var list: String?
    var roles: [String: String] = [:]
    var kind = ""
    var link = tr("trouvé")
    /// « merge », « new » or « skip ».
    var dup = "merge"
    var hidden = false

    /// The names between braces, in order.
    var names: [String] {
        var out: [String] = []
        for m in (path + " " + (post ? body : "")).matches(of: Self.brace) where !out.contains(String(m.1)) { out.append(String(m.1)) }
        return out
    }

    func box(_ name: String) -> ExploreBox {
        var b = boxes[name] ?? ExploreBox()
        if b.label.isEmpty { b.label = (name.prefix(1).uppercased() + name.dropFirst()).replacingOccurrences(of: "_", with: " ") }
        return b
    }

    /// The request as it will leave, without the key.
    func preview(_ base: String) -> String {
        func fill(_ t: String, _ how: (String) -> String) -> String {
            t.replacing(Self.brace) { m in
                let v = box(String(m.1)).def
                return v.isEmpty ? String(m.0) : how(v)
            }
        }
        var safe = CharacterSet.alphanumerics
        safe.insert(charactersIn: "-._~@")
        let line = (post ? "POST " : "GET ") + base + fill(path) { $0.addingPercentEncoding(withAllowedCharacters: safe) ?? $0 }
        return post ? line + "\n" + fill(body) { $0 } : line
    }

    nonisolated(unsafe) private static let brace = #/\{([\p{L}\p{N}_]+)\}/#
}

struct ExploreBox: Codable, Equatable {
    var label = ""
    var def = ""
}

/// What a search being written gave.
struct ExploreTry: Decodable, Sendable {
    struct Place: Decodable, Hashable, Sendable {
        let path: String
        let count: Int
    }
    let lists: [Place]
    let list: String?
    let first: [String: String]
    let roles: [String: String]
    let count: Int
}

struct ExploreFound: Codable, Sendable {
    struct Same: Codable, Sendable {
        let item: UUID
        let title: String
        let photo: UUID?
    }
    let title: String
    let kind: String
    let url: String?
    let fields: [Field]
    let photo: String?
    let images: [String]
    let same: Same?
    var pictures: [String] { [photo].compactMap { $0 } + images }
}

struct ExploreRun: Decodable, Sendable { let found: [ExploreFound] }

struct ExploreAdded: Decodable, Sendable {
    let added: [UUID]
    let completed: [UUID]
    let missing: Int
    let before: String?
}

/// Opens the window, from a card or not.
struct Exploring: Identifiable {
    let id = UUID()
    var from: UUID?
}

@MainActor
extension VaultStore {
    /// One question to the core, as `hush_explore::Explorer::answer` tells them. The keys are read as they are written.
    func explore<T: Decodable>(_ op: String, _ args: [String: Any] = [:]) async throws -> T {
        guard let h = handle else { throw HushError(code: "closed", message: tr("coffre fermé")) }
        var ask = args
        ask["op"] = op
        if let inv = current?.tree.uuid { ask["inv"] = inv.uuidString.lowercased() }
        return try JSONDecoder().decode(T.self, from: try await h.callInBackground("explore", ["ask": ask]))
    }

    func keepServices(_ all: [ExploreService]) async throws -> ExploreBook {
        try await explore("keep", ["services": try Self.plain(all)])
    }

    static func plain<T: Encodable>(_ v: T) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(v)) }

    /// The picture of a card: an image of the project, one from this Mac, or none.
    func setPhoto(_ item: UUID, _ photo: UUID?) {
        guard let inv = current?.tree.uuid else { return }
        write { try $0.call("explore", ["ask": ["op": "photo", "inv": inv.uuidString.lowercased(), "item": item.uuidString.lowercased(), "photo": photo.map { $0.uuidString.lowercased() } as Any? ?? NSNull()]]) }
    }

    func setPhoto(_ item: UUID, file: URL) {
        guard let inv = current?.tree.uuid else { return }
        write { try $0.call("explore", ["ask": ["op": "photo", "inv": inv.uuidString.lowercased(), "item": item.uuidString.lowercased(), "path": file.path]]) }
    }

    /// The image shown in the place of a card's icon, if it is still there.
    func photo(of item: Item) -> Item? { item.photo.flatMap { u in items.first { $0.uuid == u && $0.kind == .image } } }
}
