import SwiftUI

// Who wrote what (docs/SYNC.md §1): this vault's identity, the members of an investigation,
// and whether each version's signature checks out.

/// A small mark after the author of a version.
struct TrustBadge: View {
    let trust: Trust

    var body: some View {
        switch trust {
        case .verified:
            Label("signée", systemImage: "checkmark.seal.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(HushTheme.green)
                .help("Signature vérifiée : cette version n'a pas changé depuis que son auteur l'a écrite.")
        case .unsigned:
            Text("non signée")
                .font(.system(size: 10))
                .foregroundColor(HushTheme.muted)
                .help("Écrite avant que Hush signe les versions.")
        case .invalid:
            Label("signature invalide", systemImage: "xmark.seal.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(HushTheme.red)
                .help("Cette version a été modifiée après avoir été signée, ou la signature n'est pas celle de son auteur.")
        }
    }
}

/// Settings: your name and the key that signs your versions.
struct IdentityCard: View {
    @EnvironmentObject var store: VaultStore
    @State private var name = ""

    var body: some View {
        HushCard(padding: 16) {
            HushLabel("Ton identité")
            if let id = store.identity {
                HStack(spacing: 8) {
                    Image(systemName: "person.crop.circle.badge.checkmark")
                        .font(.system(size: 20)).foregroundColor(HushTheme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(id.name) · \(id.fingerprint)")
                            .font(.system(size: 14, weight: .semibold)).foregroundColor(HushTheme.text)
                        Text(id.fingerprintLong)
                            .font(.system(size: 11, design: .monospaced)).foregroundColor(HushTheme.secondary)
                            .textSelection(.enabled)
                    }
                }
                Text("Chaque version que tu écris est signée avec une clé créée sur ce Mac et gardée dans le coffre. Les autres membres voient ton nom suivi de ces 4 caractères ; pour être sûrs que c'est toi, comparez l'empreinte complète de vive voix.")
                    .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    HushField(placeholder: "Ton nom", text: $name)
                        .onSubmit(save)
                    Button("Changer le nom", action: save)
                        .buttonStyle(HushButtonStyle())
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || name == id.name)
                }
                Text("Changer de nom garde la même clé : tes anciennes versions restent à toi.")
                    .font(.system(size: 11)).foregroundColor(HushTheme.muted)
                if store.meta?.encrypted == false {
                    Text("Ce coffre n'est pas chiffré : quelqu'un qui copie le fichier pourrait aussi copier ta clé et signer à ta place.")
                        .font(.system(size: 11)).foregroundColor(HushTheme.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onAppear { name = store.identity?.name ?? "" }
        .onChange(of: store.identity?.name) { _, n in name = n ?? "" }
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n != store.identity?.name else { return }
        store.setIdentityName(n)
    }
}

/// Everyone who has written in the open investigation.
struct MembersPage: View {
    @EnvironmentObject var store: VaultStore
    @State private var inviting: UUID?

    var body: some View {
        let members = store.current?.tree.members ?? []
        PageFrame(title: "Membres", subtitle: subtitle(members.count), trailing: {
            HStack(spacing: 6) {
                Button {
                    Task { await store.sync(store.current?.tree.uuid) }
                } label: {
                    if store.syncing {
                        HStack(spacing: 5) { ProgressView().controlSize(.mini); Text("Synchronisation…") }
                    } else {
                        Label("Synchroniser", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .buttonStyle(HushButtonStyle())
                .disabled(store.syncing || store.tor?.enabled != true)
                .help(store.tor?.enabled == true ? "Récupère les changements des membres joignables par Tor, et leur donne les tiens" : "Active la synchronisation par Tor dans les réglages du coffre")
                Button {
                    if store.tor?.enabled != true { store.setTor(true) }
                    inviting = store.current?.tree.uuid
                } label: {
                    Label("Inviter…", systemImage: "person.badge.plus")
                }
                .buttonStyle(HushButtonStyle(primary: true))
                .help("Crée une invitation à usage unique pour cette enquête")
            }
        }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if members.isEmpty {
                        EmptyState(title: "Personne pour l'instant",
                                   detail: "Les membres apparaissent dès qu'ils écrivent dans l'enquête.",
                                   symbol: "person.2")
                            .frame(height: 220)
                    }
                    ForEach(members) { m in row(m) }
                    Text("On devient membre avec une invitation, ou en écrivant dans l'enquête après l'avoir reçue par un partage. Chaque version est signée par la clé de son auteur : l'historique montre « signée » quand la signature est vérifiée. Les membres marqués Tor se synchronisent directement ; si l'un est hors ligne, ses changements arrivent plus tard, par lui ou par un autre membre.")
                        .font(.system(size: 11.5)).foregroundColor(HushTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                }
            }
        }
        .sheet(item: $inviting) { InviteSheet(inv: $0) }
    }

    private func subtitle(_ n: Int) -> String {
        n == 0 ? "Qui travaille sur cette enquête" : "\(n) membre\(n > 1 ? "s" : "") dans cette enquête"
    }

    private func row(_ m: Member) -> some View {
        let you = m.key == store.identity?.key
        return HStack(spacing: 12) {
            ZStack {
                Circle().fill((you ? HushTheme.accent : HushTheme.amber).opacity(0.16))
                Text(String(m.name.prefix(1)).uppercased())
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(you ? HushTheme.accent : HushTheme.amber)
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("\(m.name) · \(Fingerprint.short(m.key))")
                        .font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
                    if m.onion != nil {
                        Label("Tor", systemImage: "network")
                            .font(.system(size: 10, weight: .semibold)).foregroundColor(HushTheme.accent)
                            .help("Joignable par Tor : \(m.onion ?? "")")
                    }
                    if you {
                        Text("toi").font(.system(size: 10, weight: .semibold)).foregroundColor(HushTheme.onPrimary)
                            .padding(.horizontal, 6).frame(height: 16).background(Capsule().fill(HushTheme.text))
                    }
                }
                Text(Fingerprint.long(m.key))
                    .font(.system(size: 10.5, design: .monospaced)).foregroundColor(HushTheme.secondary)
                    .textSelection(.enabled)
            }
            Spacer()
            Text("depuis le \(m.since.formatted(date: .abbreviated, time: .omitted))")
                .font(.system(size: 11)).foregroundColor(HushTheme.muted)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
    }
}
