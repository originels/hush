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

/// The settings, drawn again on the same section when the language changes.
struct SettingsSheet: View {
    @ObservedObject private var language = LanguageSwitch.shared
    @State private var chosen: SettingsPage.Section?

    var body: some View {
        SettingsPage(chosen: $chosen).id(language.code)
            .environment(\.locale, Shown.now.formats)
            .environment(\.layoutDirection, appLayoutDirection)
    }
}

/// « Réglages », in a sheet: its sections on the left, the chosen one on the right.
struct SettingsPage: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    /// nil until one is chosen: the open project first, else the account.
    @Binding var chosen: Section?

    enum Section: CaseIterable {
        case project, account, vault, app

        var title: LocalizedStringKey {
            switch self {
            case .project: "Ce projet"
            case .account: "Mon compte"
            case .vault: "Ce coffre"
            case .app: "L'app"
            }
        }

        var detail: LocalizedStringKey {
            switch self {
            case .project: "Son nom, son partage et sa suppression."
            case .account: "Le même dans tous tes coffres, gardé sur ce Mac."
            case .vault: "Son fichier, sa protection et sa synchronisation."
            case .app: "La langue, l'affichage et les mises à jour de Hush."
            }
        }

        var symbol: String {
            switch self {
            case .project: "point.3.connected.trianglepath.dotted"
            case .account: "person.crop.circle"
            case .vault: "shippingbox"
            case .app: "macwindow"
            }
        }
    }

    private var available: [Section] {
        Section.allCases.filter {
            switch $0 {
            // nothing open: nothing to set in it
            case .project: store.currentInvestigation != nil
            case .vault: store.meta != nil
            default: true
            }
        }
    }

    private var section: Section { chosen.flatMap { available.contains($0) ? $0 : nil } ?? available[0] }

    var body: some View {
        HStack(spacing: 0) {
            sections
            Rectangle().fill(HushTheme.line).frame(width: 1)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(section.title).font(.system(size: 20, weight: .bold)).tracking(-0.3).foregroundColor(HushTheme.text)
                        Text(section.detail).font(.system(size: 12.5)).foregroundColor(HushTheme.secondary)
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold)).foregroundColor(HushTheme.secondary)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.white.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Fermer (Échap)").accessibilityLabel(Text("Fermer (Échap)"))
                }
                .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 20)
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) { content }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 28).padding(.bottom, 28)
                }
                .id(section)
            }
        }
        .frame(width: 860, height: 580)
        .background(HushTheme.window)
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Réglages").font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.secondary)
                .padding(.horizontal, 11).padding(.bottom, 12)
            ForEach(available, id: \.self) { s in
                SectionButton(section: s, selected: s == section) { chosen = s }
            }
            Spacer()
            Text(verbatim: "Hush " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""))
                .font(.system(size: 11)).foregroundColor(HushTheme.muted)
                .padding(.horizontal, 11)
        }
        .padding(.horizontal, 14).padding(.top, 28).padding(.bottom, 20)
        .frame(width: 210, alignment: .leading)
        .background(Color.white.opacity(0.025))
    }

    @ViewBuilder private var content: some View {
        switch section {
        case .project:
            if let tree = store.current?.tree { ProjectSettings(id: tree.uuid, title: tree.title) }
        case .account:
            AccountIdentity()
        case .vault:
            if let m = store.meta {
                SettingsGroup(title: "Fichier") {
                    VaultNameRow()
                    PanelLine()
                    VaultLockRow(meta: m)
                    PanelLine()
                    BackupRow(name: m.name)
                }
                SettingsGroup(title: "Synchronisation") { TorRow() }
            }
        case .app:
            SettingsGroup(title: "Affichage") {
                SettingsRow(symbol: "globe", title: Text("Langue"), detail: Text("Hush suit la langue du Mac, sauf si tu en choisis une ici.")) {
                    LanguageButton()
                } more: {}
                PanelLine()
                SidebarSettingsRow()
            }
            StreetSettings()
            UpdateSettings()
        }
    }
}

/// The open project: its name, its copies in a file, and taking it out of the vault.
private struct ProjectSettings: View {
    @EnvironmentObject var store: VaultStore
    let id: UUID
    let title: String
    @State private var sheet: ProjectSheet?

