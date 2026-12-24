import AppKit
import SwiftUI

// The account (docs/SYNC.md §1 bis): who one is, in every vault. It lives on this Mac, apart from
// the files.

/// First thing Hush asks, before any file: one's name.
struct AccountStart: View {
    @EnvironmentObject var store: VaultStore
    @State private var name = ""

    var body: some View {
        VStack(spacing: 20) {
            HushLogo(size: 64)
            VStack(spacing: 6) {
                Text("Créer mon compte")
                    .font(.system(size: 22, weight: .bold)).foregroundColor(HushTheme.text)
                Text("Ton compte reste sur ce Mac, à part de tes fichiers. Ni e-mail, ni mot de passe, ni serveur.")
                    .font(.system(size: 12.5)).foregroundColor(HushTheme.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                HushField(placeholder: "Ton pseudo", text: $name).onSubmit(create)
                Button("Créer", action: create)
                    .buttonStyle(HushButtonStyle(primary: true))
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .frame(width: 420)
        .onAppear { name = store.author }
    }

    private func create() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        store.createAccount(name)
    }
}

/// « Réglages », in a sheet: who one is, the open vault, and the app.
struct SettingsPage: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Réglages").font(.system(size: 19, weight: .bold)).foregroundColor(HushTheme.text)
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
            .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 14)
            Rectangle().fill(HushTheme.line).frame(height: 1)
            PanelScroll(max: 604) {
                VStack(alignment: .leading, spacing: 22) {
                    AccountIdentity()
                    if let m = store.meta {
                        SettingsGroup(title: "Ce coffre") {
                            VaultNameRow()
                            PanelLine()
                            VaultLockRow(meta: m)
                            PanelLine()
                            BackupRow(name: m.name)
                            PanelLine()
                            TorRow()
                        }
                    }
                    SettingsGroup(title: "L'app") {
                        SettingsRow(symbol: "globe", title: Text("Langue"), detail: Text("Hush suit la langue du Mac, sauf si tu en choisis une ici.")) {
                            LanguageButton()
                        } more: {}
                        PanelLine()
                        SidebarSettingsRow()
                    }
                }
                .padding(22)
            }
        }
        .frame(width: 600)
        .background(HushTheme.window)
    }
}

private struct SettingsGroup<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HushLabel(title)
            VStack(alignment: .leading, spacing: 0) { content() }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.75))
        }
    }
}

/// The open vault's name and place.
private struct VaultNameRow: View {
    @EnvironmentObject var store: VaultStore
    @State private var name = ""
    @State private var renaming = false
    @FocusState private var writing: Bool

    var body: some View {
        SettingsRow(symbol: "shippingbox", title: Text(verbatim: store.meta?.name ?? ""),
                    detail: Text(verbatim: store.handle?.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") ?? "")) {
            Button(renaming ? tr("Annuler") : tr("Renommer…")) {
                name = store.meta?.name ?? ""
                withAnimation(HushMotion.snap) { renaming.toggle() }
            }
            .buttonStyle(HushButtonStyle())
        } more: {
            if renaming {
                HStack(spacing: 8) {
                    HushField(placeholder: "Nom du coffre", text: $name)
                        .focused($writing).onSubmit(save).onAppear { writing = true }
                    Button("Enregistrer", action: save).buttonStyle(HushButtonStyle(primary: true)).disabled(typed.isEmpty)
                }
            }
        }
    }

    private var typed: String { name.trimmingCharacters(in: .whitespaces) }

    private func save() {
        guard !typed.isEmpty else { return }
        if typed != store.meta?.name { store.rename(typed) }
        withAnimation(HushMotion.snap) { renaming = false }
    }
}

/// Whether the vault is encrypted, and its password.
private struct VaultLockRow: View {
    @EnvironmentObject var store: VaultStore
    let meta: VaultMeta
    @State private var changing = false
    @State private var password = ""
    @State private var again = ""
    @State private var done = false

