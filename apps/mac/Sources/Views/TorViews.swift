import AppKit
import SwiftUI

// Syncing over Tor (docs/SYNC.md, step 3): joining, and the note
// that says what a sync brought.

/// Adding a project from elsewhere: a file someone gave, one's own backup, or an invitation.
struct AddProjectSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var usePassword = false
    @State private var password = ""
    /// The link has a waiting room: someone must let us in, then we try again.
    @State private var waiting: String?
    @State private var working = false
    @State private var result: Received?
    @State private var failure: String?
    @State private var file: URL?
    @State private var hovering = false

    var body: some View {
        if let file { ReceiveSheet(file: file) } else { choices }
    }

    private var fileBox: some View {
        Button { file = HushFiles.askReceived() } label: {
            HStack(spacing: 12) {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 18)).foregroundColor(HushTheme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Choisir un fichier…").font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
                    Text("Un partage ou ta sauvegarde (.hush). Tu peux aussi le glisser ici.")
                        .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hovering ? 0.06 : 0.03)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(hovering ? HushTheme.accent : Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first(where: { $0.pathExtension == "hush" }) else { return false }
            file = u
            return true
        } isTargeted: { hovering = $0 }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ajouter un projet").font(.system(size: 17, weight: .bold)).foregroundColor(HushTheme.text)
            if let r = result {
                Text("« \(r.title) » — \(r.sentence)")
                    .font(.system(size: 13)).foregroundColor(HushTheme.text)
                HStack {
                    Spacer()
                    Button("Ouvrir") {
                        store.open(r.investigation)
                        dismiss()
                    }
                    .buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                }
            } else {
                if !working && waiting == nil {
                    fileBox
                    HushLabel("Ou avec une invitation").padding(.top, 4)
                }
                Text("Colle l'invitation qu'un membre t'a envoyée. Elle commence par « hush: ».")
                    .font(.system(size: 12)).foregroundColor(HushTheme.secondary)
                HushField(placeholder: "hush:…", text: $code)
                    .disabled(working || waiting != nil)
                Toggle("Ce lien a un mot de passe", isOn: $usePassword)
                    .toggleStyle(.checkbox).font(.system(size: 12)).foregroundColor(HushTheme.secondary)
                    .disabled(working)
                if usePassword {
                    HushField(placeholder: "Mot de passe du lien", text: $password, secure: true)
                        .disabled(working)
                }
                if let waiting, !working {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "person.crop.circle.badge.clock").foregroundColor(HushTheme.amber)
                        Text("\(waiting) Donne-lui tes 4 caractères pour qu'il te reconnaisse, puis réessaie.")
                            .font(.system(size: 12)).foregroundColor(HushTheme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if working {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Connexion par Tor… (jusqu'à une minute)").font(.system(size: 12)).foregroundColor(HushTheme.secondary)
                    }
                }
                if let failure {
                    Text(failure).font(.system(size: 12)).foregroundColor(HushTheme.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("La synchronisation par Tor sera activée pour ce coffre.")
                    .font(.system(size: 11)).foregroundColor(HushTheme.muted)
                HStack {
                    Spacer()
                    Button("Annuler") { dismiss() }.buttonStyle(HushButtonStyle()).keyboardShortcut(.cancelAction)
                    Button(waiting == nil ? "Rejoindre" : "Réessayer") { go() }
                        .buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                        .disabled(working || !code.lowercased().contains("hush:"))
                        .opacity(working || !code.lowercased().contains("hush:") ? 0.5 : 1)
                }
            }
        }
        .padding(22)
        .frame(width: 480)
        .background(HushTheme.window)
    }

    private func go() {
        working = true
        failure = nil
        Task {
            do {
                let pw = usePassword && !password.isEmpty ? password : nil
                if let r = try await store.join(code.trimmingCharacters(in: .whitespacesAndNewlines), password: pw) {
                    result = r
                    waiting = nil
                } else {
                    failure = tr("L'autre coffre n'a rien envoyé.")
                }
            } catch let e as HushError where e.code == "waiting" {
                waiting = e.localizedDescription
            } catch {
                failure = error.localizedDescription
            }
            working = false
        }
    }
}

/// What a sync brought, at the bottom of the window for a few seconds.
struct SyncToast: View {
    @EnvironmentObject var store: VaultStore

    var body: some View {
        if let note = store.syncNote {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12, weight: .semibold)).foregroundColor(HushTheme.accent)
                Text(note).font(.system(size: 12)).foregroundColor(HushTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Button { store.syncNote = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundColor(HushTheme.muted)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: 520)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.08)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
            .padding(.bottom, 18)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: note) {
                try? await Task.sleep(for: .seconds(10))
                if store.syncNote == note { withAnimation { store.syncNote = nil } }
            }
        }
    }
}

