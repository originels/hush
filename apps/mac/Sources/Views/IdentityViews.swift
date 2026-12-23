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
                HStack(spacing: 14) {
                    ProfilePhotoButton(size: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Pseudo.text(id.handle).textSelection(.enabled)
                            .font(.system(size: 14, weight: .semibold)).foregroundColor(HushTheme.text)
                        Text(id.fingerprintLong)
                            .font(.system(size: 11, design: .monospaced)).foregroundColor(HushTheme.secondary)
                            .textSelection(.enabled)
                    }
                }
                HStack(spacing: 8) {
                    Button(store.photo == nil ? tr("Choisir une photo") : tr("Changer la photo")) { store.choosePhoto() }
                        .buttonStyle(HushButtonStyle())
                    if store.photo != nil {
                        Button(tr("Retirer la photo")) { store.setPhoto(nil) }.buttonStyle(HushButtonStyle())
                    }
                }
                Text("Ta photo reste dans ce coffre : les autres membres ne la voient pas.")
                    .font(.system(size: 11)).foregroundColor(HushTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Les 4 caractères après # viennent de ta clé secrète, créée sur ce Mac et gardée dans ce coffre : personne ne peut prendre les tiens en copiant ton pseudo. Dans chaque enquête, tu as une autre clé, donc 4 autres caractères : on ne peut pas relier tes enquêtes entre elles.")
                    .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    HushField(placeholder: "Ton pseudo", text: $name)
                        .onSubmit(save)
                    Text(verbatim: "#" + id.fingerprint)
                        .font(.system(size: 13, weight: .medium, design: .monospaced)).foregroundColor(HushTheme.muted)
                    Button("Changer le pseudo", action: save)
                        .buttonStyle(HushButtonStyle())
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || name == id.name)
                }
                Text("Changer de pseudo garde la même clé : les 4 caractères ne changent pas et tes anciennes versions restent à toi.")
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