    var body: some View {
        let h = meta.header
        SettingsRow(symbol: meta.encrypted ? "lock" : "lock.open", title: Text(meta.encrypted ? "Chiffré" : "Non chiffré"),
                    detail: Text(meta.encrypted
                        ? "XChaCha20-Poly1305 · Argon2id \(h.kdfMemKib / 1024) Mio, \(h.kdfPasses) passes · fichier clé : \(h.keyfile ? tr("oui") : tr("non"))"
                        : "Le coffre est compressé et versionné, mais toute personne qui a le fichier peut le lire."),
                    state: done ? (Text("Mot de passe changé. L'ancien fichier est gardé à côté en .hush.bak."), HushTheme.green) : nil) {
            if meta.encrypted {
                Button(changing ? tr("Annuler") : tr("Changer le mot de passe…")) {
                    clear()
                    done = false
                    withAnimation(HushMotion.snap) { changing.toggle() }
                }
                .buttonStyle(HushButtonStyle())
            }
        } more: {
            if changing {
                VStack(alignment: .leading, spacing: 8) {
                    HushField(placeholder: "Nouveau mot de passe", text: $password, secure: true)
                    HushField(placeholder: "Encore une fois", text: $again, secure: true)
                    if !password.isEmpty, let s = HushCore.strength(password) { StrengthBar(strength: s) }
                    Button("Changer") {
                        guard store.changePassword(password) else { return }
                        clear()
                        withAnimation(HushMotion.snap) { (changing, done) = (false, true) }
                    }
                    .buttonStyle(HushButtonStyle(primary: true))
                    .disabled(password != again || !(HushCore.strength(password)?.acceptable ?? false))
                }
            }
        }
        .onDisappear(perform: clear)
    }

    private func clear() { (password, again) = ("", "") }
}

/// Every project of the vault in one file.
private struct BackupRow: View {
    @EnvironmentObject var store: VaultStore
    let name: String
    @State private var backingUp = false

    var body: some View {
        SettingsRow(symbol: "externaldrive", title: Text("Sauvegarde"), detail: Text("Tous les projets du coffre dans un fichier, avec ta place dans chacun.")) {
            Button("Sauvegarder…") { backingUp = true }
                .buttonStyle(HushButtonStyle()).disabled(store.investigations.isEmpty)
        } more: {}
        .sheet(isPresented: $backingUp) { BackupSheet(first: Set(store.investigations.map(\.uuid))).environmentObject(store) }
    }
}

/// Tor sync on or off, and where it stands.
private struct TorRow: View {
    @EnvironmentObject var store: VaultStore

