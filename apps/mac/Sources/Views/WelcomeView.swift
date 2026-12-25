import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What shows when no vault is open: the last one, ready for its password, with the others under it.
/// The first time, a choice between making a vault and opening a file.
struct WelcomeView: View {
    @EnvironmentObject var store: VaultStore
    @State private var recent: [URL] = RecentVaults.list()
    /// The vault to open.
    @State private var chosen: URL? = RecentVaults.list().first
    /// Where the new vault goes, while its form shows.
    @State private var creating: URL?

    var body: some View {
        ZStack {
            HushTheme.window.ignoresSafeArea()
            Group {
                if let creating {
                    CreateVaultView(url: creating) { self.creating = nil }
                } else {
                    VStack(spacing: 24) {
                        if let chosen {
                            UnlockView(url: chosen, back: refresh).id(chosen)
                            others
                        } else {
                            firstTime
                        }
                    }
                }
            }
            .frame(width: 380)
            .padding(.bottom, 40)
            .transition(.opacity)
        }
        .overlay(alignment: .bottom) { if creating == nil { bottomBar } }
        .animation(HushMotion.slide, value: chosen)
        .animation(HushMotion.slide, value: creating)
        .onReceive(NotificationCenter.default.publisher(for: .hushNewVault)) { _ in newVault() }
        .onReceive(NotificationCenter.default.publisher(for: .hushOpenVault)) { _ in openVault() }
        // a file opened from the Finder
        .onChange(of: store.waiting, initial: true) { _, u in
            guard let u else { return }
            store.waiting = nil
            choose(u)
        }
    }

    private var firstTime: some View {
        VStack(spacing: 24) {
            HushLogo(size: 72)
            VStack(spacing: 6) {
                Text("Hush").font(.system(size: 30, weight: .bold)).tracking(-0.6).foregroundColor(HushTheme.text)
                Text("Tes projets, rangés, reliés et gardés secrets.")
                    .font(.system(size: 13))
                    .foregroundColor(HushTheme.secondary)
            }
            if let u = store.arriving { ArrivingFile(url: u) { store.arriving = nil } }
            VStack(spacing: 8) {
                StartRow(symbol: "plus", title: "Créer mon coffre", detail: "Un fichier chiffré sur ton Mac, qui garde tous tes projets.", action: newVault)
                StartRow(symbol: "folder", title: "Ouvrir un fichier…", detail: "Un coffre que tu as déjà, un partage ou une sauvegarde.", action: openVault)
            }
        }
    }

    @ViewBuilder private var others: some View {
        let list = recent.filter { $0 != chosen }.prefix(store.arriving == nil ? 4 : 2)
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HushLabel("Autres coffres")
                ForEach(list, id: \.self) { u in
                    RecentRow(url: u, open: { choose(u) }, forget: {
                        RecentVaults.remove(u)
                        recent = RecentVaults.list()
                    })
                }
            }
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            if let me = store.identity {
                Button { store.showSettings = true } label: {
                    HStack(spacing: 8) {
                        ProfilePhoto(size: 20)
                        Pseudo.text(me.handle)
                    }
                }
                .buttonStyle(HushButtonStyle())
                .help("Réglages")
            }
            Spacer()
            if chosen != nil {
                Button { openVault() } label: { Label("Ouvrir un fichier…", systemImage: "folder") }
                    .buttonStyle(HushButtonStyle())
                    .help("Un coffre que tu as déjà, un partage ou une sauvegarde.")
                Button { newVault() } label: { Label("Nouveau coffre…", systemImage: "plus") }
                    .buttonStyle(HushButtonStyle())
            }
        }
        .padding(20)
    }

    private func refresh() {
        recent = RecentVaults.list()
        chosen = recent.first
    }

    private func choose(_ u: URL) {
        do {
            let info = try HushCore.info(u)
            creating = nil
            if info.purpose != .vault {
                // it brings projects into a vault: it waits for one
                store.arriving = u
            } else if info.encrypted {
                chosen = u
            } else {
                store.adopt(try VaultHandle.open(at: u, password: nil, keyfile: nil, author: store.author))
            }
        } catch {
            store.error = error.localizedDescription
            RecentVaults.remove(u)
            refresh()
        }
    }

    private func openVault() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [UTType(filenameExtension: "hush") ?? .data]
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { choose(u) }
    }

    private func newVault() {
        let p = NSSavePanel()
        p.nameFieldStringValue = tr("Projets.hush")
        p.allowedContentTypes = [UTType(filenameExtension: "hush") ?? .data]
        if p.runModal() == .OK, let u = p.url {
            try? FileManager.default.removeItem(at: u)
            creating = u
        }
    }
}

/// One of the two ways to begin.
private struct StartRow: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundColor(HushTheme.accent).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
                    Text(detail).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(hover ? 0.06 : 0.03)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(hover ? 0.16 : 0.08), lineWidth: 0.75))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// A share or a backup was opened, but there is no vault yet to put its projects in.
