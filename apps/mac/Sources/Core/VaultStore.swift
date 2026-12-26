import AppKit
import Foundation
import SwiftUI

enum Page: Hashable {
    case home
    case investigation(UUID)
    case files
    case timeline
    case places
}

/// The open vault and what the window shows. Every write goes through the core and is saved at once.
@MainActor
final class VaultStore: ObservableObject {
    @Published private(set) var handle: VaultHandle?
    @Published private(set) var meta: VaultMeta?
    @Published private(set) var investigations: [InvSummary] = []
    /// What the home page shows of each project, read again only when the project changed.
    @Published private(set) var overviews: [UUID: ProjectOverview] = [:]
    private var overviewStamps: [UUID: InvSummary] = [:]
    /// The projects that are our own copy of someone else's.
    @Published private(set) var copies: [CopyInfo] = []
    /// A share or a backup to take projects from, once a vault is open.
    @Published var arriving: URL?
    @Published private(set) var current: InvestigationData?
    @Published private(set) var history: [VersionInfo] = [] {
        didSet {
            edits = Dictionary(history.flatMap(\.actions).compactMap { a in a.op == "edit" ? a.item.map { ($0, 1) } : nil },
                               uniquingKeysWith: +)
        }
    }
    /// How many times each item was edited since it was added.
    private(set) var edits: [UUID: Int] = [:]
    /// This Mac's account: the same in every vault, and in none of the files.
    @Published var account: AccountInfo?
    /// Nobody here yet: an account comes before any file.
    @Published var needsAccount = false
    /// One's own picture, never sent.
    @Published var photo: NSImage?
    /// A file opened before there was an account.
    @Published var waiting: URL?
    @Published var page: Page = .home
    /// The spoilers looked at since the project was opened: they are covered again when it closes.
    @Published var revealed: Set<UUID> = []

    @Published var selection: UUID? {
        didSet { if selection != nil { selectedLink = nil } }
    }
    /// An arrow of the graph, selected instead of a card.
    @Published var selectedLink: GraphLink? {
        didSet { if selectedLink != nil { selection = nil } }
    }
    /// A card the graph has to bring to the middle of the view.
    @Published var toShow: UUID?
    /// What is open in the modal: an item, or the selected arrow.
    @Published var opened: Opened?
    /// The window of searches.
    @Published var exploring: Exploring?
    /// The card to explore once its own window is closed.
    var exploreNext: UUID?
    @Published var error: String?
    /// « Réglages », shown in a sheet: the account, the open vault, the app.
    @Published var showSettings = false
    /// The Members page of the open investigation: roles, links, waiting room, decisions.
    @Published var membersData: MembersPageData?
    /// Manual mode, for the open investigation.
    @Published private(set) var manual: ManualStatus?
    /// Sending what was validated, not a routine sync.
    @Published private(set) var sending = false
    /// Tor sync: status, and what reached us.
    @Published private(set) var tor: TorInfo?
    @Published private(set) var syncing = false
    /// What the last sync brought, shown for a moment at the bottom of the window.
    @Published var syncNote: String?
    private var torTimer: Timer?
    private var lastAutoSync: Date?
    /// When another member was last reached, for the sync bar.
    @Published private(set) var lastSync: Date?
    /// Who answered in each investigation's last sync round.
    @Published private var rounds: [UUID: (reached: Int, missed: Int)] = [:]
    private var lastTorTry: Date?
    /// Versions to go back to, and forward again, while nothing else changed the investigation.
    @Published private var undoSteps: [String] = []
    @Published private var redoSteps: [String] = []
    @Published private var stepHead: String?
    let network = NetworkWatch.shared

    @AppStorage("author") var author: String = NSFullUserName().split(separator: " ").first.map(String.init) ?? tr("moi")

    var isOpen: Bool { handle != nil }
    var identity: IdentityInfo? { account?.identity }

    init() { loadAccount() }

    /// The investigation that writes go to: the open one, also on its other pages.
    var currentInvestigation: UUID? {
        switch page {
        case .home: nil
        case .investigation(let u): u
        case .files, .timeline, .places: current?.tree.uuid
        }
    }

    /// The graph is shown, not one of the other pages.
    var onBoard: Bool {
        if case .investigation = page { return true }
        return false
    }

