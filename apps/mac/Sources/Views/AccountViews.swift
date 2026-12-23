import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The account (docs/SYNC.md §1 bis): who one is, in every vault. It lives on this Mac, apart from
// the files, and its recovery key computes it again on another device.

/// First thing Hush asks, before any file: a new account, or the one from another device.
struct AccountStart: View {
    @EnvironmentObject var store: VaultStore
    @State private var restoring = false
    @State private var name = ""

    var body: some View {
        VStack(spacing: 20) {
            HushLogo(size: 64)
            VStack(spacing: 6) {
                Text(restoring ? "Récupérer mon compte" : "Créer mon compte")
                    .font(.system(size: 22, weight: .bold)).foregroundColor(HushTheme.text)
                Text(restoring
                    ? "Entre ta clé de récupération : Hush recalcule ton compte sur ce Mac, sans fichier ni serveur."
                    : "Ton compte reste sur ce Mac, à part de tes fichiers. Ni e-mail, ni mot de passe, ni serveur.")
                    .font(.system(size: 12.5)).foregroundColor(HushTheme.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            if restoring {
                RestoreAccountForm()
            } else {
                HStack(spacing: 8) {
                    HushField(placeholder: "Ton pseudo", text: $name).onSubmit(create)
                    Button("Créer", action: create)
                        .buttonStyle(HushButtonStyle(primary: true))
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Button(restoring ? tr("Créer un nouveau compte") : tr("J'ai déjà un compte")) { restoring.toggle() }
                .buttonStyle(HushButtonStyle())
        }
        .frame(width: 420)
        .onAppear { name = store.author }
    }

    private func create() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        store.createAccount(name)
    }
}

/// Where the recovery key is typed, with the backup file if there is one.
struct RestoreAccountForm: View {
    @EnvironmentObject var store: VaultStore
    @State private var key = ""
    @State private var backup: URL?
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HushField(placeholder: "HUSHKEY-…", text: $key).onSubmit(restore)
            HStack(spacing: 8) {
                Button(action: pick) {
                    Label { Text(verbatim: backup?.lastPathComponent ?? tr("Ajouter ma sauvegarde…")).lineLimit(1).truncationMode(.middle) }
                        icon: { Image(systemName: backup == nil ? "plus" : "doc.badge.checkmark") }
                }
                .buttonStyle(HushButtonStyle())
                Spacer(minLength: 0)
                Button("Récupérer mon compte", action: restore)
                    .buttonStyle(HushButtonStyle(primary: true))
                    .disabled(empty)
            }
            Text("La sauvegarde n'est utile que si tu en as fait une : elle ramène ta photo et les clés de tes anciennes enquêtes.")
                .font(.system(size: 11)).foregroundColor(HushTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let failure {
                Text(verbatim: failure).font(.system(size: 11.5)).foregroundColor(HushTheme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var empty: Bool { key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func pick() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.hushAccount]
        p.allowsMultipleSelection = false
        if p.runModal() == .OK { backup = p.url }
    }

    private func restore() {
        guard !empty else { return }
        failure = store.restoreAccount(key, backup: backup)
        if failure == nil { key = "" }
    }
}

extension UTType {
    static let hushAccount = UTType(filenameExtension: "hushcompte") ?? .data
}

/// « Mon compte », in a sheet: nothing here is in a vault.
struct AccountPage: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @State private var switching = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Mon compte").font(.system(size: 19, weight: .bold)).foregroundColor(HushTheme.text)
                    Text("Le même pour tous tes coffres. Il reste sur ce Mac : il n'est dans aucun fichier .hush.")
                        .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold)).foregroundColor(HushTheme.secondary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.white.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Fermer (Échap)")
            }
            .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 14)
            Rectangle().fill(HushTheme.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    IdentityCard()
                    AccountKeyCard()
                    AccountBackupCard()
                    HushCard(padding: 16) {
                        HushLabel("Un autre compte")
                        Text("Récupère un autre compte sur ce Mac. Celui-ci y reste gardé : sa clé de récupération le ramène.")
                            .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if switching {
                            RestoreAccountForm()
                        } else {
                            Button("Récupérer un autre compte") { switching = true }.buttonStyle(HushButtonStyle())
                        }
                    }
                }
                .padding(22)
            }
        }
        .frame(width: 640, height: 660)
        .background(HushTheme.window)
    }
}

