import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What shows when no vault is open: the cat, recent vaults, open / create, then the lock screen.
struct WelcomeView: View {
    @EnvironmentObject var store: VaultStore
    @State private var mode: Mode = .start
    @State private var recent: [URL] = RecentVaults.list()

    enum Mode: Equatable {
        case start
        case unlock(URL)
        case create(URL)
    }

    var body: some View {
        ZStack {
            HushTheme.window.ignoresSafeArea()
            Group {
                switch mode {
                case .start: start
                case let .unlock(u): UnlockView(url: u, back: { mode = .start })
                case let .create(u): CreateVaultView(url: u, back: { mode = .start })
                }
            }
            .frame(width: 420)
            .transition(.opacity)
        }
        .animation(HushMotion.slide, value: mode)
        .onReceive(NotificationCenter.default.publisher(for: .hushNewVault)) { _ in newVault() }
        .onReceive(NotificationCenter.default.publisher(for: .hushOpenVault)) { _ in openVault() }
        .onAppear { recent = RecentVaults.list() }
        // a file opened from the Finder
        .onChange(of: store.waiting, initial: true) { _, u in
            guard let u else { return }
            store.waiting = nil
            choose(u)
        }
    }

    private var start: some View {
        VStack(spacing: 22) {
            HushLogo(size: 72)
            VStack(spacing: 6) {
                Text("Hush").font(.system(size: 30, weight: .bold)).tracking(-0.6).foregroundColor(HushTheme.text)
                Text("Tes projets, rangés, reliés et gardés secrets.")
                    .font(.system(size: 13))
                    .foregroundColor(HushTheme.secondary)
            }
            if let u = store.arriving { ArrivingFile(url: u) { store.arriving = nil } }
            HStack(spacing: 8) {
                Button("Ouvrir un coffre…", action: openVault).buttonStyle(HushButtonStyle(primary: true))
                Button("Nouveau coffre…", action: newVault).buttonStyle(HushButtonStyle())
            }
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HushLabel("Récents")
                    ForEach(recent, id: \.self) { u in
                        RecentRow(url: u) { choose(u) }
                    }
                }
                .padding(.top, 10)
            }
            if let me = store.identity {
                Button { store.showSettings = true } label: {
                    HStack(spacing: 8) {
                        ProfilePhoto(size: 22)
                        Pseudo.text(me.handle)
                    }
                }
                .buttonStyle(HushButtonStyle())
                .help("Réglages")
                .padding(.top, 6)
            }
        }
    }

    private func choose(_ u: URL) {
        do {
            let info = try HushCore.info(u)
            guard info.purpose == .vault else {
                // it brings projects into a vault: it waits for one
                store.arriving = u
                mode = .start
                return
            }
            if info.encrypted {
                mode = .unlock(u)
            } else {
                store.adopt(try VaultHandle.open(at: u, password: nil, keyfile: nil, author: store.author))
            }
        } catch {
            store.error = error.localizedDescription
            RecentVaults.remove(u)
            recent = RecentVaults.list()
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
            mode = .create(u)
        }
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
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "shippingbox.fill").foregroundColor(HushTheme.accent).font(.system(size: 13))
                VStack(alignment: .leading, spacing: 1) {
                    Text(url.deletingPathExtension().lastPathComponent)
                        .font(.system(size: 12.5, weight: .medium)).foregroundColor(HushTheme.text)
                    Text(url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(.system(size: 10.5)).foregroundColor(HushTheme.muted).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundColor(HushTheme.muted)
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hover ? 0.06 : 0.03)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// The lock screen: password, optional key file, or the recovery code.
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

    var body: some View {
        VStack(spacing: 18) {
            HushLogo(size: 56).opacity(busy ? 0.5 : 1)
            VStack(spacing: 4) {
                Text(url.deletingPathExtension().lastPathComponent)
                    .font(.system(size: 20, weight: .bold)).foregroundColor(HushTheme.text)
                HStack(spacing: 5) {
                    LockBadge(encrypted: true)
                    Text("Chiffré").font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                }
            }
            if recovery {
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
            HStack(spacing: 8) {
                Button("Retour", action: back).buttonStyle(HushButtonStyle())
                Button(busy ? "Ouverture…" : "Déverrouiller", action: unlock)
                    .buttonStyle(HushButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy)
            }
            Button(recovery ? "J'ai mon mot de passe" : "Mot de passe oublié ? Code de secours") {
                recovery.toggle()
                failure = nil
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundColor(HushTheme.muted)
        }
        .onAppear {
            needsKeyfile = (try? HushCore.info(url))?.keyfile ?? false
        }
    }

    private func unlock() {
        guard !busy else { return }
        if !recovery && password.isEmpty { return }
        busy = true
        failure = nil
        let author = store.author
        // Argon2id takes about a second: let the cat fall asleep first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            do {
                let h = recovery
                    ? try VaultHandle.open(at: url, recovery: pieces.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }, author: author)
                    : try VaultHandle.open(at: url, password: password, keyfile: keyfile, author: author)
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
                failure = e.localizedDescription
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
            .tint(HushTheme.accent)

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