private struct ArrivingFile: View {
    let url: URL
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.down").font(.system(size: 15)).foregroundColor(HushTheme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: url.lastPathComponent).font(.system(size: 12.5, weight: .semibold)).foregroundColor(HushTheme.text).lineLimit(1)
                Text("Ouvre ou crée ton coffre : ce fichier s'ouvrira juste après, pour y ajouter ses projets.")
                    .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Annuler", action: cancel).buttonStyle(HushButtonStyle())
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(HushTheme.accent.opacity(0.4), lineWidth: 0.75))
    }
}

private struct RecentRow: View {
    let url: URL
    let open: () -> Void
    /// Takes it off the list; the file stays where it is.
    let forget: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: url.deletingPathExtension().lastPathComponent)
                    .font(.system(size: 12.5, weight: .medium)).foregroundColor(HushTheme.text).lineLimit(1)
                Text(verbatim: url.shownFolder)
                    .font(.system(size: 10.5)).foregroundColor(HushTheme.muted).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12).padding(.trailing, 36)
            .frame(height: 42)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hover ? 0.06 : 0.03)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            Button(action: forget) {
                Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)).foregroundColor(HushTheme.muted)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hover ? 1 : 0)
            .padding(.trailing, 6)
            .help("Retirer de la liste (le fichier reste sur ton Mac)")
            .accessibilityLabel(Text("Retirer de la liste (le fichier reste sur ton Mac)"))
        }
        .onHover { hover = $0 }
        .contextMenu {
            Button("Montrer dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Retirer de la liste", action: forget)
        }
    }
}

private extension URL {
    /// The folder it is in, with "~" for the home folder.
    var shownFolder: String {
        deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

/// A vault to open: password, optional key file, or the recovery code.
struct UnlockView: View {
    @EnvironmentObject var store: VaultStore
    let url: URL
    let back: () -> Void

    @State private var password = ""
    @State private var keyfile: URL?
    @State private var needsKeyfile = false
    @State private var busy = false
    @State private var failure: String?
    @State private var recovery = false
    @State private var pieces = ["", ""]
    @State private var encrypted = true
    @FocusState private var focused: Bool

    private var ready: Bool {
        !busy && (!encrypted || (recovery ? pieces.contains { !$0.isEmpty } : !password.isEmpty))
    }

    var body: some View {
        VStack(spacing: 18) {
            HushLogo(size: 64).opacity(busy ? 0.5 : 1)
            VStack(spacing: 5) {
                Text(verbatim: url.deletingPathExtension().lastPathComponent)
                    .font(.system(size: 22, weight: .bold)).tracking(-0.3).foregroundColor(HushTheme.text).lineLimit(1)
                HStack(spacing: 5) {
                    LockBadge(encrypted: encrypted)
                    Text(encrypted ? "Chiffré" : "Non chiffré").fixedSize()
                    Text(verbatim: "· " + url.shownFolder).foregroundColor(HushTheme.muted).lineLimit(1).truncationMode(.middle)
                }
                .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                .help(url.path)
            }
            if let u = store.arriving { ArrivingFile(url: u) { store.arriving = nil } }
            if !encrypted {
                EmptyView()
            } else if recovery {
                VStack(spacing: 8) {
                    Text("Colle deux morceaux du code de secours.")
                        .font(.system(size: 12)).foregroundColor(HushTheme.secondary)
                    ForEach(pieces.indices, id: \.self) { i in
                        HushField(placeholder: "HUSH-…", text: $pieces[i])
                    }
                }
            } else {
                VStack(spacing: 8) {
                    HushField(placeholder: "Mot de passe", text: $password, secure: true)
                        .focused($focused)
                        .onSubmit(unlock)
                    if needsKeyfile {
                        Button {
                            let p = NSOpenPanel()
                            if p.runModal() == .OK { keyfile = p.url }
                        } label: {
                            Label(keyfile?.lastPathComponent ?? tr("Choisir le fichier clé…"), systemImage: "key.fill")
                        }
                        .buttonStyle(HushButtonStyle())
                    }
                }
            }
            if let failure {
                Text(failure).font(.system(size: 11.5)).foregroundColor(HushTheme.red).multilineTextAlignment(.center)
            }
            Button(action: unlock) {
                Text(busy ? "Ouverture…" : encrypted ? "Déverrouiller" : "Ouvrir").frame(maxWidth: .infinity)
            }
            .buttonStyle(HushButtonStyle(primary: true))
            .keyboardShortcut(.defaultAction)
            .disabled(!ready).opacity(ready ? 1 : 0.5)
            if encrypted {
                Button(recovery ? "J'ai mon mot de passe" : "Mot de passe oublié ? Code de secours") {
                    recovery.toggle()
                    failure = nil
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundColor(HushTheme.muted)
            }
        }
        .onAppear {
            let info = try? HushCore.info(url)
            needsKeyfile = info?.keyfile ?? false
            encrypted = info?.encrypted ?? true
            focused = true
        }
    }

    private func unlock() {
        guard ready else { return }
        busy = true
        failure = nil
        let author = store.author
        // Argon2id takes about a second: let the window show that it is working first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            do {
                let h = recovery
                    ? try VaultHandle.open(at: url, recovery: pieces.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }, author: author)
                    : try VaultHandle.open(at: url, password: encrypted ? password : nil, keyfile: keyfile, author: author)
                password = ""
                if (try? h.get("is_backup")) == true {
                    // working in it would leave the only copy open to changes
                    try? h.close()
                    store.arriving = url
                    back()
                } else {
                    store.adopt(h)
                }
            } catch let e as HushError {
                failure = e.code == "bad_credentials" && !recovery && !needsKeyfile ? tr("Ce mot de passe n'ouvre pas ce fichier.") : e.localizedDescription
                if e.code == "factor_required" { needsKeyfile = true }
            } catch {
                failure = error.localizedDescription
            }
            busy = false
        }
    }
}

