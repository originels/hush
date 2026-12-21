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

/// The language menu, in Hush's menu bar and in the vault settings.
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

struct LanguageCard: View {
    var body: some View {
        HushCard(padding: 16) {
            HushLabel("Langue")
            HStack {
                LanguagePicker().labelsHidden().fixedSize()
                Spacer()
            }
            Text("Hush suit la langue du Mac, sauf si tu en choisis une ici. Les enquêtes, elles, restent dans la langue où elles ont été écrites.")
                .font(.system(size: 11)).foregroundColor(HushTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
