import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct FilesPage: View {
    @EnvironmentObject var store: VaultStore
    /// The file under the pointer: Space shows it large, like the Finder.
    @State private var hovered: UUID?
    @State private var looking: UUID?
    @State private var dropping = false

    private func pick() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        if p.runModal() == .OK { store.addFiles(p.urls) }
    }

    var body: some View {
        let files = store.items.filter { $0.file != nil }
        let total = files.reduce(UInt64(0)) { $0 + ($1.file?.size ?? 0) }
        PageFrame(title: tr("Fichiers"), subtitle: [tr("\(files.count) fichiers"), total.humanSize, store.current?.tree.title ?? "", tr("Espace pour un aperçu")].joined(separator: " · ")) {
            Button(action: pick) { Label("Ajouter des fichiers", systemImage: "plus") }
                .buttonStyle(HushButtonStyle(primary: true))
                .help("Choisis des fichiers ou des dossiers, ou glisse-les sur la page")
        } content: {
            if files.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "paperclip").font(.system(size: 22)).foregroundColor(HushTheme.muted)
                    Text("Aucun fichier").font(.system(size: 14, weight: .semibold)).foregroundColor(HushTheme.text)
                    Text("Glisse des fichiers ou des dossiers ici : ils sont découpés, compressés et chiffrés dans le coffre.")
                        .font(.system(size: 12)).foregroundColor(HushTheme.secondary).multilineTextAlignment(.center).frame(maxWidth: 340)
                    Button(action: pick) { Text("Ajouter des fichiers") }.buttonStyle(HushButtonStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
                        ForEach(files) { item in
                            FileTile(item: item, hovered: $hovered) { look(item.uuid) }
                        }
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            loadURLs(providers) { store.addFiles($0) }
            return true
        }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(HushTheme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(HushTheme.accent.opacity(0.07)))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if looking != nil {
                QuickLookOverlay(files: files, current: $looking)
            }
        }
        .background(PreviewKeys { key in keyDown(key, files) })
    }

    private func look(_ u: UUID?) {
        withAnimation(HushMotion.snap) { looking = u }
        if let u { store.selection = u }
    }

    /// Space opens the file under the pointer (or the selected one) and closes the preview; the arrows move.
    private func keyDown(_ key: UInt16, _ files: [Item]) -> Bool {
        switch key {
        case KeyCode.space:
            look(looking == nil ? (hovered ?? store.selection.flatMap { s in files.first { $0.uuid == s }?.uuid }) : nil)
            return true
        case KeyCode.escape where looking != nil:
            look(nil)
            return true
        case KeyCode.left, KeyCode.right, KeyCode.up, KeyCode.down:
            guard looking != nil, let i = files.firstIndex(where: { $0.uuid == looking }) else { return false }
            let j = i + ((key == KeyCode.left || key == KeyCode.up) ? -1 : 1)
            if files.indices.contains(j) { look(files[j].uuid) }
            return true
        default:
            return false
        }
    }
}

private struct FileTile: View {
    @EnvironmentObject var store: VaultStore
    let item: Item
    @Binding var hovered: UUID?
    let look: () -> Void
    @State private var hover = false

    private var selected: Bool { store.selection == item.uuid }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FileThumbnail(item: item)
            Text(item.title).font(.system(size: 12, weight: .medium)).foregroundColor(HushTheme.text).lineLimit(1)
            Text(item.file?.size.humanSize ?? "").font(.system(size: 10.5)).foregroundColor(HushTheme.muted)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(selected ? 0.09 : (hover ? 0.05 : 0.02))))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? HushTheme.accent : Color.white.opacity(0.08), lineWidth: selected ? 1.2 : 0.75))
        .contentShape(Rectangle())
        .onHover { h in
            hover = h
            if h { hovered = item.uuid } else if hovered == item.uuid { hovered = nil }
        }
        .simultaneousGesture(TapGesture().onEnded { store.selection = item.uuid })
        .simultaneousGesture(TapGesture(count: 2).onEnded { store.openItem(item.uuid) })
        .contextMenu {
            Button("Aperçu") { look() }
            Divider()
            CardMenu(item: item)
        }
    }
}

/// Every version of the investigation, like `git log`, with what changed.
struct HistoryPage: View {
    @EnvironmentObject var store: VaultStore
    @State private var open: String?

    var body: some View {
        PageFrame(title: tr("Historique"), subtitle: tr("\(store.history.count) versions") + " · " + (store.current?.tree.title ?? "")) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(store.history.enumerated()), id: \.element.id) { i, v in
                        VersionRow(version: v, isHead: i == 0, tags: tags(for: v), expanded: open == v.id) {
                            withAnimation(HushMotion.snap) { open = open == v.id ? nil : v.id }
                        }
                    }
                }
            }
        }
    }

    private func tags(for v: VersionInfo) -> [String] {
        (store.current?.tags ?? [:]).filter { $0.value == v.id }.map(\.key).sorted()
    }
}

