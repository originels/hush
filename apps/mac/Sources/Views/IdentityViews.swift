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