    var body: some View {
        SettingsGroup(title: "Nom") { ProjectNameRow(id: id, title: title).id(id) }
        SettingsGroup(title: "Partage et sauvegarde") {
            SettingsRow(symbol: "square.and.arrow.up", title: Text("Partager"), detail: Text("Une copie du projet dans un fichier, à donner à quelqu'un.")) {
                Button("Partager…") { sheet = .share(id) }.buttonStyle(HushButtonStyle())
            } more: {}
            PanelLine()
            SettingsRow(symbol: "externaldrive", title: Text("Sauvegarde"), detail: Text("Le projet dans un fichier, avec ta place dedans.")) {
                Button("Sauvegarder…") { sheet = .backUp(id) }.buttonStyle(HushButtonStyle())
            } more: {}
            if let c = store.copies.first(where: { $0.investigation == id }), c.into != nil {
                PanelLine()
                SettingsRow(symbol: "arrow.triangle.merge", title: Text("Fusionner dans l'original"), detail: Text("Ce projet est une copie : ses changements peuvent rejoindre l'original.")) {
                    Button("Fusionner…") { sheet = .merge(c) }.buttonStyle(HushButtonStyle())
                } more: {}
            }
        }
        SettingsGroup(title: "Suppression") {
            SettingsRow(symbol: "trash", title: Text("Supprimer le projet"), detail: Text("Il disparaît de ce coffre. Les autres membres gardent leur copie.")) {
                Button("Supprimer…") {
                    guard InvestigationActions.confirmDelete(title) else { return }
                    store.showSettings = false
                    store.deleteInvestigation(id)
                }
                .buttonStyle(HushButtonStyle(danger: true))
            } more: {}
        }
        .projectSheets($sheet, store)
    }
}

/// The open project's name, changed in place.
private struct ProjectNameRow: View {
    @EnvironmentObject var store: VaultStore
    let id: UUID
    let title: String
    @State private var name = ""
    @State private var renaming = false
    @FocusState private var writing: Bool

    var body: some View {
        SettingsRow(symbol: "pencil", title: Text(verbatim: title),
                    detail: Text("Le nouveau nom est gardé dans l'historique et arrive chez les autres membres à la prochaine synchro.")) {
            Button(renaming ? tr("Annuler") : tr("Renommer…")) {
                name = title
                withAnimation(HushMotion.snap) { renaming.toggle() }
            }
            .buttonStyle(HushButtonStyle())
        } more: {
            if renaming {
                HStack(spacing: 8) {
                    HushField(placeholder: "Titre du projet", text: $name)
                        .focused($writing).onSubmit(save).onAppear { writing = true }
                    Button("Enregistrer", action: save).buttonStyle(HushButtonStyle(primary: true)).disabled(typed.isEmpty)
                }
            }
        }
    }

    private var typed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard !typed.isEmpty else { return }
        if typed != title { store.renameInvestigation(id, to: typed) }
        withAnimation(HushMotion.snap) { renaming = false }
    }
}

