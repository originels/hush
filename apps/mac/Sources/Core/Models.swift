import CryptoKit
import Foundation

// Swift mirrors of hush-core's JSON (keys are snake_case, decoded with convertFromSnakeCase).

struct HeaderInfo: Decodable {
    let version: Int
    let encrypted: Bool
    let keyfile: Bool
    let hardwareKey: Bool
    let kdfMemKib: Int
    let kdfPasses: Int
    let kdfLanes: Int
}

struct Strength: Decodable {
    let bits: Double
    let label: String
    let crackTime: String
    let acceptable: Bool

    /// `très faible`, `fort`… in the app's language.
    var shownLabel: String { trDynamic(label) }

    /// The core writes `12 jours` or `des milliers d'années`: the number keeps its plural.
    var shownCrackTime: String {
        let parts = crackTime.split(separator: " ", maxSplits: 1).map(String.init)
        if parts.count == 2, let n = Int(parts[0].split(separator: ".").first ?? "") {
            switch parts[1] {
            case "minutes": return tr("\(n) minutes")
            case "heures": return tr("\(n) heures")
            case "jours": return tr("\(n) jours")
            case "ans": return tr("\(n) ans")
            default: break
            }
        }
        return trDynamic(crackTime)
    }
}

enum Status: String, Codable, CaseIterable {
    case open, paused, closed

    var label: String {
        switch self {
        case .open: tr("En cours")
        case .paused: tr("En pause")
        case .closed: tr("Close")
        }
    }
}

enum ItemKind: String, Codable, CaseIterable {
    case folder, image, file, text, link, entity

    var symbol: String {
        switch self {
        case .folder: "folder.fill"
        case .image: "photo"
        case .file: "doc"
        case .text: "text.alignleft"
        case .link: "link"
        case .entity: "circle.hexagongrid.fill"
        }
    }

    var label: String {
        switch self {
        case .folder: tr("Dossier")
        case .image: tr("Image")
        case .file: tr("Fichier")
        case .text: tr("Note")
        case .link: tr("Lien")
        case .entity: tr("Entité")
        }
    }
}

struct FileRef: Decodable, Hashable {
    let name: String
    let mime: String
    let size: UInt64
    let sha256: String
}

struct Item: Decodable, Identifiable, Hashable {
    let uuid: UUID
    let kind: ItemKind
    let title: String
    let text: String?
    let url: String?
    let entityType: String?
    let file: FileRef?
    let folder: UUID?
    let tags: [String]?
    let starred: Bool?
    let source: String?
    let color: String?
    let fields: [Field]?
    let created: Date
    let addedBy: String

    var id: UUID { uuid }
}

struct GraphLink: Decodable, Hashable, Identifiable {
    let from: UUID
    let to: UUID
    let label: String
    var id: String { "\(from)>\(to)" }
}

struct Point: Decodable, Hashable {
    let x: Double
    let y: Double
}

struct Tree: Decodable {
    let uuid: UUID
    let title: String
    let status: Status
    let summary: String
    let tags: [String]
    let created: Date
    let links: [GraphLink]
    let layout: [UUID: Point]?
    let members: [Member]
    /// What is drawn on the graph beside the cards.
    let board: [GraphMark]
    /// The cards made larger or smaller by hand.
    let cardSizes: [UUID: CGSize]
    /// How the values of a card are shown, by detail name (« » for a link's address).
    let faces: [UUID: [String: ValueFace]]
    /// The cards hidden, locked, or shown although they are in a folder.
    let flags: [UUID: CardFlags]
    /// The note that gathers what is added to the report.
    let report: UUID?