private struct VersionRow: View {
    @EnvironmentObject var store: VaultStore
    let version: VersionInfo
    let isHead: Bool
    let tags: [String]
    let expanded: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Circle()
                    .fill(version.kind == .checkpoint ? HushTheme.accent : Color.white.opacity(0.25))
                    .frame(width: version.kind == .checkpoint ? 11 : 7, height: version.kind == .checkpoint ? 11 : 7)
                    .padding(.top, 5)
                Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1)
            }
            .frame(width: 14)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if version.kind == .restore { Image(systemName: "arrow.uturn.backward").font(.system(size: 10)).foregroundColor(HushTheme.amber) }
                    Text(version.summary)
                        .font(.system(size: 12.5, weight: version.kind == .checkpoint ? .semibold : .regular))
                        .foregroundColor(HushTheme.text).lineLimit(expanded ? nil : 1)
                    ForEach(tags, id: \.self) { t in
                        Label(t, systemImage: "tag.fill").font(.system(size: 10, weight: .semibold)).foregroundColor(HushTheme.accent)
                    }
                    if let stage = version.stage {
                        Text(verbatim: stage == .draft ? tr("brouillon") : tr("à envoyer"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(stage == .draft ? HushTheme.secondary : HushTheme.accent)
                    }
                    if isHead {
                        Text("actuelle").font(.system(size: 10, weight: .semibold)).foregroundColor(HushTheme.onPrimary)
                            .padding(.horizontal, 6).frame(height: 16).background(Capsule().fill(HushTheme.text))
                    }
                    Spacer()
                    Text(version.short.prefix(7)).font(.system(size: 10.5, design: .monospaced)).foregroundColor(HushTheme.muted)
                }
                HStack(spacing: 6) {
                    Text("\(version.date.formatted(date: .abbreviated, time: .shortened)) · \(version.signedBy)")
                        .font(.system(size: 10.5)).foregroundColor(HushTheme.muted)
                    TrustBadge(trust: version.trust)
                }
                if expanded {
                    if !isHead, let d = store.diff(from: version.id) {
                        DiffSummary(diff: d)
                    }
                    HStack(spacing: 6) {
                        if !isHead {
                            Button("Revenir à cette version") { confirmRestore() }.buttonStyle(HushButtonStyle())
                        }
                        Button("Poser un jalon…") { askTag() }.buttonStyle(HushButtonStyle())
                    }
                    .padding(.bottom, 6)
                }
            }
            .padding(.bottom, 14)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
    }

    private func confirmRestore() {
        let a = NSAlert()
        a.messageText = tr("Revenir à cette version ?")
        a.informativeText = tr("L'enquête redevient comme le \(version.date.formatted(date: .long, time: .shortened)). Rien n'est effacé : c'est une nouvelle version, et tu peux revenir en arrière.")
        a.addButton(withTitle: tr("Revenir"))
        a.addButton(withTitle: tr("Annuler"))
        if a.runModal() == .alertFirstButtonReturn { store.restore(version.id) }
    }

    private func askTag() {
        let a = NSAlert()
        a.messageText = tr("Poser un jalon")
        a.informativeText = tr("Un nom pour retrouver cet état, par exemple « rapport-client ».")
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        a.accessoryView = f
        a.addButton(withTitle: tr("Poser"))
        a.addButton(withTitle: tr("Annuler"))
        a.window.initialFirstResponder = f
        if a.runModal() == .alertFirstButtonReturn, !f.stringValue.isEmpty { store.tag(f.stringValue) }
    }
}

/// What changed between a version and now.
struct DiffSummary: View {
    let diff: Diff

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Depuis cette version :").font(.system(size: 10.5, weight: .semibold)).foregroundColor(HushTheme.muted)
            if diff.isEmpty { Text("aucun changement").font(.system(size: 11.5)).foregroundColor(HushTheme.muted) }
            DiffLines(diff: diff)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.03)))
    }
}

/// One line per item or link added, removed or changed.
struct DiffLines: View {
    let diff: Diff

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(diff.added) { line("+", $0.title, HushTheme.green) }
            ForEach(diff.removed) { line("−", $0.title, HushTheme.red) }
            ForEach(diff.changed, id: \.after.uuid) { c in
                line("~", c.after.title, HushTheme.amber)
                ForEach(Array(c.text.filter { $0.tag != " " }.prefix(6).enumerated()), id: \.offset) { _, l in
                    Text(verbatim: "\(l.tag) \(l.text)").font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(l.tag == "+" ? HushTheme.green : HushTheme.red).padding(.leading, 16)
                }
            }
            ForEach(diff.linksAdded, id: \.self) { line("+", tr("lien \($0.label)"), HushTheme.green) }
            ForEach(diff.linksRemoved, id: \.self) { line("−", tr("lien \($0.label)"), HushTheme.red) }
        }
    }

    private func line(_ sign: String, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Text(sign).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundColor(color).frame(width: 10)
            Text(text).font(.system(size: 11.5)).foregroundColor(HushTheme.body).lineLimit(1)
        }
    }
}