/// A new vault: name, password with its strength, encryption on by default.
struct CreateVaultView: View {
    @EnvironmentObject var store: VaultStore
    let url: URL
    let back: () -> Void

    @State private var name: String = ""
    @State private var password = ""
    @State private var confirm = ""
    @State private var encrypt = true
    @State private var paranoid = false
    @State private var busy = false
    @State private var failure: String?

    private var strength: Strength? { password.isEmpty ? nil : HushCore.strength(password) }
    private var ready: Bool {
        !encrypt || (strength?.acceptable == true && password == confirm)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                HushLogo(size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nouveau coffre").font(.system(size: 20, weight: .bold)).foregroundColor(HushTheme.text)
                    Text(url.lastPathComponent).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                }
            }
            HushLabel("Nom")
            HushField(placeholder: "Mes projets", text: $name)

            Toggle(isOn: $encrypt) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Chiffrer le coffre").font(.system(size: 12.5, weight: .medium)).foregroundColor(HushTheme.text)
                    Text(encrypt ? "Personne ne peut le lire sans le mot de passe." : "Compressé et versionné, mais lisible par quiconque a le fichier.")
                        .font(.system(size: 11)).foregroundColor(encrypt ? HushTheme.secondary : HushTheme.amber)
                }
            }
            .toggleStyle(.switch)
            .tint(HushTheme.switched)

            if encrypt {
                HushLabel("Mot de passe")
                HushField(placeholder: "Une phrase de 6 mots ou plus", text: $password, secure: true)
                HushField(placeholder: "Encore une fois", text: $confirm, secure: true)
                if let s = strength {
                    StrengthBar(strength: s)
                }
                if !confirm.isEmpty && confirm != password {
                    Text("Les deux mots de passe sont différents.").font(.system(size: 11)).foregroundColor(HushTheme.red)
                }
                Toggle("Protection renforcée (1 Gio de mémoire, ouverture plus lente)", isOn: $paranoid)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5))
                    .foregroundColor(HushTheme.secondary)
                Text("Il n'existe aucun moyen de récupérer un mot de passe oublié. Garde aussi une sauvegarde de tes projets.")
                    .font(.system(size: 11)).foregroundColor(HushTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let failure {
                Text(failure).font(.system(size: 11.5)).foregroundColor(HushTheme.red)
            }
            HStack {
                Button("Retour", action: back).buttonStyle(HushButtonStyle())
                Spacer()
                Button(busy ? "Création…" : "Créer le coffre", action: create)
                    .buttonStyle(HushButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!ready || busy)
                    .opacity(ready ? 1 : 0.5)
            }
            .padding(.top, 4)
        }
        .onAppear { name = url.deletingPathExtension().lastPathComponent }
    }

    private func create() {
        busy = true
        failure = nil
        let author = store.author
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            do {
                let h = try VaultHandle.create(
                    at: url,
                    name: name.isEmpty ? tr("Mes projets") : name,
                    password: encrypt ? password : nil,
                    keyfile: nil,
                    author: author,
                    paranoid: paranoid)
                password = ""
                confirm = ""
                store.adopt(h)
            } catch {
                failure = error.localizedDescription
            }
            busy = false
        }
    }
}

struct StrengthBar: View {
    let strength: Strength

    private var color: Color {
        strength.acceptable ? HushTheme.green : (strength.bits >= 40 ? HushTheme.amber : HushTheme.red)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule().fill(color).frame(width: g.size.width * min(1, strength.bits / 100))
                }
            }
            .frame(height: 4)
            Text("\(strength.shownLabel.capitalized(with: .current)) · cassage estimé : \(strength.shownCrackTime)")
                .font(.system(size: 11)).foregroundColor(color)
        }
        .animation(HushMotion.snap, value: strength.bits)
    }
}
