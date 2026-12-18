import AppKit
import Foundation
import SwiftUI

enum Page: Hashable {
    case home
    case investigation(UUID)
    case files
    case history
    case trash
    case settings
}

enum InvTab: String, CaseIterable, Hashable {
    case graph, list, timeline
}

/// The open vault and what the window shows. Every write goes through the core and is saved at once.
@MainActor
final class VaultStore: ObservableObject {
    @Published private(set) var handle: VaultHandle?
    @Published private(set) var meta: VaultMeta?
    @Published private(set) var investigations: [InvSummary] = []
    @Published private(set) var current: InvestigationData?
    @Published private(set) var history: [VersionInfo] = []
    @Published var page: Page = .home
    @Published var tab: InvTab = .graph
    @Published var selection: UUID? {
        didSet { if selection != nil { selectedLink = nil } }
    }
    /// An arrow of the graph, selected instead of a card.
    @Published var selectedLink: GraphLink? {
        didSet { if selectedLink != nil { selection = nil } }
    }
    @Published var error: String?

    @AppStorage("author") var author: String = NSFullUserName().split(separator: " ").first.map(String.init) ?? "moi"

    var isOpen: Bool { handle != nil }

    var currentInvestigation: UUID? {
        if case let .investigation(u) = page { return u }
        return nil
    }

    // MARK: - Opening and closing

    func adopt(_ h: VaultHandle) {
        handle = h
        page = .home
        RecentVaults.add(h.url)
        reload()
        if let first = investigations.first { open(first.uuid) }
    }

    func close() {
        do { try handle?.close() } catch { self.error = error.localizedDescription }
        handle = nil
        meta = nil
        investigations = []
        current = nil
        history = []
        selection = nil
    }

    // MARK: - Reading

    func reload() {
        guard let h = handle else { return }
        attempt {
            meta = try h.get("vault")
            investigations = try h.get("list")
            if let inv = currentInvestigation { try load(inv) }
        }
    }

    private func load(_ inv: UUID) throws {
        guard let h = handle else { return }
        current = try h.get("investigation", ["inv": inv])
        history = try h.get("history", ["inv": inv])
    }

    func open(_ inv: UUID) {
        page = .investigation(inv)
        selection = nil
        selectedLink = nil
        attempt { try load(inv) }
    }

    var items: [Item] { current?.items ?? [] }

    func item(_ u: UUID?) -> Item? {
        guard let u else { return nil }
        return items.first { $0.uuid == u }
    }

    func diff(from: String, to: String? = nil) -> Diff? {
        guard let h = handle, let inv = currentInvestigation else { return nil }
        return try? h.get("diff", ["inv": inv, "from": from, "to": to])
    }

    func itemHistory(_ item: UUID) -> [(VersionInfo, Item?)] {
        struct Entry: Decodable { let version: VersionInfo; let item: Item? }
        guard let h = handle, let inv = currentInvestigation,
              let list: [Entry] = try? h.get("item_history", ["inv": inv, "item": item]) else { return [] }
        return list.map { ($0.version, $0.item) }
    }

    // MARK: - Writing

    /// Runs a change in the core, saves, and refreshes the window.
    private func write(_ body: (VaultHandle) throws -> Void) {
        guard let h = handle else { return }
        attempt {
            try body(h)
            try h.call("save")
        }
        reload()
    }

    private func attempt(_ body: () throws -> Void) {
        do { try body() } catch { self.error = error.localizedDescription }
    }

    func createInvestigation(_ title: String) {
        var created: UUID?
        write { h in
            let s: String = try h.get("create_investigation", ["title": title])
            created = UUID(uuidString: s)
        }
        if let created { open(created) }
    }

    func setStatus(_ s: Status) {
        guard let inv = currentInvestigation else { return }
        write { try $0.call("set_investigation", ["inv": inv, "status": s.rawValue]) }
    }

    func setInvestigation(title: String? = nil, summary: String? = nil) {
        guard let inv = currentInvestigation else { return }
        write { try $0.call("set_investigation", ["inv": inv, "title": title, "summary": summary]) }
    }