struct TrashPage: View {
    @EnvironmentObject var store: VaultStore

    var body: some View {
        let trash = store.current?.trash ?? []
        PageFrame(title: tr("Corbeille"), subtitle: tr("Ce qui a été retiré de l'enquête reste récupérable.")) {
            if trash.isEmpty {
                EmptyState(title: "La corbeille est vide", detail: "Rien n'a été retiré de cette enquête.", symbol: "trash")
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(trash) { item in
                            HStack {
                                Image(systemName: item.kind.symbol).foregroundColor(HushTheme.muted).frame(width: 18)
                                Text(item.title).font(.system(size: 12.5)).foregroundColor(HushTheme.body)
                                Spacer()
                                Button("Récupérer") { store.restoreItem(item.uuid) }.buttonStyle(HushButtonStyle())
                            }
                            .padding(.horizontal, 10).frame(height: 38)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.025)))
                        }
                    }
                }
            }
        }
    }
}

/// Only the settings of the open file (docs/FEATURES.md §3).
/// The vault's settings, in a sheet over the window.
struct SettingsPage: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var newPassword = ""
    @State private var confirm = ""
    @State private var pieces: [String] = []
    @State private var done: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Réglages du coffre")
                        .font(.system(size: 20, weight: .bold)).foregroundColor(HushTheme.text)
                    Text(store.handle?.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") ?? "")
                        .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                        .lineLimit(1).truncationMode(.middle)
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
                    HushCard(padding: 16) {
                        HushLabel("Nom")
                        HStack {
                            HushField(placeholder: "Nom du coffre", text: $name)
                            Button("Renommer") { store.rename(name) }
                                .buttonStyle(HushButtonStyle())
                                .disabled(name.isEmpty || name == store.meta?.name)
                        }
                    }

                    IdentityCard()
                    LanguageCard()
                    SidebarCard()
                    TorCard()

                    if let m = store.meta {
                        HushCard(padding: 16) {
                            HStack(spacing: 6) {
                                LockBadge(encrypted: m.encrypted)
                                Text(m.encrypted ? "Chiffré" : "Non chiffré")
                                    .font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
                            }
                            if m.encrypted {
                                Text("XChaCha20-Poly1305 · Argon2id \(m.header.kdfMemKib / 1024) Mio, \(m.header.kdfPasses) passes · fichier clé : \(m.header.keyfile ? tr("oui") : tr("non"))")
                                    .font(.system(size: 11)).foregroundColor(HushTheme.secondary)
                            } else {
                                Text("Le coffre est compressé et versionné, mais toute personne qui a le fichier peut le lire.")
                                    .font(.system(size: 11)).foregroundColor(HushTheme.amber)
                            }
                        }

                        if m.encrypted {
                            HushCard(padding: 16) {
                                HushLabel("Changer le mot de passe")
                                HushField(placeholder: "Nouveau mot de passe", text: $newPassword, secure: true)
                                HushField(placeholder: "Encore une fois", text: $confirm, secure: true)
                                if !newPassword.isEmpty, let s = HushCore.strength(newPassword) { StrengthBar(strength: s) }
                                Button("Changer") {
                                    if store.changePassword(newPassword) {
                                        newPassword = ""
                                        confirm = ""
                                        done = tr("Mot de passe changé. L'ancien fichier est gardé à côté en .hush.bak.")
                                    }
                                }
                                .buttonStyle(HushButtonStyle(primary: true))
                                .disabled(newPassword != confirm || !(HushCore.strength(newPassword)?.acceptable ?? false))
                            }

                            HushCard(padding: 16) {
                                HushLabel("Code de secours partagé")
                                Text("Trois morceaux, deux suffisent pour rouvrir le coffre si tu oublies ton mot de passe. Donne chaque morceau à une personne de confiance différente.")
                                    .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                if pieces.isEmpty {
                                    Button("Créer le code de secours") { pieces = store.createRecovery() }
                                        .buttonStyle(HushButtonStyle())
                                } else {
                                    Text("Note-les maintenant : ils ne seront plus jamais affichés.")
                                        .font(.system(size: 11, weight: .semibold)).foregroundColor(HushTheme.amber)
                                    ForEach(pieces, id: \.self) { p in
                                        Text(p).font(.system(size: 10.5, design: .monospaced)).foregroundColor(HushTheme.text)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    }
                    if let done {
                        Text(done).font(.system(size: 11.5)).foregroundColor(HushTheme.green)
                    }
                }
                .padding(22)
            }
        }
        .frame(width: 640, height: 660)
        .background(HushTheme.window)
        .onAppear { name = store.meta?.name ?? "" }
        .onDisappear { pieces = [] }
    }
}