    enum CodingKeys: String, CodingKey { case uuid, title, status, summary, tags, created, links, layout, members, board }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(UUID.self, forKey: .uuid)
        title = try c.decode(String.self, forKey: .title)
        status = try c.decode(Status.self, forKey: .status)
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        created = try c.decode(Date.self, forKey: .created)
        links = try c.decodeIfPresent([GraphLink].self, forKey: .links) ?? []
        members = try c.decodeIfPresent([Member].self, forKey: .members) ?? []
        let drawn = (try c.decodeIfPresent([String: LenientMark].self, forKey: .board) ?? [:]).values.compactMap(\.mark)
        cardSizes = Dictionary(drawn.compactMap { m in m.type == .size ? m.item.map { ($0, CGSize(width: m.w, height: m.h)) } : nil },
                               uniquingKeysWith: { a, _ in a })
        faces = Dictionary(drawn.compactMap { m in m.type == .faces ? m.item.map { ($0, m.faces ?? [:]) } : nil },
                           uniquingKeysWith: { a, _ in a })
        flags = Dictionary(drawn.compactMap { m in m.type == .flags ? m.item.map { ($0, m.flags ?? CardFlags()) } : nil },
                           uniquingKeysWith: { a, _ in a })
        report = drawn.first { $0.type == .report }?.item
        board = drawn.filter(\.isDrawn)
            .sorted { $0.z == $1.z ? $0.id < $1.id : $0.z < $1.z }
        // JSON object keys are uuid strings
        let raw = try c.decodeIfPresent([String: Point].self, forKey: .layout) ?? [:]
        layout = Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } })
    }
}

enum Trust: String, Decodable, Hashable {
    case verified, unsigned, invalid
}

/// Who writes in this vault: a name and the key that signs their versions.
struct IdentityInfo: Decodable {
    let name: String
    let key: String
    let fingerprint: String
    let fingerprintLong: String
}

struct Member: Decodable, Identifiable, Hashable {
    let name: String
    let key: String
    let since: Date
    /// Their vault's onion address, when they sync over Tor.
    let onion: String?
    var id: String { key }
}

/// The same short fingerprint as the core: 4 hex digits of the key's SHA-256.
enum Fingerprint {
    static func short(_ key: String) -> String {
        long(key).prefix(4).description
    }

    static func long(_ key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02X", $0) }.joined()
        let head = Array(digest.prefix(32))
        return stride(from: 0, to: 32, by: 4).map { String(head[$0..<$0 + 4]) }.joined(separator: " ")
    }
}

struct InvestigationData: Decodable {
    let tree: Tree
    let items: [Item]
    let trash: [Item]
    let tags: [String: String]
    /// Items two people changed in the same place, waiting for a choice.
    let conflicts: [ConflictInfo]
}

struct ConflictInfo: Decodable, Identifiable {
    let item: UUID
    let fields: [String]
    let theirsAuthor: String
    let ours: Item
    let theirs: Item
    var id: UUID { item }
}

/// What receiving a share did to one investigation.
/// Tor sync for the open vault.
struct TorInfo: Decodable {
    struct Status: Decodable, Equatable {
        /// off, starting, online, failed
        let state: String
        let address: String?
        let message: String?
    }
    struct Event: Decodable {
        let received: Received?
        let error: String?
    }
    /// One relay of a Tor circuit.
    struct Hop: Decodable, Hashable {
        let nickname: String
        /// Two-letter country code.
        let country: String?
    }
    /// The relays one connection went through, our side only.
    struct Route: Decodable, Hashable {
        /// The member's name; none when someone came to us.
        let peer: String?
        let outgoing: Bool
        let at: Int64
        let hops: [Hop]
    }
    let enabled: Bool
    /// Sync was turned on or off at least once; until then the app turns it on by itself.
    let chosen: Bool
    let address: String?
    let tor: Status
    let events: [Event]
    let routes: [Route]

    enum CodingKeys: String, CodingKey { case enabled, chosen, address, tor, events, routes }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        chosen = try c.decode(Bool.self, forKey: .chosen)
        address = try c.decodeIfPresent(String.self, forKey: .address)
        tor = try c.decode(Status.self, forKey: .tor)
        events = try c.decode([Event].self, forKey: .events)
        routes = try c.decodeIfPresent([Route].self, forKey: .routes) ?? []
    }
}

/// One member reached during a sync, or not.
struct PeerResult: Decodable, Sendable {
    let name: String
    let received: Received?
    let error: String?
}

struct Received: Decodable, Identifiable, Sendable {
    enum Outcome: String, Decodable, Sendable {
        case new, upToDate = "up_to_date", fastForward = "fast_forward", merged
    }
    let investigation: UUID
    let title: String
    let outcome: Outcome
    let added: Int
    let changed: Int
    let conflicts: Int
    var id: UUID { investigation }