    // MARK: - Opening and closing

    func adopt(_ h: VaultHandle) {
        handle = h
        page = .home
        RecentVaults.add(h.url)
        reload()
        startTorWatch()
        network.onChange = { [weak self] _ in self?.applyNetwork() }
        applyNetwork()
        // a vault of an older version had the account inside
        loadAccount()
    }

    func close() {
        PreviewCache.shared.clear()
        revealed = []
        showSettings = false
        torTimer?.invalidate()
        torTimer = nil
        tor = nil
        syncNote = nil
        lastAutoSync = nil
        lastSync = nil
        rounds = [:]
        lastTorTry = nil
        network.onChange = nil
        do { try handle?.close() } catch { self.error = error.localizedDescription }
        handle = nil
        meta = nil
        investigations = []
        overviews = [:]
        overviewStamps = [:]
        copies = []
        membersData = nil
        current = nil
        manual = nil
        history = []
        selection = nil
    }

    // MARK: - Tor sync

    private func startTorWatch() {
        torTimer?.invalidate()
        refreshTor()
        torTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshTor() }
        }
    }

    /// Reads Tor's state, and what other members brought while connected to us.
    func refreshTor() {
        guard let h = handle, let info: TorInfo = try? h.get("sync_info") else { return }
        let wasOnline = tor?.tor.state == "online"
        tor = info
        let news = info.events.compactMap(\.received).filter { $0.outcome != .upToDate }
        if !news.isEmpty {
            syncNote = news.map { "\($0.title) : \($0.sentence)" }.joined(separator: "\n")
        }
        // someone came by: new member, new address or new items
        if info.events.contains(where: { $0.error == nil }) {
            lastSync = Date()
            reload()
        } else {
            refreshDoor()
        }
        // Tor gave up: try again every minute while on Wi-Fi
        if info.tor.state == "failed", info.enabled, network.onWifi,
           Date().timeIntervalSince(lastTorTry ?? .distantPast) > 60 {
            lastTorTry = Date()
            attempt { try h.call("tor_resume") }
        }
        // online: sync at once, then every 5 minutes
        if info.tor.state == "online", !syncing,
           !wasOnline || Date().timeIntervalSince(lastAutoSync ?? .distantPast) > 300 {
            Task { await sync(quiet: true) }
        }
    }

    /// Turns Tor sync on or off for this vault, and remembers it. Off: no Tor, nothing shared.
    func setTor(_ on: Bool) {
        guard let h = handle else { return }
        attempt { try h.call("set_sync", ["on": on]) }
        refreshTor()
        applyNetwork()
    }

    /// Tor runs while the Mac is on Wi-Fi and sync is on, which it is by default until the user
    /// turns it off. Off Wi-Fi, Tor is paused without changing the setting.
    func applyNetwork() {
        guard let h = handle else { return }
        refreshTor()
        guard let info = tor else { return }
        if network.onWifi {
            if !info.chosen {
                attempt { try h.call("set_sync", ["on": true]) }
            } else if info.enabled, info.tor.state == "off" || info.tor.state == "failed" {
                lastTorTry = Date()
                attempt { try h.call("tor_resume") }
            }
        } else if info.tor.state != "off" {
            attempt { try h.call("tor_pause") }
        }
        refreshTor()
    }

    /// Where sync stands, for the bar.
    enum SyncPhase: Equatable {
        case off, noWifi, connecting, syncing, failed(String)
        /// Every other member answered.
        case upToDate(Date)
        /// Some, or all, did not: they don't have the latest changes. With the last time one did.
        case waiting(Date?)
        /// There is nobody else to sync with.
        case alone
    }

    var syncPhase: SyncPhase {
        guard let info = tor else { return .connecting }
        if info.chosen && !info.enabled { return .off }
        if !network.onWifi { return .noWifi }
        switch info.tor.state {
        case "online":
            if syncing { return .syncing }
            // before the first round ends, nothing is known
            if rounds.isEmpty && !investigations.isEmpty { return .waiting(lastSync) }
            if rounds.values.contains(where: { $0.missed > 0 }) { return .waiting(lastSync) }
            guard rounds.values.contains(where: { $0.reached > 0 }) else { return .alone }
            return lastSync.map { .upToDate($0) } ?? .waiting(nil)
        case "failed": return .failed(info.tor.message ?? tr("Tor ne répond pas"))
        default: return .connecting
        }
    }

    /// A one-time invitation into an investigation. Waits for Tor if it is still starting.
    func invite(_ inv: UUID) async -> String? {
        struct Code: Decodable, Sendable { let code: String }
        guard let h = handle else { return nil }
        do {
            let c: Code = try await h.getInBackground("invite", ["inv": inv])
            refreshTor()
            return c.code
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    /// Joins an investigation over Tor. Turns sync on if it was off.
    func join(_ code: String, password: String? = nil) async throws -> Received? {
        guard let h = handle else { return nil }
        let r: Received? = try await h.getInBackground("join", ["code": code, "password": password])
        _ = try? h.call("save")
        reload()
        refreshTor()
        return r
    }

    /// Syncs with the members that can be reached: one investigation, or all of them.
    func sync(_ only: UUID? = nil, quiet: Bool = false) async {
        guard let h = handle, !syncing else { return }
        guard tor?.enabled == true else {
            if !quiet { syncNote = tr("Active la synchronisation par Tor dans les réglages du coffre.") }
            return
        }
        syncing = true
        lastAutoSync = Date()
        defer { syncing = false }
        var lines: [String] = []
        var reached = 0
        if only == nil { rounds = rounds.filter { r in investigations.contains { $0.uuid == r.key } } }
        for inv in only.map({ [$0] }) ?? investigations.map(\.uuid) {
            let answer: [PeerResult]? = try? await h.getInBackground("sync", ["inv": inv])
            // locked, or another vault opened, meanwhile
            guard handle === h else { return }
            guard let results = answer else {
                rounds[inv] = (0, 1)
                continue
            }
            let missed = results.filter { $0.error != nil }.count
            rounds[inv] = (results.count - missed, missed)
            for r in results {
                if let e = r.error {
                    if !quiet { lines.append("\(r.name) : \(HushError.translate(e))") }
                } else {
                    reached += 1
                    if let rec = r.received, rec.outcome != .upToDate {
                        lines.append(tr("\(rec.title) : \(rec.sentence), avec \(r.name)"))
                    }
                }
            }
        }
        if !lines.isEmpty {
            syncNote = lines.joined(separator: "\n")
        } else if !quiet {
            syncNote = reached > 0 ? tr("Tout est à jour.") : tr("Aucun autre membre joignable par Tor pour l'instant.")
        }
        if reached > 0 { lastSync = Date() }
        reload()
    }

    // MARK: - Manual mode

    /// Turns manual mode on or off for the open investigation.
    func setManual(_ on: Bool) {
        guard let h = handle, let inv = currentInvestigation else { return }
        attempt { try h.call("set_manual", ["inv": inv, "on": on]) }
        forgetSteps()
        reload()
        if !on { Task { await sync(inv, quiet: true) } }
    }

    /// Makes the drafts one version with a message. False if it was refused.
    func validate(_ message: String) -> Bool {
        guard let h = handle, let inv = currentInvestigation else { return false }
        var done = false
        attempt {
            try h.call("validate", ["inv": inv, "message": message])
            done = true
        }
        forgetSteps()
        reload()
        return done
    }

    /// Sends what is validated: now to the members who answer, later to the others.
    func publish() async {
        guard let h = handle, let inv = currentInvestigation, !sending else { return }
        sending = true
        defer { sending = false }
        var done = false
        attempt {
            try h.call("publish", ["inv": inv])
            done = true
        }
        reload()
        guard done else { return }
        // a routine sync under way may have left with the version before
        while syncing { try? await Task.sleep(for: .milliseconds(200)) }
        guard handle === h else { return }
        rounds[inv] = nil
        await sync(inv, quiet: true)
        guard handle === h else { return }
        let r = rounds[inv] ?? (0, 0)
        syncNote = if r.reached == 0 {
            tr("Prêt à partir. Personne n'est joignable : ça partira dès qu'un membre se connecte.")
        } else if r.missed > 0 {
            tr("Envoyé. Les membres absents l'auront à leur prochaine connexion.")
        } else {
            tr("Envoyé à tous les membres.")
        }
    }

    /// Takes in what members sent.
    func acceptIncoming() {
        guard let h = handle, let inv = currentInvestigation else { return }
        attempt {
            let got: [Received] = try h.get("accept", ["inv": inv])
            let conflicts = got.reduce(0) { $0 + $1.conflicts }
            if conflicts > 0 { syncNote = tr("Récupéré, avec des conflits à trancher : \(conflicts)") }
        }
        forgetSteps()
        reload()
    }

    // MARK: - Reading

    func reload() {
        guard let h = handle else { return }
        attempt {
            meta = try h.get("vault")
            investigations = try h.get("list")
            copies = try h.get("copies")
            if let inv = currentInvestigation { try load(inv) } else { loadMembers(); loadOverviews() }
        }
    }

    /// Reads what the home page shows of the projects that changed since the last time.
    func loadOverviews() {
        guard let h = handle else { return }
        var all = overviews.filter { o in investigations.contains { $0.uuid == o.key } }
        for inv in investigations where overviewStamps[inv.uuid] != inv || all[inv.uuid] == nil {
            all[inv.uuid] = try? h.get("overview", ["inv": inv.uuid])
            overviewStamps[inv.uuid] = inv
        }
        overviews = all
    }

    /// The projects, the last changed first.
    var recentProjects: [InvSummary] {
        investigations.sorted { (overviews[$0.uuid]?.changed ?? .distantPast) > (overviews[$1.uuid]?.changed ?? .distantPast) }
    }

    private func load(_ inv: UUID) throws {
        guard let h = handle else { return }
        current = try h.get("investigation", ["inv": inv])
        history = try h.get("history", ["inv": inv])
        manual = try h.get("manual_status", ["inv": inv])
        loadMembers()
    }

    func open(_ inv: UUID) {
        if inv != current?.tree.uuid { forgetSteps() }
        page = .investigation(inv)
        selection = nil
        selectedLink = nil
        opened = nil
        attempt { try load(inv) }
    }

    /// The cards of the vault that already have one of these values, this project's first.
    func same(_ values: [LookedValue], except: UUID?) async -> [SameCard] {
        guard !values.isEmpty, let h = handle, let inv = currentInvestigation else { return [] }
        return (try? await h.getInBackground("same", ["inv": inv, "values": values.map { ["value": $0.value, "sure": $0.sure] as [String: Any] }, "except": except])) ?? []
    }

    /// The dates of the project, the oldest first, then those that were not understood.
    func timeline() async -> [CardDate] {
        guard let h = handle, let inv = currentInvestigation else { return [] }
        do {
            return try await h.getInBackground("timeline", CardDate.reading.merging(["inv": inv]) { $1 })
        } catch is CancellationError {
            return []
        } catch {
            self.error = error.localizedDescription
            return []
        }
    }

    /// What the timeline will understand of details being written: none for those that hold no date.
    func readDates(_ all: [(name: String, value: String)]) async -> [CardDate?] {
        guard !all.isEmpty, let h = handle else { return [] }
        return (try? await h.getInBackground("read_dates", CardDate.reading.merging(["dates": all.map { ["name": $0.name, "value": $0.value] }]) { $1 })) ?? []
    }

    /// Where the cards of the project are, then what was not understood.
    func places() async -> [CardPlace] {
        guard let h = handle, let inv = currentInvestigation else { return [] }
        do {
            return try await h.getInBackground("places", ["inv": inv, "lang": appLocale.identifier])
        } catch is CancellationError {
            return []
        } catch {
            self.error = error.localizedDescription
            return []
        }
    }

    /// What is drawn under them, and the names of the cities in sight. Both come with the app.
    func atlas() async -> Atlas? { try? await handle?.getInBackground("atlas", ["lang": appLocale.identifier]) }
    func cities(in sight: [String: [Double]]) async -> [CityName] {
        (try? await handle?.getInBackground("cities_in", ["lang": appLocale.identifier, "lat": sight["lat"], "lon": sight["lon"], "most": 140])) ?? []
    }

    /// Goes to a card found elsewhere: its project first, then its place on the graph.
    func show(_ s: SameCard) {
        if s.project != currentInvestigation || !onBoard { open(s.project) }
        toShow = s.item
    }

    var items: [Item] { current?.items ?? [] }

    /// Double-click: selects the item and opens it in the modal.
    func openItem(_ u: UUID) {
        selection = u
        opened = .item(u)
    }

    func openLink(_ l: GraphLink) {
        selectedLink = l
        opened = .link
    }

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
    func write(_ body: (VaultHandle) throws -> Void) {
        guard let h = handle else { return }
        let inv = currentInvestigation, before = history.first?.id
        attempt {
            try body(h)
            try h.call("save")
        }
        reload()
        noteStep(inv, before)
    }

    /// After a change made since the version `before`: it can be undone.
    private func noteStep(_ inv: UUID?, _ before: String?) {
        guard inv != nil, inv == current?.tree.uuid, let before, let now = history.first?.id, now != before else { return }
        // someone else's changes came in between: going back over them would erase them
        if before != stepHead { undoSteps = [] }
        undoSteps = undoSteps.suffix(99) + [before]
        redoSteps = []
        stepHead = now
    }

    /// Adds the results chosen: the images are asked first, then all comes in one version.
    func addFound(_ picks: [[String: Any]], service: String, from: UUID?, link: String, source: String) async throws -> ExploreAdded {
        let inv = currentInvestigation
        // what was added before a fault shows too
        let out: ExploreAdded
        do { out = try await explore("add", ["picks": picks, "service": service, "from": from.map { $0.uuidString.lowercased() } as Any? ?? NSNull(), "link": link, "source": source]) } catch {
            reload()
            throw error
        }
        reload()
        noteStep(inv, out.before)
        return out
    }

    // MARK: - Undo and redo

    // Each write makes a version: undoing restores the one before, as a new version.
    var canUndo: Bool { !undoSteps.isEmpty && history.first?.id == stepHead }
    var canRedo: Bool { !redoSteps.isEmpty && history.first?.id == stepHead }

    func undo() {
        guard canUndo, let to = undoSteps.popLast(), let from = stepHead, goBack(to) else { return }
        redoSteps.append(from)
    }

    func redo() {
        guard canRedo, let to = redoSteps.popLast(), let from = stepHead, goBack(to) else { return }
        undoSteps.append(from)
    }

    private func goBack(_ version: String) -> Bool {
        guard let h = handle, let inv = currentInvestigation else { return false }
        var done = false
        attempt {
            try h.call("restore", ["inv": inv, "version": version])
            done = true
        }
        reload()
        if done { stepHead = history.first?.id } else { forgetSteps() }
        return done
    }

    private func forgetSteps() {
        undoSteps = []
        redoSteps = []
        stepHead = nil
    }

    func attempt(_ body: () throws -> Void) {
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

    func setInvestigation(title: String? = nil, summary: String? = nil) {
        guard let inv = currentInvestigation else { return }
        write { try $0.call("set_investigation", ["inv": inv, "title": title, "summary": summary]) }
    }

    func renameInvestigation(_ inv: UUID, to title: String) {
        write { try $0.call("set_investigation", ["inv": inv, "title": title]) }
    }

    func deleteInvestigation(_ inv: UUID) {
        write {
            try $0.call("delete_investigation", ["inv": inv])
            // before the reload, which reads the open one again
            page = .home
            current = nil
        }
    }

    @discardableResult
    func addItem(kind: ItemKind, title: String, text: String? = nil, url: String? = nil, urlAt: Int? = nil, entityType: String? = nil, source: String? = nil, tags: [String] = [], fields: [[String: String]] = [], at point: CGPoint? = nil, linkFrom: UUID? = nil) -> UUID? {
        guard let inv = currentInvestigation else { return nil }
        var created: UUID?
        write { h in
            let s: String = try h.get("add_item", ["inv": inv, "kind": kind.rawValue, "title": title, "text": text, "url": url, "url_at": urlAt, "entity_type": entityType, "source": source,
                                              "tags": tags.isEmpty ? nil : tags, "fields": fields.isEmpty ? nil : fields])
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

    /// `aside`: they stay on the page of files until someone puts them on the graph.
    @discardableResult
    func addFiles(_ urls: [URL], near point: CGPoint? = nil, sizes: [CGSize?] = [], aside: Bool = false) -> [UUID] {
        guard let inv = currentInvestigation else { return [] }
        var last: UUID?
        var added: [UUID] = []
        write { h in
            for (i, url) in urls.enumerated() {
                let s: String = try h.get("add_path", ["inv": inv, "path": url.path])
                if let u = UUID(uuidString: s) {
                    last = u
                    added.append(u)
                    if let p = point {
                        try h.call("move", ["inv": inv, "item": u, "x": p.x + Double(i) * 24, "y": p.y + Double(i) * 24])
                    }
                    if i < sizes.count, let s = sizes[i] { try put([.size(of: u, s)], h, inv) }
                    if aside { try put([.flags(of: u, CardFlags(hidden: true, aside: true))], h, inv) }
                }
            }
        }
        selection = last
        return added
    }

    private func put(_ marks: [GraphMark], _ h: VaultHandle, _ inv: UUID) throws {
        try h.call("board_put", ["inv": inv, "elements": try JSONSerialization.jsonObject(with: JSONEncoder().encode(marks))])
    }

    /// An image an older version laid on the graph becomes a card like the others, where and as large as it shows.
    private func settle(_ items: [UUID], _ h: VaultHandle, _ inv: UUID) throws {
        guard let t = current?.tree else { return }
        for u in items {
            guard let old = t.pictures[u], let p = t.layout?[u], let s = t.cardSizes[u], let f = t.flags[u] else { continue }
            try put([.size(of: u, s), .flags(of: u, f)], h, inv)
            try h.call("move", ["inv": inv, "item": u, "x": p.x, "y": p.y])
            try h.call("board_remove", ["inv": inv, "ids": old])
        }
    }

    /// Saves and removes things drawn on the graph.
    func writeMarks(put: [GraphMark] = [], remove: [String] = []) {
        guard let inv = currentInvestigation, !put.isEmpty || !remove.isEmpty else { return }
        write { h in
            if !put.isEmpty {
                try h.call("board_put", ["inv": inv, "elements": try JSONSerialization.jsonObject(with: JSONEncoder().encode(put))])
            }
            if !remove.isEmpty { try h.call("board_remove", ["inv": inv, "ids": remove]) }
        }
    }

    /// How a card's values are shown; what is back to normal is not kept.
    func setFace(_ item: UUID, _ name: String, _ face: ValueFace) {
        var all = current?.tree.faces[item] ?? [:]
        all[name] = face
        setFaces(item, all)
    }

    func setFaces(_ item: UUID, _ faces: [String: ValueFace]) {
        guard let inv = currentInvestigation else { return }
        let all = faces.filter { $0.value != ValueFace() }
        let id = "faces-\(item.uuidString.lowercased())"
        write { h in
            if all.isEmpty {
                try h.call("board_remove", ["inv": inv, "ids": [id]])
            } else {
                let m = GraphMark(id: id, type: .faces, x: 0, y: 0, w: 0, h: 0, item: item, faces: all)
                try h.call("board_put", ["inv": inv, "elements": try JSONSerialization.jsonObject(with: JSONEncoder().encode([m]))])
            }
        }
    }

    func isOnGraph(_ item: Item) -> Bool { current?.tree.shown([item]).isEmpty == false }

    /// Puts an item on the graph, at the first free place if it had none, or takes it off.
    func setOnGraph(_ item: Item, _ on: Bool) {
        guard let t = current?.tree else { return }
        let u = item.uuid
        guard on else { return setFlags([u]) { $0.hidden = true; $0.aside = true } }
        let p = t.layout?[u] == nil ? t.positions(for: t.shown(items) + [item])[u] : nil
        setFlags([u], at: p.map { [u: $0] } ?? [:]) { $0.bring(inFolder: item.folder != nil) }
    }

    func isSpoiler(_ u: UUID) -> Bool { current?.tree.flags[u]?.spoiler == true }

    /// Whether the picture of this file has to stay blurred.
    func isCovered(_ u: UUID) -> Bool { isSpoiler(u) && !revealed.contains(u) }

    func setSpoiler(_ u: UUID, _ on: Bool, at places: [UUID: CGPoint] = [:]) {
        revealed.remove(u)
        setFlags([u], at: places) { $0.spoiler = on ? true : nil }
    }

    /// Hides, locks or shows cards, as one version; `at` keeps the place of those that had none saved.
    func setFlags(_ items: [UUID], at places: [UUID: CGPoint] = [:], _ change: (inout CardFlags) -> Void) {
        guard let inv = currentInvestigation, !items.isEmpty else { return }
        var put: [GraphMark] = [], remove: [String] = []
        for u in items {
            var f = current?.tree.flags[u] ?? CardFlags()
            change(&f)
            let m = GraphMark.flags(of: u, f)
            if f == CardFlags() { remove.append(m.id) } else { put.append(m) }
        }
        write { h in
            try settle(items, h, inv)
            if !put.isEmpty { try self.put(put, h, inv) }
            if !remove.isEmpty { try h.call("board_remove", ["inv": inv, "ids": remove]) }
            for (u, p) in places { try h.call("move", ["inv": inv, "item": u, "x": p.x, "y": p.y]) }
        }
    }

    /// Cards to the trash and drawings off the graph, as one version.
    func clear(cards: [UUID], marks: [String]) {
        guard let inv = currentInvestigation, !cards.isEmpty || !marks.isEmpty else { return }
        write { h in
            for u in cards { try h.call("delete_item", ["inv": inv, "item": u]) }
            if !marks.isEmpty { try h.call("board_remove", ["inv": inv, "ids": marks]) }
        }
        if let s = selection, cards.contains(s) { selection = nil }
    }

    /// Writes a card at the end of the report, a note made the first time. Returns the note.
    @discardableResult
    func addToReport(_ item: Item, at p: CGPoint) -> UUID? {
        if let u = current?.tree.report, let note = self.item(u) {
            update(u, ["text": [note.text ?? "", item.asText].filter { !$0.isEmpty }.joined(separator: "\n\n")])
            return u
        }
        let before = selection
        guard let u = addItem(kind: .text, title: tr("Rapport"), text: item.asText, at: p) else { return nil }
        writeMarks(put: [GraphMark(id: "report", type: .report, x: 0, y: 0, w: 0, h: 0, item: u)])
        selection = before
        return u
    }

    /// Gives a card a size, its middle being at `p`; no size: back to the one its content asks for.
    func resizeCard(_ item: UUID, _ size: CGSize?, at p: CGPoint) {
        guard let inv = currentInvestigation else { return }
        write { h in
            try settle([item], h, inv)
            if let size {
                try put([.size(of: item, size)], h, inv)
            } else {
                try h.call("board_remove", ["inv": inv, "ids": [GraphMark.size(of: item, .zero).id]])
            }
            try h.call("move", ["inv": inv, "item": item, "x": p.x, "y": p.y])
        }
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
        // a file that waits on its page comes to the graph with its link
        let waiting = [a, b].filter { current?.tree.flags[$0]?.aside == true }.map { u -> GraphMark in
            var f = current?.tree.flags[u] ?? CardFlags()
            f.bring(inFolder: item(u)?.folder != nil)
            return .flags(of: u, f)
        }
        write { h in
            try h.call("link", ["inv": inv, "from": a, "to": b, "label": label])
            if !waiting.isEmpty { try self.put(waiting, h, inv) }
        }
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
            try settle(Array(points.keys), h, inv)
            for (u, p) in points {
                try h.call("move", ["inv": inv, "item": u, "x": p.x, "y": p.y])
            }
        }
    }

    func move(_ item: UUID, to p: CGPoint) {
        guard let inv = currentInvestigation else { return }
        write { h in
            try settle([item], h, inv)
            try h.call("move", ["inv": inv, "item": item, "x": p.x, "y": p.y])
        }
    }

    func restore(_ version: String) {
        guard let inv = currentInvestigation else { return }
        write { try $0.call("restore", ["inv": inv, "version": version]) }
    }

    func tag(_ name: String, version: String) {
        guard let inv = currentInvestigation else { return }
        // the same name would silently leave the other version
        if let marked = current?.tags[name], marked != version {
            error = tr("Ce nom est déjà sur une autre version.")
            return
        }
        write { try $0.call("tag", ["inv": inv, "name": name, "version": version]) }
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

    // MARK: - Conflicts, name and password

    // MARK: - Backups and received files

    private var fastKDF: Bool { ProcessInfo.processInfo.environment["HUSH_INSECURE_FAST_KDF"] == "1" }

    /// Writes projects, with our place in each, into a file `password` opens.
    func backUp(_ invs: Set<UUID>, to url: URL, password: String) async throws {
        guard let h = handle, !invs.isEmpty else { return }
        let _: Int = try await h.getInBackground("backup", ["invs": invs.map(\.uuidString), "path": url.path, "password": password, "fast_kdf": fastKDF])
        if handle === h { reload() }
    }

    /// Writes projects into one file for someone else. Returns the code that opens it, kept nowhere.
    func share(_ invs: Set<UUID>, to url: URL) async throws -> String {
        guard let h = handle else { return "" }
        let code: String = try await h.getInBackground("share", ["invs": invs.map(\.uuidString), "path": url.path, "fast_kdf": fastKDF])
        if handle === h { reload() }
        return code
    }

    /// The projects in a file: a backup, with its password, or a share, with its code.
    func lookInto(_ url: URL, secret: String) async throws -> [Offer] {
        guard let h = handle else { return [] }
        return try await h.getInBackground("look_into", ["path": url.path, "code": secret])
    }

    /// Takes in projects of a file. `picks`: each one, with the copy of it to update, if any.
    func receive(_ url: URL, secret: String, picks: [UUID: UUID?]) async throws -> [Received] {
        guard let h = handle else { return [] }
        let list = picks.map { inv, copy in ["investigation": inv.uuidString].merging(copy.map { ["update": $0.uuidString] } ?? [:]) { $1 } }
        let r: [Received] = try await h.getInBackground("receive", ["path": url.path, "code": secret, "picks": list])
        if handle === h { reload() }
        return r
    }

    /// What our copy would bring to the original, without changing anything.
    func previewMerge(_ copy: UUID, into: UUID) async throws -> Received? {
        try await handle?.getInBackground("preview_merge", ["inv": copy, "into": into])
    }

    func mergeCopy(_ copy: UUID, into: UUID) async throws -> Received? {
        guard let h = handle else { return nil }
        let r: Received = try await h.getInBackground("merge_copy", ["inv": copy, "into": into])
        if handle === h { reload() }
        return r
    }

    /// A file opened from the Finder, whatever it is and wherever we are.
    func openFile(_ url: URL) {
        let purpose = (try? HushCore.info(url))?.purpose
        if purpose == .share || purpose == .backup {
            showSettings = false
            arriving = url
        } else if !isOpen {
            waiting = url
        } else if url.standardizedFileURL.path != handle?.url.standardizedFileURL.path {
            let a = NSAlert()
            a.messageText = tr("Ouvrir « \(url.deletingPathExtension().lastPathComponent) » ?")
            a.informativeText = tr("Le coffre ouvert sera enregistré et verrouillé.")
            a.addButton(withTitle: tr("Ouvrir"))
            a.addButton(withTitle: tr("Annuler"))
            guard a.runModal() == .alertFirstButtonReturn else { return }
            close()
            waiting = url
        }
    }

    func resolveConflict(_ item: UUID, takeTheirs: Bool) {
        guard let inv = currentInvestigation else { return }
        write { try $0.call("resolve_conflict", ["inv": inv, "item": item, "take": takeTheirs ? "theirs" : "ours"]) }
    }

    func rename(_ name: String) {
        write { try $0.call("rename", ["name": name]) }
    }

    /// A new password, or the first one: the vault is then written again, encrypted.
    func changePassword(_ pw: String) async -> Bool {
        guard let h = handle else { return false }
        do {
            let _: Bool = try await h.getInBackground("change_password", ["password": pw, "fast_kdf": fastKDF])
            if handle === h { reload() }
            return true
        } catch {
            self.error = error.localizedDescription
            return false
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

/// What the item modal shows.
enum Opened: Identifiable, Equatable {
    case item(UUID)
    /// The selected arrow (`selectedLink`), which follows renames and reversals.
    case link

    var id: String {
        switch self {
        case .item(let u): "item-\(u)"
        case .link: "link"
        }
    }
}
