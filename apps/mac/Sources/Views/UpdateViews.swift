import SwiftUI

/// « Mises à jour », in the settings of the app.
struct UpdateSettings: View {
    @EnvironmentObject var store: VaultStore
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        if updater.possible {
            SettingsGroup(title: "Mises à jour") {
                SettingsRow(symbol: "arrow.down.circle", title: Text("Mettre à jour tout seul"),
                            detail: Text("Hush télécharge la nouvelle version et l'installe quand tu le quittes. Sinon, il te prévient seulement.")) {
                    Toggle("Mettre à jour tout seul", isOn: $updater.automatic).toggleStyle(.switch).labelsHidden().controlSize(.small)
                } more: {}
                PanelLine()
                SettingsRow(symbol: "checkmark.seal", title: Text(verbatim: "Hush " + Updater.current),
                            detail: Text("Hush demande à GitHub s'il existe une nouvelle version : GitHub voit ton adresse IP, rien de tes projets."),
                            state: state.map { (Text(verbatim: $0.text), $0.color) }) {
                    switch updater.phase {
                    case .available(let f): Button("Mettre à jour") { updater.get(f) }.buttonStyle(HushButtonStyle(primary: true))
                    case .ready: Button("Relancer") { store.showSettings = false; updater.restart() }.buttonStyle(HushButtonStyle(primary: true))
                    case .byHand: Button("Ouvrir le site") { updater.openSite() }.buttonStyle(HushButtonStyle())
                    case .looking, .downloading: ProgressView().controlSize(.small)
                    default: Button("Vérifier") { updater.look(asked: true) }.buttonStyle(HushButtonStyle())
                    }
                } more: {}
            }
        }
    }

    private var state: (text: String, color: Color)? {
        switch updater.phase {
        case .idle: nil
        case .looking: (tr("Recherche…"), HushTheme.muted)
        case .upToDate: (tr("À jour"), HushTheme.accent)
        case .available(let f): (tr("Hush \(f.version) est disponible."), HushTheme.accent)
        case .downloading(let f, let n): (tr("Téléchargement de Hush \(f.version) : \(Int(n * 100 / max(f.size, 1))) %"), HushTheme.accent)
        case .ready(let f): (tr("Hush \(f.version) est prêt : il s'installe quand tu quittes."), HushTheme.accent)
        case .byHand(let f): (tr("Hush \(f.version) est disponible, mais ne peut pas s'installer tout seul ici."), HushTheme.amber)
        case .failed(let why): (why, HushTheme.amber)
        }
    }
}

/// A new version, said once at the bottom of the window.
struct UpdateBanner: View {
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        if !updater.hushed, let said {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle").font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.accent)
                Text(verbatim: said).font(.system(size: 12)).foregroundColor(HushTheme.text).fixedSize()
                Group {
                    switch updater.phase {
                    case .available(let f): Button("Mettre à jour") { updater.get(f) }
                    case .byHand: Button("Ouvrir le site") { updater.openSite() }
                    default: Button("Relancer") { updater.restart() }
                    }
                }
                .buttonStyle(HushButtonStyle(primary: true))
                Button("Plus tard") { withAnimation { updater.hushed = true } }.buttonStyle(HushButtonStyle())
            }
            .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.08)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var said: String? {
        switch updater.phase {
        case .available(let f), .byHand(let f): tr("Hush \(f.version) est disponible.")
        case .ready(let f): tr("Hush \(f.version) est prêt.")
        default: nil
        }
    }
}