    var sentence: String {
        let counts = [added > 0 ? tr("\(added) ajoutés") : nil,
                      changed > 0 ? tr("\(changed) modifiés") : nil]
            .compactMap { $0 }.joined(separator: ", ")
        switch outcome {
        case .new: return tr("Nouvelle enquête, \(added) éléments")
        case .upToDate: return tr("Déjà à jour : rien de nouveau")
        case .fastForward: return counts.isEmpty ? tr("Mise à jour") : tr("Mise à jour : \(counts)")
        case .merged: return counts.isEmpty ? tr("Fusionnée avec ta version") : tr("Fusionnée avec ta version : \(counts)")
        }
    }
}

/// How the fields of an item are called on screen.
enum FieldNames {
    static func label(_ f: String) -> String {
        switch f {
        case "title": tr("Titre")
        case "text": tr("Notes")
        case "url": tr("Adresse")
        case "source": tr("Source")
        case "entity_type": tr("Type")
        case "color": tr("Couleur")
        case "starred": tr("Étoile")
        case "tags": tr("Étiquettes")
        case "date": tr("Date")
        case "place": tr("Lieu")
        case "folder": tr("Dossier")
        case "file": tr("Fichier")
        default: FieldCatalog.label(f)
        }
    }

    static func value(_ f: String, of i: Item) -> String {
        let v: String? = switch f {
        case "title": i.title
        case "text": i.text
        case "url": i.url
        case "source": i.source
        case "entity_type": i.entityType.map { EntityTypes.label($0) }
        case "color": i.color
        case "starred": (i.starred ?? false) ? tr("oui") : tr("non")
        case "tags": i.tags?.joined(separator: ", ")
        case "file": i.file?.name
        default: i.fields?.first { $0.name.caseInsensitiveCompare(f) == .orderedSame }?.value
        }
        guard let v, !v.isEmpty else { return tr("(vide)") }
        return v
    }
}

struct InvSummary: Decodable, Identifiable, Hashable {
    let uuid: UUID
    let title: String
    let status: Status
    let head: String
    var id: UUID { uuid }
}

enum VersionKind: String, Decodable {
    case auto, checkpoint, restore, merge
}

struct Action: Decodable, Hashable {
    let op: String
    let item: UUID?
    let detail: String
}

struct VersionInfo: Decodable, Identifiable, Hashable {
    let id: String
    let date: Date
    let author: String
    let kind: VersionKind
    let message: String
    let actions: [Action]
    /// The author's public key, when the version is signed.
    let signer: String?
    let trust: Trust

    /// `renard · 7F3A`, or just the name for versions made before signatures.
    var signedBy: String {
        guard let signer else { return author }
        return "\(author) · \(Fingerprint.short(signer))"
    }

    var short: String { String(id.prefix(10)) }

    var summary: String {
        if !message.isEmpty { return message }
        let parts = actions.map { a -> String in
            let verb = switch a.op {
            case "create": tr("Création")
            case "add": tr("Ajout")
            case "edit": tr("Modification")
            case "delete": tr("Corbeille")
            case "restore_item": tr("Récupération")
            case "link": tr("Lien")
            case "unlink": tr("Lien retiré")
            case "move": tr("Déplacement")
            case "draw": tr("Dessin")
            case "relabel": tr("Flèche renommée")
            case "reverse": tr("Flèche inversée")
            case "rename": tr("Renommage")
            case "merge": tr("Fusion")
            case "resolve": tr("Conflit tranché")
            default: a.op.capitalized
            }
            return a.detail.isEmpty ? verb : "\(verb) · \(a.detail)"
        }
        var seen = Set<String>()
        let unique = parts.filter { seen.insert($0).inserted }
        return unique.prefix(3).joined(separator: ", ") + (unique.count > 3 ? " +\(unique.count - 3)" : "")
    }
}

struct DiffLine: Decodable, Hashable {
    let tag: String
    let text: String
}

struct Change: Decodable {
    let before: Item
    let after: Item
    let text: [DiffLine]
}