    var body: some View {
        let on = store.tor?.enabled ?? false
        SettingsRow(symbol: nil, title: Text("Synchronisation par Tor"), detail: Text("Entre les membres de tes projets, de Mac à Mac et sans serveur."),
                    state: on ? (Text(verbatim: label(store.tor?.tor)), color(store.tor?.tor.state)) : nil) {
            Toggle("Synchronisation par Tor", isOn: Binding(get: { on }, set: { store.setTor($0) }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
        } more: {}
    }

    private func color(_ state: String?) -> Color {
        switch state {
        case "online": HushTheme.accent
        case "starting": SyncLabel.tint(.connecting)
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

/// Which edge the sidebar stands on, and whether it stays open.
private struct SidebarSettingsRow: View {
    private let place = SidebarPlace()

    var body: some View {
        SettingsRow(symbol: "sidebar.left", title: Text("Barre latérale"), detail: Text("Repliée, elle ne montre que ses icônes et s'ouvre quand la souris passe dessus.")) {
            VStack(alignment: .trailing, spacing: 10) {
                Picker("", selection: place.$side.animation(HushMotion.slide)) {
                    ForEach(SidebarSide.allCases, id: \.self) { Text(verbatim: $0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                Toggle("Garder la barre dépliée", isOn: place.$pinned.animation(HushMotion.slide))
                    .toggleStyle(.switch).controlSize(.small)
                    .font(.system(size: 12)).foregroundColor(HushTheme.text)
            }
        } more: {}
    }
}

/// A line of the settings: what it is, its button, and under them what the button opens.
private struct SettingsRow<Action: View, More: View>: View {
    /// nil: Tor's onion.
    let symbol: String?
    let title: Text
    let detail: Text
    /// Where it stands.
    var state: (text: Text, color: Color)?
    @ViewBuilder let action: () -> Action
    @ViewBuilder let more: () -> More

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Group {
                    if let symbol {
                        Image(systemName: symbol).font(.system(size: 15)).foregroundColor(HushTheme.secondary)
                    } else {
                        OnionMark(size: 19, color: state?.color ?? HushTheme.secondary)
                    }
                }
                .frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    title.font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
                    detail.font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let state {
                        state.text.font(.system(size: 11.5, weight: .medium)).foregroundColor(state.color)
                    }
                }
                Spacer(minLength: 8)
                action().fixedSize()
            }
            more()
        }
        .padding(16)
    }
}

/// Your photo, your name and what shows it is you.
private struct AccountIdentity: View {
    @EnvironmentObject var store: VaultStore
    @State private var name = ""
    @State private var explained = false
    @State private var renaming = false
    @FocusState private var writing: Bool

    var body: some View {
        if let id = store.identity {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 18) {
                    ProfilePhotoButton(size: 76)
                    VStack(alignment: .leading, spacing: 9) {
                        if renaming {
                            HStack(spacing: 8) {
                                HushField(placeholder: "Ton pseudo", text: $name)
                                    .focused($writing)
                                    .onSubmit(save)
                                    .onAppear { writing = true }
                                    .frame(maxWidth: 170)
                                Text(verbatim: "#" + id.fingerprint)
                                    .font(.system(size: 13, weight: .medium, design: .monospaced)).foregroundColor(HushTheme.muted)
                                Button("Enregistrer", action: save).buttonStyle(HushButtonStyle(primary: true)).disabled(typed.isEmpty)
                                Button("Annuler") {
                                    name = id.name
                                    renaming = false
                                }
                                .buttonStyle(HushButtonStyle())
                            }
                        } else {
                            HStack(spacing: 4) {
                                Pseudo.text(id.handle).textSelection(.enabled)
                                    .font(.system(size: 18, weight: .semibold)).foregroundColor(HushTheme.text).lineLimit(1)
                                Button { renaming = true } label: {
                                    Image(systemName: "pencil").font(.system(size: 13)).foregroundColor(HushTheme.muted)
                                        .frame(width: 26, height: 26).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Changer le pseudo").accessibilityLabel(tr("Changer le pseudo"))
                            }
                            .frame(height: 30)
                        }
                        HStack(spacing: 6) {
                            Text(verbatim: id.fingerprintLong)
                                .font(.system(size: 11, design: .monospaced)).foregroundColor(HushTheme.secondary)
                                .textSelection(.enabled)
                            Button { withAnimation(HushMotion.snap) { explained.toggle() } } label: {
                                Image(systemName: explained ? "info.circle.fill" : "info.circle")
                                    .font(.system(size: 12)).foregroundColor(explained ? HushTheme.accent : HushTheme.muted)
                                    .frame(width: 20, height: 20).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("À quoi servent ces caractères ?").accessibilityLabel(tr("À quoi servent ces caractères ?"))
                        }
                        HStack(spacing: 14) {
                            word(store.photo == nil ? tr("Choisir une photo") : tr("Changer la photo")) { store.choosePhoto() }
                            if store.photo != nil { word(tr("Retirer la photo")) { store.setPhoto(nil) } }
                        }
                        .help("Ta photo reste sur ce Mac : les autres membres ne la voient pas.")
                    }
                }
                if explained {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Les 4 caractères après # viennent de ta clé secrète : personne ne peut prendre les tiens en copiant ton pseudo. Dans chaque projet, tu as une autre clé, donc 4 autres caractères : on ne peut pas relier tes projets entre eux.")
                        Text("Changer de pseudo garde la même clé : les 4 caractères ne changent pas et tes anciennes versions restent à toi.")
                        Text("Ta photo reste sur ce Mac : les autres membres ne la voient pas.")
                    }
                    .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
                }
            }
            .onAppear { name = id.name }
            .onChange(of: id.name) { _, n in name = n }
        }
    }

    private var typed: String { name.trimmingCharacters(in: .whitespaces) }

    private func word(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title).font(.system(size: 11.5, weight: .medium)).foregroundColor(HushTheme.accent).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func save() {
        guard !typed.isEmpty else { return }
        if typed != store.identity?.name { store.setIdentityName(typed) }
        renaming = false
    }
}
