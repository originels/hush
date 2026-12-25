import AppKit
import Darwin

/// A newer Hush, taken from its GitHub releases. The core (hush-update) finds it, downloads it and checks that it is
/// signed by Hush's key; here it takes the place of this app when Hush quits. Left on, the person has nothing to do;
/// turned off, Hush only says there is one.
@MainActor final class Updater: ObservableObject {
    static let shared = Updater()

    struct Found: Codable, Equatable {
        let version: String
        let file: String
        let size: UInt64
        let sha256: String
    }

    enum Phase: Equatable {
        case idle, looking, upToDate
        /// There is one, waiting for a yes.
        case available(Found)
        case downloading(Found, UInt64)
        /// In place at the next quit.
        case ready(Found)
        /// This app cannot be replaced from inside: the site has the new one.
        case byHand(Found)
        case failed(String)
    }

    @Published private(set) var phase = Phase.idle
    /// « Plus tard », until the next start.
    @Published var hushed = false
    @Published var automatic = UserDefaults.standard.object(forKey: "updatesAutomatic") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(automatic, forKey: "updatesAutomatic")
            if automatic, case .available(let f) = phase { get(f) }
        }
    }

    /// Whether this copy knows the key of the releases.
    let possible = (try? HushCore.update("ready")).map { $0 == Data("true".utf8) } ?? false
    static let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"

    /// The new app, unpacked and checked.
    private var fresh: URL?
    private var again = false
    private var timer: Timer?

    private init() {}

    /// Soon after the start, then four times a day.
    func start() {
        guard possible, timer == nil else { return }
        Self.sweep()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.look() }
        let t = Timer(timeInterval: 6 * 3600, repeats: true) { _ in Task { @MainActor in Updater.shared.look() } }
        t.tolerance = 600
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// `asked`: by the person, who then sees that GitHub does not answer.
    func look(asked: Bool = false) {
        switch phase {
        case .looking, .downloading, .ready: return
        default: break
        }
        let before = phase
        if asked { phase = .looking }
        Task {
            do {
                let data = try await HushCore.updateInBackground("look", ["version": Self.current, "file": "Hush.zip"])
                guard let f = try JSONDecoder().decode(Found?.self, from: data) else { phase = .upToDate; return }
                if !Self.replaceable { phase = .byHand(f) } else if automatic { get(f) } else { phase = .available(f) }
            } catch {
                phase = asked || (error as? HushError)?.code == "not_ours" ? .failed(Self.said(error)) : before
            }
        }
    }

    func get(_ f: Found) {
        phase = .downloading(f, 0)
        UpdateProgress.on = { n in Task { @MainActor in Updater.shared.arrived(n) } }
        Task {
            do {
                let found = try JSONSerialization.jsonObject(with: JSONEncoder().encode(f))
                let data = try await HushCore.updateInBackground("fetch", ["found": found, "dir": Self.folder.path])
                let zip = URL(fileURLWithPath: try JSONDecoder().decode(String.self, from: data))
                switch try await Task.detached(operation: { try Self.unpack(zip, version: f.version) }).value {
                case .some(let app): fresh = app; phase = .ready(f)
                // it asks for a newer macOS
                case .none: phase = .byHand(f)
                }
            } catch {
                phase = .failed(Self.said(error))
            }
        }
    }

    private func arrived(_ n: UInt64) {
        if case .downloading(let f, _) = phase { phase = .downloading(f, n) }
    }

    /// Quits, so that the new one starts. macOS does not quit under a window like the settings: once it is closed.
    func restart(tries: Int = 40) {
        if NSApp.windows.contains(where: { $0.attachedSheet != nil }) {
            if tries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.restart(tries: tries - 1) } }
            return
        }
        again = true
        NSApp.terminate(nil)
        // still here: something held the app back
        again = false
    }

    func openSite() { NSWorkspace.shared.open(URL(string: "https://originels.github.io/hush/")!) }

    /// The very last thing Hush does, once the vault is saved: the two apps change places in one step, so there is
    /// always a whole one, whatever happens.
    func finish() {
        guard case .ready = phase, let fresh, Self.replaceable else { return }
        let app = Bundle.main.bundleURL, fm = FileManager.default
        let next = app.deletingLastPathComponent().appendingPathComponent(".Hush-\(UUID().uuidString).app")
        defer { try? fm.removeItem(at: next) }
        guard (try? fm.copyItem(at: fresh, to: next)) != nil, renamex_np(next.path, app.path, UInt32(RENAME_SWAP)) == 0 else { return }
        try? fm.removeItem(at: Self.folder)
        guard again else { return }
        // starts it once this one has quit, so both never hold the vault at once
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; open \"$0\"", app.path]
        try? task.run()
    }

    // MARK: -

    private static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "hush").appendingPathComponent("update")

    /// The app and its folder can be written, and it is not run from a disk image or from where macOS isolates
    /// an app just downloaded.
    private static var replaceable: Bool {
        let app = Bundle.main.bundleURL, fm = FileManager.default
        return app.pathExtension == "app" && !app.path.contains("/AppTranslocation/")
            && fm.isWritableFile(atPath: app.path) && fm.isWritableFile(atPath: app.deletingLastPathComponent().path)
    }

    /// What an interrupted update left beside the app.
    private static func sweep() {
        guard replaceable else { return }
        let dir = Bundle.main.bundleURL.deletingLastPathComponent(), fm = FileManager.default
        for n in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where n.hasPrefix(".Hush-") && n.hasSuffix(".app") {
            try? fm.removeItem(at: dir.appendingPathComponent(n))
        }
    }

    /// The app of the zip: whole, this one's successor, and made for this macOS (else nil).
    nonisolated private static func unpack(_ zip: URL, version: String) throws -> URL? {
        let to = zip.deletingLastPathComponent().appendingPathComponent("app")
        try? FileManager.default.removeItem(at: to)
        try run("/usr/bin/ditto", "-x", "-k", zip.path, to.path)
        let app = to.appendingPathComponent("Hush.app")
        try run("/usr/bin/codesign", "--verify", "--deep", "--strict", app.path)
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info["CFBundleShortVersionString"] as? String == version else { throw HushError(code: "not_ours", message: "") }
        let least = (info["LSMinimumSystemVersion"] as? String ?? "0").split(separator: ".").map { Int($0) ?? 0 } + [0, 0, 0]
        let os = OperatingSystemVersion(majorVersion: least[0], minorVersion: least[1], patchVersion: least[2])
        return ProcessInfo.processInfo.isOperatingSystemAtLeast(os) ? app : nil
    }

    nonisolated private static func run(_ tool: String, _ args: String...) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw HushError(code: "not_ours", message: "") }
    }

    private static func said(_ e: Error) -> String {
        switch (e as? HushError)?.code {
        case "unreachable": tr("GitHub ne répond pas pour l'instant.")
        case "not_ours": tr("Ce qui est arrivé n'est pas signé par Hush : rien n'a été installé.")
        default: tr("La mise à jour n'a pas pu être enregistrée sur ce disque.")
        }
    }
}

/// How much of the download arrived, called by the core from its thread, ten times a second at most.
private enum UpdateProgress {
    nonisolated(unsafe) static var on: ((UInt64) -> Void)?
    nonisolated(unsafe) static var last = Date.distantPast
}

extension HushCore {
    /// One operation on the updates: see `hush_update` in hush-ffi.
    static func update(_ op: String, _ args: [String: Any] = [:]) throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: args.merging(["op": op]) { $1 })
        return try take(hush_update(String(decoding: body, as: UTF8.self)) { n in
            guard Date().timeIntervalSince(UpdateProgress.last) > 0.1 else { return }
            UpdateProgress.last = Date()
            UpdateProgress.on?(n)
        })
    }

    static func updateInBackground(_ op: String, _ args: [String: Any]) async throws -> Data {
        try await withCheckedThrowingContinuation { c in
            DispatchQueue.global(qos: .utility).async { c.resume(with: Result { try update(op, args) }) }
        }
    }
}
