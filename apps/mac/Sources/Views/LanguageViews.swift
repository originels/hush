import AppKit
import SwiftUI

/// Hush follows the Mac's language, or the one chosen here. It is shown at once: the pages are drawn again,
/// on the vault that stays open.
@MainActor final class LanguageSwitch: ObservableObject {
    static let shared = LanguageSwitch()

    @Published private(set) var code = Shown.now.code
    @Published private(set) var chosen = AppLanguage.chosen
    private var waiting: NSObjectProtocol?

    /// `inSettings`: the settings are drawn again too. Any other window over the page may hold something being
    /// written: the language changes once it is closed.
    func choose(_ l: AppLanguage, inSettings: Bool) {
        guard l != chosen else { return }
        chosen = l
        AppLanguage.chosen = l
        if let waiting { NotificationCenter.default.removeObserver(waiting) }
        waiting = nil
        if inSettings || !NSApp.windows.contains(where: { $0.attachedSheet != nil }) { return show() }
        waiting = NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LanguageSwitch.shared.sheetClosed() }
        }
    }

    private func sheetClosed() {
        guard !NSApp.windows.contains(where: { $0.attachedSheet != nil }) else { return }
        if let waiting { NotificationCenter.default.removeObserver(waiting) }
        waiting = nil
        show()
    }

    private func show() {
        // a name being written is kept
        NSApp.windows.forEach { $0.makeFirstResponder(nil) }
        Shown.take(chosen)
        code = Shown.now.code
        // once SwiftUI has written its own
        DispatchQueue.main.async { SystemMenus.follow() }
    }
}

/// The language menu, in Hush's menu bar.
struct LanguagePicker: View {
    let settingsShown: Bool
    @ObservedObject private var language = LanguageSwitch.shared

    var body: some View {
        Picker(selection: Binding(get: { language.chosen }, set: { language.choose($0, inSettings: settingsShown) })) {
            ForEach(AppLanguage.allCases) { l in
                Text(verbatim: l.name).tag(l)
                if l == .system { Divider() }
            }
        } label: {
            Text(verbatim: tr("Langue"))
        }
    }
}

/// The same choice in the settings, as one of Hush's buttons.
struct LanguageButton: View {
    @ObservedObject private var language = LanguageSwitch.shared

    var body: some View {
        Menu {
            ForEach(AppLanguage.allCases) { l in
                Toggle(isOn: Binding(get: { language.chosen == l }, set: { _ in language.choose(l, inSettings: true) })) { Text(verbatim: l.name) }
                if l == .system { Divider() }
            }
        } label: {
            HStack(spacing: 7) {
                Text(verbatim: language.chosen.name)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundColor(HushTheme.muted)
            }
        }
        .menuStyle(.button)
        .buttonStyle(HushButtonStyle())
        .menuIndicator(.hidden)
        .accessibilityLabel(Text("Langue"))
        .accessibilityValue(Text(verbatim: language.chosen.name))
    }
}

/// The menus macOS adds itself (« Édition », « Fenêtre », « Quitter Hush ») take their language when the app starts.
/// Their titles in every language are in its own tables: without them, those menus wait for the next start.
@MainActor enum SystemMenus {
    private static let tables: [[String: Any]] = [("SwiftUI", "MainMenu"), ("SwiftUI", "Scenes"), ("AppKit", "MenuCommands"), ("AppKit", "InputManager"), ("AppKit", "DictationManager")]
        .compactMap { NSDictionary(contentsOf: URL(fileURLWithPath: "/System/Library/Frameworks/\($0).framework/Resources/\($1).loctable")) as? [String: Any] }
    private static let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Hush"
    /// The languages these titles may be in now.
    private static var seen = [Bundle.main.preferredLocalizations.first ?? "fr"]
    /// Every title they may have, and what it is now.
    private static var to: [String: String] = [:]
    private static var watch: CFRunLoopObserver?

    private static func texts(_ code: String) -> [String: String] {
        let names = code == "zh-Hans" ? ["zh_CN", "zh_Hans"] : [code.replacingOccurrences(of: "-", with: "_"), "en"]
        return tables.reduce(into: [:]) { all, t in
            guard let l = names.lazy.compactMap({ t[$0] as? [String: Any] }).first else { return }
            for case (let k, let v as String) in l where all[k] == nil { all[k] = v.replacingOccurrences(of: "%@", with: app) }
        }
    }

    static func follow() {
        if watch == nil {
            // SwiftUI also makes whole menus again, and tells nobody: looked at before the app goes back to waiting.
            // Only from the first change of language on.
            watch = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 1_999_999) { _, _ in
                MainActor.assumeIsolated { renameAll() }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), watch, .commonModes)
        }
        let now = texts(Shown.now.code)
        guard !now.isEmpty else { return }
        to = [:]
        for code in seen where code != Shown.now.code {
            for (k, v) in texts(code) where to[v] == nil && now[k] != v { to[v] = now[k] }
        }
        // a word that is right in this language stays
        now.values.forEach { to[$0] = nil }
        if !seen.contains(Shown.now.code) { seen.append(Shown.now.code) }
        renameAll()
    }

    private static func renameAll() {
        guard let m = NSApp.mainMenu else { return }
        m.items.forEach(rename)
        // SwiftUI writes them again each time a menu opens: right after it, so do we
        afters.removeAll { a in !m.items.contains { $0.submenu?.delegate === a } }
        for case let s? in m.items.map(\.submenu) {
            guard let d = s.delegate, !(d is After) else { continue }
            let a = After(d)
            afters.append(a)
            s.delegate = a
        }
    }

    /// A menu keeps no hold on its delegate.
    private static var afters: [After] = []

    /// SwiftUI's own delegate of a menu, followed by the titles in the right language.
    private final class After: NSObject, NSMenuDelegate {
        private let first: NSMenuDelegate

        init(_ first: NSMenuDelegate) { self.first = first }

        override func responds(to s: Selector!) -> Bool { super.responds(to: s) || first.responds(to: s) }
        override func forwardingTarget(for s: Selector!) -> Any? { first }

        func menuNeedsUpdate(_ menu: NSMenu) {
            first.menuNeedsUpdate?(menu)
            menu.items.forEach(rename)
        }

        func menuWillOpen(_ menu: NSMenu) {
            first.menuWillOpen?(menu)
            menu.items.forEach(rename)
        }
    }

    private static func rename(_ i: NSMenuItem) {
        if let t = to[i.title] { i.title = t }
        guard let s = i.submenu else { return }
        if let t = to[s.title] { s.title = t }
        s.items.forEach(rename)
    }
}
