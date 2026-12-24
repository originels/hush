import AppKit
import SwiftUI

/// Hush follows the Mac's language, or the one chosen here. macOS reads it when an app starts,
/// so changing it relaunches Hush (the vault is closed and saved first).
enum LanguageSwitch {
    static func choose(_ l: AppLanguage) {
        guard l != AppLanguage.chosen else { return }
        AppLanguage.chosen = l
        let a = NSAlert()
        a.messageText = tr("Redémarrer Hush ?")
        a.informativeText = tr("La nouvelle langue s'affiche au prochain lancement. Le coffre ouvert est enregistré et verrouillé.")
        a.addButton(withTitle: tr("Redémarrer"))
        a.addButton(withTitle: tr("Plus tard"))
        if a.runModal() == .alertFirstButtonReturn { relaunch() }
    }

    static func relaunch() {
        let url = Bundle.main.bundleURL
        // start the new copy once this one has quit, so both never hold the vault at once
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; open \"$0\"", url.path]
        try? task.run()
        NSApp.terminate(nil)
    }
}

/// The language menu, in Hush's menu bar.
struct LanguagePicker: View {
    @State private var chosen = AppLanguage.chosen

    var body: some View {
        Picker(selection: Binding(get: { chosen }, set: { chosen = $0; LanguageSwitch.choose($0) })) {
            ForEach(AppLanguage.allCases) { l in
                Text(verbatim: l.name).tag(l)
                if l == .system { Divider() }
            }
        } label: {
            Text("Langue")
        }
    }
}

/// The same choice in the settings, as one of Hush's buttons.
struct LanguageButton: View {
    @State private var chosen = AppLanguage.chosen

    var body: some View {
        Menu {
            ForEach(AppLanguage.allCases) { l in
                Toggle(isOn: Binding(get: { chosen == l }, set: { _ in
                    chosen = l
                    LanguageSwitch.choose(l)
                })) { Text(verbatim: l.name) }
                if l == .system { Divider() }
            }
        } label: {
            HStack(spacing: 7) {
                Text(verbatim: chosen.name)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundColor(HushTheme.muted)
            }
        }
        .menuStyle(.button)
        .buttonStyle(HushButtonStyle())
        .menuIndicator(.hidden)
        .accessibilityLabel(Text("Langue"))
        .accessibilityValue(Text(verbatim: chosen.name))
    }
}
