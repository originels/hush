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
        case "online": "En ligne"
        case "starting": "Connexion au réseau Tor…"
        case "failed": "Tor ne répond pas : \(s?.message ?? "")"
        default: "Arrêtée"
        }
    }
}

/// A one-time code that lets someone join an investigation.
struct InviteSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let inv: UUID
    @State private var code: String?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Inviter quelqu'un").font(.system(size: 17, weight: .semibold)).foregroundColor(HushTheme.text)
            if let code {
                Text(code)
                    .font(.system(size: 12, design: .monospaced)).foregroundColor(HushTheme.text)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
                Button(copied ? "Copiée" : "Copier l'invitation") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                }
                .buttonStyle(HushButtonStyle(primary: true))
                Text("Envoie-la par un canal sûr (Signal, en main propre). Elle marche une seule fois, pendant 2 jours. Garde Hush ouvert le temps que l'autre personne rejoigne : elle te verra ensuite dans les membres, et toi aussi.")
                    .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Connexion au réseau Tor…").font(.system(size: 12.5)).foregroundColor(HushTheme.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Fermer") { dismiss() }.buttonStyle(HushButtonStyle()).keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(HushTheme.window)
        .task {
            code = await store.invite(inv)
            if code == nil { dismiss() }
        }
    }
}

/// Joining an investigation with an invitation.
struct JoinSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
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
                    .disabled(working)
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
                    Button("Rejoindre") { go() }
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
                if let r = try await store.join(code) {
                    result = r
                } else {
                    failure = "L'autre coffre n'a rien envoyé."
                }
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