    func deleteInvestigation(_ inv: UUID) {
        write { try $0.call("delete_investigation", ["inv": inv]) }
        page = .home
        current = nil
    }

    @discardableResult
    func addItem(kind: ItemKind, title: String, text: String? = nil, url: String? = nil, entityType: String? = nil, source: String? = nil, at point: CGPoint? = nil, linkFrom: UUID? = nil) -> UUID? {
        guard let inv = currentInvestigation else { return nil }
        var created: UUID?
        write { h in
            let s: String = try h.get("add_item", ["inv": inv, "kind": kind.rawValue, "title": title, "text": text, "url": url, "entity_type": entityType, "source": source])
            created = UUID(uuidString: s)
            if let u = created, let p = point {
                try h.call("move", ["inv": inv, "item": u, "x": p.x, "y": p.y])
            }
            if let u = created, let from = linkFrom {
                try h.call("link", ["inv": inv, "from": from, "to": u, "label": ""])
            }
        }
        selection = created
        return created
    }

    func addFiles(_ urls: [URL], near point: CGPoint? = nil) {
        guard let inv = currentInvestigation else { return }
        var last: UUID?
        write { h in
            for (i, url) in urls.enumerated() {
                let s: String = try h.get("add_path", ["inv": inv, "path": url.path])
                if let u = UUID(uuidString: s) {
                    last = u
                    if let p = point {
                        try h.call("move", ["inv": inv, "item": u, "x": p.x + Double(i) * 24, "y": p.y + Double(i) * 24])
                    }
                }
            }
        }
        selection = last
    }

    func update(_ item: UUID, _ fields: [String: Any?]) {
        guard let inv = currentInvestigation else { return }
        var args = fields
        args["inv"] = inv
        args["item"] = item
        write { try $0.call("update_item", args) }
    }

    func delete(_ item: UUID) {
        guard let inv = currentInvestigation else { return }
        write { try $0.call("delete_item", ["inv": inv, "item": item]) }
        if selection == item { selection = nil }
    }

    func restoreItem(_ item: UUID) {
        guard let inv = currentInvestigation else { return }
        write { try $0.call("restore_item", ["inv": inv, "item": item]) }
    }

    func link(_ a: UUID, _ b: UUID, label: String) {
        guard let inv = currentInvestigation, a != b else { return }
        write { try $0.call("link", ["inv": inv, "from": a, "to": b, "label": label]) }
    }

    func unlink(_ a: UUID, _ b: UUID) {
        guard let inv = currentInvestigation else { return }
        write { try $0.call("unlink", ["inv": inv, "from": a, "to": b]) }
    }

    func relabel(_ l: GraphLink, _ label: String) {
        guard let inv = currentInvestigation, label != l.label else { return }
        write { try $0.call("relabel_link", ["inv": inv, "from": l.from, "to": l.to, "label": label]) }
        selectedLink = current?.tree.links.first { $0.from == l.from && $0.to == l.to }
    }

    func reverse(_ l: GraphLink) {
        guard let inv = currentInvestigation else { return }
        write { try $0.call("reverse_link", ["inv": inv, "from": l.from, "to": l.to]) }
        selectedLink = current?.tree.links.first { $0.from == l.to && $0.to == l.from }
    }

    func removeLink(_ l: GraphLink) {
        unlink(l.from, l.to)
        selectedLink = nil
    }

    /// Several cards at once (auto-arrange), as one version.
    func moveMany(_ points: [UUID: CGPoint]) {
        guard let inv = currentInvestigation, !points.isEmpty else { return }
        write { h in
            for (u, p) in points {
                try h.call("move", ["inv": inv, "item": u, "x": p.x, "y": p.y])
            }
        }
    }

    func move(_ item: UUID, to p: CGPoint) {
        guard let inv = currentInvestigation else { return }
        write { try $0.call("move", ["inv": inv, "item": item, "x": p.x, "y": p.y]) }
    }