extension UUID: @retroactive Identifiable {
    public var id: UUID { self }
}

/// Where Tor sync stands, in words and colour. Sync starts by itself when a vault opens on
/// Wi-Fi; turned off, Hush stays off Tor and shares nothing until it is turned back on.
enum SyncLabel {
    static func title(_ p: VaultStore.SyncPhase) -> String {
        switch p {
        case .off, .noWifi, .failed: tr("Hors ligne")
        case .connecting, .syncing, .waiting: tr("Synchronisation")
        case .upToDate, .alone: tr("Synchronisé")
        }
    }

    /// Beside the title: how long a round trip through Tor takes, or why there is none.
    @MainActor static func note(_ store: VaultStore) -> String? {
        switch store.syncPhase {
        case .noWifi: tr("pas de Wi‑Fi")
        case .failed: tr("Tor injoignable")
        case .syncing, .upToDate, .waiting, .alone: store.tor?.latency.map { "\($0) ms" }
        case .off, .connecting: nil
        }
    }

    static func detail(_ p: VaultStore.SyncPhase) -> String {
        switch p {
        case .off: tr("Rien n'est partagé avec les autres membres.")
        case .noWifi: tr("Pas de Wi‑Fi. La synchronisation reprend dès qu'il revient.")
        case .connecting: tr("Connexion au réseau Tor…")
        case .syncing: tr("Échange avec les autres membres…")
        case .upToDate(let d): tr("À jour, \(ago(d)).")
        case .waiting(let d):
            if let d { tr("Des membres n'ont pas répondu. Dernière synchro \(ago(d)).") } else { tr("En ligne, en attente des autres membres.") }
        case .alone: tr("Personne d'autre à synchroniser pour l'instant.")
        case .failed: tr("Connexion impossible : Tor ne répond pas. Nouvel essai dans une minute.")
        }
    }

    private static func ago(_ d: Date) -> String {
        d.ago
    }

    /// Grey when nothing goes through, white once connected, and between the two while waiting.
    static func tint(_ p: VaultStore.SyncPhase) -> Color {
        switch p {
        case .off, .noWifi, .failed: HushTheme.muted
        case .connecting, .syncing, .waiting: Color(hex: "#B0B3B9")
        case .upToDate, .alone: HushTheme.text
        }
    }
}

/// Turns Tor off, or back on.
struct TorSwitch: View {
    @EnvironmentObject var store: VaultStore

    var body: some View {
        let off = store.syncPhase == .off
        Button { store.setTor(off) } label: {
            Text(off ? "Activer" : "Désactiver")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(HushButtonStyle())
        .help(off
              ? "Reprend la synchronisation par Tor avec les autres membres"
              : "Coupe Tor et la synchronisation : plus rien n'est partagé avec les autres membres")
    }
}

/// The bar: full when up to date, empty when off, a sliding segment while it works.
struct SyncTrack: View {
    let phase: VaultStore.SyncPhase
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                switch phase {
                case .connecting, .syncing:
                    TimelineView(.animation) { t in
                        let x = CGFloat(t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4)
                        Capsule().fill(tint)
                            .frame(width: w * 0.35)
                            .offset(x: -w * 0.35 + x * w * 1.35)
                    }
                    .clipShape(Capsule())
                case .upToDate:
                    Capsule().fill(tint)
                case .waiting, .alone:
                    Capsule().fill(tint.opacity(0.35))
                case .failed:
                    Capsule().fill(tint.opacity(0.6)).frame(width: w * 0.15)
                case .off, .noWifi:
                    EmptyView()
                }
            }
        }
        .frame(height: 4)
    }
}