private struct SectionButton: View {
    let section: SettingsPage.Section
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: section.symbol).font(.system(size: 14)).frame(width: 20)
                Text(section.title).font(.system(size: 13, weight: selected ? .semibold : .medium)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundColor(selected ? HushTheme.text : HushTheme.sidebarIdle)
            .padding(.horizontal, 11).frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(selected ? 0.1 : hover ? 0.05 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The streets of the page of places.
private struct StreetSettings: View {
    @ObservedObject private var streets = Streets.shared

    var body: some View {
        if streets.possible {
            SettingsGroup(title: "Cartographie") {
                SettingsRow(symbol: "mappin.and.ellipse", title: Text("Afficher les rues"),
                            detail: Text("Elles viennent du GitHub de Hush, par petits morceaux quand tu zoomes, et rien n'est gardé sur ton ordinateur. GitHub voit ton adresse IP et peut deviner la zone que tu regardes.")) {
                    Toggle("Afficher les rues", isOn: Binding(get: { streets.said == true }, set: { streets.choose($0) })).toggleStyle(.switch).labelsHidden().controlSize(.small)
                } more: {}
            }
        }
    }
}

struct SettingsGroup<Content: View>: View {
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
    @State private var working = false
    @State private var done: LocalizedStringKey?

    private var ready: Bool { password == again && HushCore.strength(password)?.acceptable == true && !working }

    var body: some View {
        let h = meta.header
        SettingsRow(symbol: meta.encrypted ? "lock" : "lock.open", title: Text(meta.encrypted ? "Chiffré" : "Non chiffré"),
                    detail: Text(meta.encrypted
                        ? "XChaCha20-Poly1305 · Argon2id \(h.kdfMemKib / 1024) Mio, \(h.kdfPasses) passes · fichier clé : \(h.keyfile ? tr("oui") : tr("non"))"
                        : "Le coffre est compressé et versionné, mais toute personne qui a le fichier peut le lire."),
                    state: done.map { (Text($0), HushTheme.green) }) {
            Button(changing ? tr("Annuler") : meta.encrypted ? tr("Changer le mot de passe…") : tr("Ajouter un mot de passe…")) {
                clear()
                done = nil
                withAnimation(HushMotion.snap) { changing.toggle() }
            }
            .buttonStyle(HushButtonStyle())
            .disabled(working)
        } more: {
            if changing {
                VStack(alignment: .leading, spacing: 8) {
                    HushField(placeholder: meta.encrypted ? "Nouveau mot de passe" : "Une phrase de 6 mots ou plus", text: $password, secure: true)
                    HushField(placeholder: "Encore une fois", text: $again, secure: true)
                    if !password.isEmpty, let s = HushCore.strength(password) { StrengthBar(strength: s) }
                    if !again.isEmpty && again != password {
                        Text("Les deux mots de passe sont différents.").font(.system(size: 11)).foregroundColor(HushTheme.red)
                    }
                    if !meta.encrypted {
                        Text("Il n'existe aucun moyen de récupérer un mot de passe oublié. Garde aussi une sauvegarde de tes projets.")
                            .font(.system(size: 11)).foregroundColor(HushTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button(working ? tr("Enregistrement…") : meta.encrypted ? tr("Changer") : tr("Chiffrer le coffre"), action: save)
                        .buttonStyle(HushButtonStyle(primary: true))
                        .disabled(!ready)
                        .opacity(ready || working ? 1 : 0.5)
                }
            }
        }
        .onDisappear(perform: clear)
    }

    private func save() {
        let first = !meta.encrypted
        working = true
        Task {
            let ok = await store.changePassword(password)
            working = false
            guard ok else { return }
            clear()
            withAnimation(HushMotion.snap) {
                changing = false
                done = first
                    ? "Coffre chiffré. Les copies faites avant (sauvegarde de l'ordinateur, clé USB…) restent lisibles sans mot de passe."
                    : "Mot de passe changé. L'ancien fichier est gardé à côté en .hush.bak."
            }
        }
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
        case "online": HushTheme.text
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
struct SettingsRow<Action: View, More: View>: View {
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
    @State private var renaming = false
    @FocusState private var writing: Bool

    var body: some View {
        // in a project, the key its members see, as in the sidebar
        if let id = store.meHere ?? store.identity {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 22) {
                    ProfilePhotoButton(size: 96)
                    VStack(alignment: .leading, spacing: 9) {
                        if renaming {
                            HStack(spacing: 8) {
                                HushField(placeholder: "Ton pseudo", text: $name)
                                    .focused($writing)
                                    .onSubmit(save)
                                    .onAppear { writing = true }
                                    .frame(maxWidth: 200)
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
                                    .font(.system(size: 20, weight: .semibold)).foregroundColor(HushTheme.text).lineLimit(1)
                                Button { renaming = true } label: {
                                    Image(systemName: "pencil").font(.system(size: 13)).foregroundColor(HushTheme.muted)
                                        .frame(width: 26, height: 26).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Changer le pseudo").accessibilityLabel(tr("Changer le pseudo"))
                            }
                            .frame(height: 30)
                        }
                        Text(verbatim: id.fingerprintLong)
                            .font(.system(size: 11.5, design: .monospaced)).foregroundColor(HushTheme.secondary)
                            .textSelection(.enabled)
                        Group {
                            if store.meHere != nil, let title = store.current?.tree.title {
                                Text("Ta clé dans le projet « \(title) »")
                            } else {
                                Text("Ta clé de compte. Dans chaque projet, tu en as une autre.")
                            }
                        }
                        .font(.system(size: 11.5)).foregroundColor(HushTheme.muted).lineLimit(1)
                        HStack(spacing: 14) {
                            word(store.photo == nil ? tr("Choisir une photo") : tr("Changer la photo")) { store.choosePhoto() }
                            if store.photo != nil { word(tr("Retirer la photo")) { store.setPhoto(nil) } }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.75))
                SettingsGroup(title: "Visible par les membres") {
                    let shared = store.account?.photoShared ?? true
                    SettingsRow(symbol: "photo", title: Text("Partager ma photo"),
                                detail: Text("Les membres de tes projets la voient, et reçoivent la nouvelle quand tu la changes. Quelqu'un présent dans deux de tes projets peut te reconnaître.")) {
                        Toggle("Partager ma photo", isOn: Binding(get: { shared }, set: { store.sharePhoto($0) }))
                            .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    } more: {}
                }
                SettingsGroup(title: "Bon à savoir") {
                    fact("key", "Les 4 caractères après # viennent de ta clé secrète : personne ne peut prendre les tiens en copiant ton pseudo. Dans chaque projet, tu as une autre clé, donc 4 autres caractères : ils ne disent pas que c'est la même personne.")
                    PanelLine()
                    fact("pencil", "Changer de pseudo garde la même clé : les 4 caractères ne changent pas et tes anciennes versions restent à toi.")
                }
            }
            .onAppear { name = id.name }
            .onChange(of: id.name) { _, n in name = n }
        }
    }

    private var typed: String { name.trimmingCharacters(in: .whitespaces) }

    private func fact(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundColor(HushTheme.muted).frame(width: 24)
            Text(text).font(.system(size: 12)).foregroundColor(HushTheme.secondary).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
    }

    private func word(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title).font(.system(size: 11.5, weight: .medium)).foregroundColor(HushTheme.accent).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func save() {
        guard !typed.isEmpty else { return }
        if let here = store.meHere, here.name != store.identity?.name {
            // a name for this project only: that is the one shown
            if typed != here.name { store.setPersonaName(typed) }
        } else if typed != store.identity?.name {
            store.setIdentityName(typed)
        }
        renaming = false
    }
}
