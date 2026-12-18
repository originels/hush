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
}

enum Status: String, Codable, CaseIterable {
    case open, paused, closed

    var label: String {
        switch self {
        case .open: "En cours"
        case .paused: "En pause"
        case .closed: "Close"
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
        case .folder: "Dossier"
        case .image: "Image"
        case .file: "Fichier"
        case .text: "Note"
        case .link: "Lien"
        case .entity: "Entité"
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

    enum CodingKeys: String, CodingKey { case uuid, title, status, summary, tags, created, links, layout }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(UUID.self, forKey: .uuid)
        title = try c.decode(String.self, forKey: .title)
        status = try c.decode(Status.self, forKey: .status)
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        created = try c.decode(Date.self, forKey: .created)
        links = try c.decodeIfPresent([GraphLink].self, forKey: .links) ?? []
        // JSON object keys are uuid strings
        let raw = try c.decodeIfPresent([String: Point].self, forKey: .layout) ?? [:]
        layout = Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } })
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
struct Received: Decodable, Identifiable {
    enum Outcome: String, Decodable {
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
        let counts = [added > 0 ? "\(added) ajouté\(added > 1 ? "s" : "")" : nil,
                      changed > 0 ? "\(changed) modifié\(changed > 1 ? "s" : "")" : nil]
            .compactMap { $0 }.joined(separator: ", ")
        switch outcome {
        case .new: return "Nouvelle enquête, \(added) élément\(added > 1 ? "s" : "")"
        case .upToDate: return "Déjà à jour : rien de nouveau"
        case .fastForward: return counts.isEmpty ? "Mise à jour" : "Mise à jour : \(counts)"
        case .merged: return counts.isEmpty ? "Fusionnée avec ta version" : "Fusionnée avec ta version : \(counts)"
        }
    }
}

/// How the fields of an item are called on screen.
enum FieldNames {
    static func label(_ f: String) -> String {
        switch f {
        case "title": "Titre"
        case "text": "Notes"
        case "url": "Adresse"
        case "source": "Source"
        case "entity_type": "Type"
        case "color": "Couleur"
        case "starred": "Étoile"
        case "tags": "Étiquettes"
        case "date": "Date"
        case "place": "Lieu"
        case "folder": "Dossier"
        case "file": "Fichier"
        default: f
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
        case "starred": (i.starred ?? false) ? "oui" : "non"
        case "tags": i.tags?.joined(separator: ", ")
        case "file": i.file?.name
        default: nil
        }
        guard let v, !v.isEmpty else { return "(vide)" }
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

    var short: String { String(id.prefix(10)) }

    var summary: String {
        if !message.isEmpty { return message }
        let parts = actions.map { a -> String in
            let verb = switch a.op {
            case "create": "Création"
            case "add": "Ajout"
            case "edit": "Modification"
            case "delete": "Corbeille"
            case "restore_item": "Récupération"
            case "link": "Lien"
            case "unlink": "Lien retiré"
            case "move": "Déplacement"
            case "relabel": "Flèche renommée"
            case "reverse": "Flèche inversée"
            case "rename": "Renommage"
            case "merge": "Fusion"
            case "resolve": "Conflit tranché"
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