struct Diff: Decodable {
    let added: [Item]
    let removed: [Item]
    let changed: [Change]
    let linksAdded: [GraphLink]
    let linksRemoved: [GraphLink]

    var isEmpty: Bool { added.isEmpty && removed.isEmpty && changed.isEmpty && linksAdded.isEmpty && linksRemoved.isEmpty }
}

struct VaultMeta: Decodable {
    let name: String
    let encrypted: Bool
    let header: HeaderInfo
}

extension UInt64 {
    var humanSize: String { ByteCountFormatter.string(fromByteCount: Int64(self), countStyle: .file) }
}

// MARK: - Members, roles and invitation links (docs/SYNC.md, permissions)

enum Role: String, Codable, CaseIterable, Comparable, Hashable, Sendable {
    case reader, writer, admin, owner

    var label: String {
        switch self {
        case .reader: tr("Lecteur")
        case .writer: tr("Rédacteur")
        case .admin: tr("Admin")
        case .owner: tr("Propriétaire")
        }
    }

    var detail: String {
        switch self {
        case .reader: tr("Lit et reçoit les changements, n'écrit rien.")
        case .writer: tr("Écrit, fait des points de sauvegarde, tranche les conflits.")
        case .admin: tr("Invite, change les rôles, exclut les lecteurs et rédacteurs.")
        case .owner: tr("Tout, nomme les admins, transmet l'enquête.")
        }
    }

    private var rank: Int { Role.allCases.firstIndex(of: self)! }
    static func < (a: Role, b: Role) -> Bool { a.rank < b.rank }
}

struct MemberInfo: Decodable, Identifiable, Hashable {
    let key: String
    let name: String
    let fingerprint: String
    let role: Role?
    /// in, excluded or left
    let status: String
    let me: Bool
    var id: String { key }
}

struct PendingInfo: Decodable, Identifiable, Hashable {
    let decision: String
    let by: String
    let byKey: String
    let key: String
    let name: String
    var id: String { decision }
}

struct SuccessorInfo: Decodable, Hashable {
    let key: String
    let name: String
    let days: Int
}

struct ClaimInfo: Decodable, Hashable {
    let decision: String
    let key: String
    let date: Date
    let effective: Date
}

struct MembersView: Decodable {
    let myKey: String?
    let myRole: Role?
    let members: [MemberInfo]
    let twoAdmins: Bool
    let pending: [PendingInfo]
    let successor: SuccessorInfo?
    let claim: ClaimInfo?
    let lastOwner: Date?
    let implicit: Bool
    /// An investigation from before signatures: rights are not checked.
    let open: Bool

    func name(_ key: String) -> String {
        members.first { $0.key == key }?.name ?? Fingerprint.short(key)
    }
}

/// What a decision did; only the fields the history needs.
struct ActInfo: Decodable, Hashable {
    let op: String
    let key: String?
    let name: String?
    let role: Role?
    let days: Int?
    let twoAdmins: Bool?
}

struct DecisionInfo: Decodable, Identifiable, Hashable {
    let id: String
    let signer: String
    let signerName: String
    let date: Date
    let act: ActInfo
    /// applied, pending, waiting or rejected
    let state: String
}

struct LinkInfo: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let investigation: UUID
    let name: String
    let role: Role
    let code: String?
    let hasPassword: Bool
    let maxUses: Int
    let uses: Int
    let expires: Date
    let waitingRoom: Bool
    let locked: Bool
    let revoked: Bool
    let valid: Bool
}

struct JoinRequest: Decodable, Identifiable, Hashable {
    let link: String
    let investigation: UUID
    let key: String
    let name: String
    let at: Date
    var id: String { link + key }
}

struct AlertInfo: Decodable, Identifiable, Hashable {
    let at: Date
    let investigation: UUID
    let message: String
    var id: String { "\(at.timeIntervalSince1970)\(message)" }
}

/// What the Members page shows, read in one go.
struct MembersPageData {
    var view: MembersView
    var decisions: [DecisionInfo]
    var links: [LinkInfo]
    var requests: [JoinRequest]
    var alerts: [AlertInfo]
    var me: IdentityInfo?
}