/// Your name, your photo and what shows it is you.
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
                Text("Ta photo reste sur ce Mac : les autres membres ne la voient pas.")
                    .font(.system(size: 11)).foregroundColor(HushTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Les 4 caractères après # viennent de ta clé secrète : personne ne peut prendre les tiens en copiant ton pseudo. Dans chaque enquête, tu as une autre clé, donc 4 autres caractères : on ne peut pas relier tes enquêtes entre elles.")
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

/// The recovery key of the account.
struct AccountKeyCard: View {
    @EnvironmentObject var store: VaultStore
    @State private var key: String?
    @State private var copied = false

    var body: some View {
        HushCard(padding: 16) {
            HushLabel("Clé de récupération")
            Text("C'est ton compte, écrit en lettres. Sur un autre appareil, entre cette clé : Hush recalcule le même compte. Tes enquêtes, elles, sont dans tes fichiers .hush : gardes-en une copie.")
                .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let key {
                Text(verbatim: key)
                    .font(.system(size: 12.5, weight: .medium, design: .monospaced)).foregroundColor(HushTheme.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.05)))
                Text("Garde-la hors de ce Mac et ne la donne à personne : avec elle, on devient toi. Sans elle, un Mac perdu est un compte perdu.")
                    .font(.system(size: 11)).foregroundColor(HushTheme.amber)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(copied ? tr("Copiée") : tr("Copier")) { copy(key) }.buttonStyle(HushButtonStyle())
                    if store.account?.keyNoted == false {
                        Button("Je l'ai gardée") {
                            store.noteAccountKey()
                            self.key = nil
                        }
                        .buttonStyle(HushButtonStyle(primary: true))
                    } else {
                        Button("Cacher") { self.key = nil }.buttonStyle(HushButtonStyle())
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Button("Afficher la clé") {
                        copied = false
                        key = store.accountKey()
                    }
                    .buttonStyle(HushButtonStyle(primary: store.account?.keyNoted == false))
                    if store.account?.keyNoted == false {
                        Text("Tu ne l'as pas encore gardée.").font(.system(size: 11.5)).foregroundColor(HushTheme.amber)
                    }
                }
            }
        }
        .onDisappear { key = nil }
    }

    private func copy(_ key: String) {
        let item = NSPasteboardItem()
        item.setString(key, forType: .string)
        // clipboard histories leave it out
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
        copied = true
    }
}

/// A file with what the recovery key does not compute.
struct AccountBackupCard: View {
    @EnvironmentObject var store: VaultStore

    var body: some View {
        let needed = store.account?.needsBackup == true
        let saved = store.account?.saved == true
        HushCard(padding: 16) {
            HushLabel("Sauvegarde du compte")
            Text(needed
                ? "Tes anciennes enquêtes ont des clés que ta clé de récupération ne recalcule pas. Cette sauvegarde les garde, avec ta photo et tes liens d'invitation. Seule ta clé de récupération l'ouvre."
                : "Ta clé de récupération suffit pour tes clés. Cette sauvegarde ajoute ta photo et tes liens d'invitation. Seule ta clé de récupération l'ouvre.")
                .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Sauvegarder mon compte…", action: save)
                    .buttonStyle(HushButtonStyle(primary: needed && !saved))
                if needed {
                    Text(saved ? "Sauvegarde faite." : "Pas encore sauvegardé.")
                        .font(.system(size: 11.5)).foregroundColor(saved ? HushTheme.green : HushTheme.amber)
                }
            }
        }
    }

    private func save() {
        let p = NSSavePanel()
        p.nameFieldStringValue = tr("Mon compte.hushcompte")
        p.allowedContentTypes = [.hushAccount]
        if p.runModal() == .OK, let u = p.url { store.saveAccountBackup(u) }
    }
}
