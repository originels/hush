import AppKit
import SwiftUI

// Syncing over Tor (docs/SYNC.md, step 3): the setting, invitations, joining, and the note
// that says what a sync brought.

/// Settings: Tor sync on or off, and where it stands.
struct TorCard: View {
    @EnvironmentObject var store: VaultStore

    var body: some View {
        let info = store.tor
        let on = info?.enabled ?? false
        HushCard(padding: 16) {
            HStack {
                HushLabel("Synchronisation par Tor")
                Spacer()
                Toggle("", isOn: Binding(get: { on }, set: { store.setTor($0) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            if on {
                HStack(spacing: 7) {
                    Circle().fill(color(info?.tor.state)).frame(width: 7, height: 7)
                    Text(label(info?.tor))
                        .font(.system(size: 12.5, weight: .medium)).foregroundColor(HushTheme.text)
                }
                if let a = info?.address {
                    Text(a)
                        .font(.system(size: 10.5, design: .monospaced)).foregroundColor(HushTheme.secondary)
                        .textSelection(.enabled)
                }
            }
            Text("Les membres de tes enquêtes se synchronisent directement, de Mac à Mac, à travers Tor : personne ne voit qui parle à qui ni ce qui passe, et il n'y a aucun serveur. Les autres te joignent quand Hush est ouvert ; sinon, ils recevront tes changements à la prochaine occasion, par toi ou par un autre membre.")
                .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if on {
                Text("Rien de Tor n'est gardé sur ce Mac : la clé de l'adresse est dans le coffre, le reste est effacé à la fermeture.")
                    .font(.system(size: 11)).foregroundColor(HushTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func color(_ state: String?) -> Color {
        switch state {
        case "online": HushTheme.green
        case "starting": HushTheme.amber
        case "failed": HushTheme.red
        default: HushTheme.muted
        }
    }

    private func label(_ s: TorInfo.Status?) -> String {
        switch s?.state {
        case "online": tr("En ligne")
        case "starting": tr("Connexion au réseau Tor…")
        case "failed": tr("Tor ne répond pas : \(s?.message ?? "")")
        default: NetworkWatch.shared.onWifi ? tr("Arrêtée") : tr("En pause : pas de Wi‑Fi")
        }
    }
}

/// Joining an investigation with an invitation.
struct JoinSheet: View {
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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rejoindre une enquête").font(.system(size: 17, weight: .semibold)).foregroundColor(HushTheme.text)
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
                }
            }
        }
        .padding(22)
        .frame(width: 460)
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

/// Where Tor sync stands, as a bar, with the button that turns it off (or back on) just below.
/// Sync starts by itself when a vault opens on Wi-Fi; turned off, Hush stays off Tor and
/// shares nothing until it is turned back on.
struct SyncBar: View {
    @EnvironmentObject var store: VaultStore
    @ObservedObject private var network = NetworkWatch.shared
    @State private var showRoute = false

    var body: some View {
        let phase = store.syncPhase
        VStack(alignment: .leading, spacing: 8) {
            // the bar itself opens the path Tor takes
            Button { showRoute.toggle() } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        OnionMark(size: 14, color: tint(phase))
                        Text(title(phase))
                            .font(.system(size: 12, weight: .semibold)).foregroundColor(HushTheme.text)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold)).foregroundColor(HushTheme.muted)
                    }
                    SyncTrack(phase: phase, tint: tint(phase))
                    Text(detail(phase))
                        .font(.system(size: 10.5)).foregroundColor(HushTheme.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Voir par où passe la connexion Tor")
            .popover(isPresented: $showRoute, arrowEdge: .trailing) {
                TorRouteView().environmentObject(store)
            }
            Button {
                store.setTor(phase == .off)
            } label: {
                Label(phase == .off ? "Activer Tor" : "Désactiver Tor",
                      systemImage: phase == .off ? "network" : "network.slash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(HushButtonStyle())
            .help(phase == .off
                  ? "Reprend la synchronisation par Tor avec les autres membres"
                  : "Coupe Tor et la synchronisation : plus rien n'est partagé avec les autres membres")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(white: 0.045)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HushTheme.line, lineWidth: 0.75))
        .animation(.easeOut(duration: 0.2), value: phase)
    }

    private func title(_ p: VaultStore.SyncPhase) -> String {
        switch p {
        case .off: tr("Tor désactivé")
        case .noWifi: tr("Hors ligne")
        case .connecting: tr("Connexion à Tor")
        case .syncing: tr("Synchronisation")
        case .upToDate: tr("Synchronisé")
        case .failed: tr("Tor ne répond pas")
        }
    }

    private func detail(_ p: VaultStore.SyncPhase) -> String {
        switch p {
        case .off: tr("Rien n'est partagé avec les autres membres.")
        case .noWifi: tr("En attente du Wi‑Fi pour synchroniser.")
        case .connecting: tr("Connexion au réseau Tor…")
        case .syncing: tr("Échange avec les autres membres…")
        case .upToDate(let d):
            if let d { tr("À jour, \(RelativeDateTimeFormatter().localizedString(for: d, relativeTo: Date())).") } else { tr("En ligne, en attente des autres membres.") }
        case .failed: tr("Nouvel essai dans une minute.")
        }
    }

    private func tint(_ p: VaultStore.SyncPhase) -> Color {
        switch p {
        case .off: HushTheme.muted
        case .noWifi: HushTheme.amber
        case .upToDate: HushTheme.green
        case .failed: HushTheme.red
        default: HushTheme.accent
        }
    }
}

/// The bar: full when up to date, empty when off, a sliding segment while it works.
private struct SyncTrack: View {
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

/// The path Tor takes: for each recent connection, the relays on our side, then the part only
/// the other member knows.
struct TorRouteView: View {
    @EnvironmentObject var store: VaultStore

    var body: some View {
        let routes = store.tor?.routes ?? []
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                OnionMark(size: 18, color: HushTheme.accent)
                Text("Le chemin par Tor").font(.system(size: 15, weight: .semibold)).foregroundColor(HushTheme.text)
            }
            if routes.isEmpty {
                Text(store.tor?.tor.state == "online"
                     ? "Aucune connexion pour l'instant. Le chemin apparaît à la première synchronisation avec un autre membre."
                     : "Tor n'est pas connecté.")
                    .font(.system(size: 12)).foregroundColor(HushTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(routes.enumerated()), id: \.offset) { _, r in route(r) }
                    }
                }
                .frame(maxHeight: 420)
            }
            Text("Chaque relais ne connaît que le précédent et le suivant. Ton côté s'arrête au point de rendez-vous ; l'autre membre y arrive par trois relais à lui, que personne ne voit. Tor change de chemin régulièrement.")
                .font(.system(size: 10.5)).foregroundColor(HushTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(width: 330)
        .background(HushTheme.window)
    }

    private func route(_ r: TorInfo.Route) -> some View {
        let who = r.peer.map { $0 == "invitation" ? tr("un membre (invitation)") : $0 } ?? tr("un membre")
        let when = RelativeDateTimeFormatter().localizedString(for: Date(timeIntervalSince1970: TimeInterval(r.at)), relativeTo: Date())
        let capitalized = who.prefix(1).uppercased() + who.dropFirst()
        return VStack(alignment: .leading, spacing: 0) {
            Text(r.outgoing ? "Vers \(who) · \(when)" : "\(capitalized) est venu · \(when)")
                .font(.system(size: 11, weight: .semibold)).foregroundColor(HushTheme.secondary)
                .padding(.bottom, 8)
            step(tr("Toi"), role: tr("ce Mac"), dot: HushTheme.text)
            ForEach(Array(r.hops.enumerated()), id: \.offset) { i, h in
                step("\(flag(h.country)) \(h.nickname)", role: role(i, of: r.hops.count, country: h.country), dot: HushTheme.accent)
            }
            step(tr("3 relais cachés"), role: tr("choisis par l'autre membre"), dot: HushTheme.muted, dashed: true)
            step(r.peer.flatMap { $0 == "invitation" ? nil : $0 } ?? tr("l'autre membre"), role: tr("son coffre .onion"), dot: HushTheme.green, last: true)
        }
    }

    private func step(_ title: String, role: String, dot: Color, dashed: Bool = false, last: Bool = false) -> some View {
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
                Text(title).font(.system(size: 12.5, weight: .medium)).foregroundColor(dashed ? HushTheme.secondary : HushTheme.text)
                Text(role).font(.system(size: 10.5)).foregroundColor(HushTheme.muted)
            }
            .padding(.bottom, last ? 0 : 10)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func role(_ i: Int, of n: Int, country: String?) -> String {
        let place = country.flatMap { appLocale.localizedString(forRegionCode: $0.uppercased()) }
        let kind = i == 0 ? tr("garde, l'entrée dans Tor") : (i == n - 1 ? tr("point de rendez-vous") : tr("relais"))
        return place.map { "\(kind) · \($0)" } ?? kind
    }

    /// The flag emoji of a two-letter country code.
    private func flag(_ code: String?) -> String {
        guard let code, code.count == 2 else { return "🌐" }
        return code.uppercased().unicodeScalars
            .compactMap { UnicodeScalar(127397 + $0.value) }
            .map { String($0) }.joined()
    }
}