/// The path Tor takes: for each recent connection, the relays on our side, then the part only the other member knows.
struct TorRoutes: View {
    @EnvironmentObject var store: VaultStore
    let limit: CGFloat

    var body: some View {
        let routes = store.tor?.routes ?? []
        VStack(alignment: .leading, spacing: 14) {
            if routes.isEmpty {
                Text(store.tor?.tor.state == "online"
                     ? "Aucune connexion pour l'instant. Le chemin apparaît à la première synchronisation avec un autre membre."
                     : "Tor n'est pas connecté.")
                    .font(.system(size: 12)).foregroundColor(HushTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                UpTo(height: limit) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            ForEach(Array(routes.enumerated()), id: \.offset) { _, r in route(r) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            Text("Chaque relais ne connaît que le précédent et le suivant. Ton côté s'arrête au point de rendez-vous ; l'autre membre y arrive par trois relais à lui, que personne ne voit. Tor change de chemin régulièrement.")
                .font(.system(size: 10.5)).foregroundColor(HushTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func route(_ r: TorInfo.Route) -> some View {
        let who = r.peer.map { $0 == "invitation" ? tr("un membre (invitation)") : $0 } ?? tr("un membre")
        let when = Date(timeIntervalSince1970: TimeInterval(r.at)).ago
        let capitalized = who.prefix(1).uppercased() + who.dropFirst()
        return VStack(alignment: .leading, spacing: 0) {
            Text(r.outgoing ? "Vers \(who) · \(when)" : "\(capitalized) est venu · \(when)")
                .font(.system(size: 11, weight: .semibold)).foregroundColor(HushTheme.secondary)
                .padding(.bottom, 8)
            step(tr("Toi"), role: tr("ce Mac"), dot: HushTheme.text)
            ForEach(Array(r.hops.enumerated()), id: \.offset) { i, h in
                step("\(Self.flag(h.country)) \(h.nickname)", role: role(i, of: r.hops.count, country: h.country), dot: HushTheme.accent)
            }
            step(tr("3 relais cachés"), role: tr("choisis par l'autre membre"), dot: HushTheme.muted, dashed: true)
            step(r.peer.flatMap { $0 == "invitation" ? nil : $0 } ?? tr("l'autre membre"), role: tr("son coffre .onion"), dot: HushTheme.green, last: true)
        }
    }

    private func step(_ title: String, role: String, dot: Color, dashed: Bool = false, last: Bool = false) -> some View {
        TorStep(title: title, role: role, dot: dot, dashed: dashed, last: last)
    }

    private func role(_ i: Int, of n: Int, country: String?) -> String {
        let place = country.flatMap { appLocale.localizedString(forRegionCode: $0.uppercased()) }
        let kind = i == 0 ? tr("garde, l'entrée dans Tor") : (i == n - 1 ? tr("point de rendez-vous") : tr("relais"))
        return place.map { "\(kind) · \($0)" } ?? kind
    }

    /// The flag emoji of a two-letter country code.
    static func flag(_ code: String?) -> String {
        guard let code, code.count == 2 else { return "🌐" }
        return code.uppercased().unicodeScalars
            .compactMap { UnicodeScalar(127397 + $0.value) }
            .map { String($0) }.joined()
    }
}

/// One place on the path: where it is, and what it does there.
struct TorStep: View {
    let title: String
    let role: String
    var dot: Color = HushTheme.accent
    var dashed = false
    var last = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                Circle().fill(dot).frame(width: 8, height: 8).padding(.top, 4)
                if !last {
                    Rectangle()
                        .fill(dashed ? HushTheme.muted.opacity(0.5) : HushTheme.line.opacity(3))
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).font(.system(size: 12.5, weight: .medium)).foregroundColor(dashed ? HushTheme.secondary : HushTheme.text)
                Text(verbatim: role).font(.system(size: 10.5)).foregroundColor(HushTheme.muted)
            }
            .padding(.bottom, last ? 0 : 10)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