    func checkpoint(_ message: String) {
        guard let inv = currentInvestigation else { return }
        write { try $0.call("checkpoint", ["inv": inv, "message": message]) }
    }

    func restore(_ version: String) {
        guard let inv = currentInvestigation else { return }
        write { try $0.call("restore", ["inv": inv, "version": version]) }
    }

    func tag(_ name: String) {
        guard let inv = currentInvestigation else { return }
        write { try $0.call("tag", ["inv": inv, "name": name]) }
    }

    func export(_ item: Item) {
        guard let inv = currentInvestigation, let h = handle else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.file?.name ?? item.title
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        try? FileManager.default.removeItem(at: dest)
        attempt { try h.call("export_file", ["inv": inv, "item": item.uuid, "path": dest.path]) }
    }

    /// Reads a stored file into a private temporary folder and opens it with its app.
    func preview(_ item: Item) {
        guard let inv = currentInvestigation, let h = handle, let f = item.file else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hush-\(UUID().uuidString)", isDirectory: true)
        attempt {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let dest = dir.appendingPathComponent(f.name)
            try h.call("export_file", ["inv": inv, "item": item.uuid, "path": dest.path])
            NSWorkspace.shared.open(dest)
            TempFiles.track(dir)
        }
    }

    // MARK: - Sharing

    /// Writes the investigation alone into `url`, locked by a one-time code which is returned.
    func share(_ inv: UUID, to url: URL) -> String? {
        guard let h = handle else { return nil }
        if url.standardizedFileURL == h.url.standardizedFileURL {
            error = "Choisis un autre nom : c'est le fichier du coffre ouvert."
            return nil
        }
        do {
            // the save panel has already asked before replacing
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            let fast = ProcessInfo.processInfo.environment["HUSH_INSECURE_FAST_KDF"] == "1"
            let code: String = try h.get("share", ["inv": inv, "path": url.path, "fast_kdf": fast])
            reload()
            return code
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    /// Brings in the investigations of a share. Throws so the sheet can say "wrong code" in place.
    func receive(_ url: URL, code: String) throws -> [Received] {
        guard let h = handle else { return [] }
        let r: [Received] = try h.get("receive", ["path": url.path, "code": code])
        reload()
        return r
    }

    func resolveConflict(_ item: UUID, takeTheirs: Bool) {
        guard let inv = currentInvestigation else { return }
        write { try $0.call("resolve_conflict", ["inv": inv, "item": item, "take": takeTheirs ? "theirs" : "ours"]) }
    }

    func rename(_ name: String) {
        write { try $0.call("rename", ["name": name]) }
    }

    func changePassword(_ pw: String) -> Bool {
        guard let h = handle else { return false }
        do {
            try h.call("change_password", ["password": pw])
            reload()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func createRecovery() -> [String] {
        guard let h = handle else { return [] }
        do { return try h.get("create_recovery", ["threshold": 2, "pieces": 3]) } catch {
            self.error = error.localizedDescription
            return []
        }
    }
}

/// Files read out of the vault to be looked at: removed when the vault closes or the app quits.
enum TempFiles {
    private static var dirs: [URL] = []
    static func track(_ u: URL) { dirs.append(u) }
    static func clean() {
        for d in dirs { try? FileManager.default.removeItem(at: d) }
        dirs = []
    }
}

/// The last opened vaults. Only their paths, never their contents.
enum RecentVaults {
    static func list() -> [URL] {
        (UserDefaults.standard.stringArray(forKey: "recent") ?? [])
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func add(_ u: URL) {
        var l = (UserDefaults.standard.stringArray(forKey: "recent") ?? []).filter { $0 != u.path }
        l.insert(u.path, at: 0)
        UserDefaults.standard.set(Array(l.prefix(6)), forKey: "recent")
    }

    static func remove(_ u: URL) {
        let l = (UserDefaults.standard.stringArray(forKey: "recent") ?? []).filter { $0 != u.path }
        UserDefaults.standard.set(l, forKey: "recent")
    }
}
