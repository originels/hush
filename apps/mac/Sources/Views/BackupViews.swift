import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum HushFiles {
    static var type: UTType { UTType(filenameExtension: "hush") ?? .data }

    /// Where to write a backup or a share.
    @MainActor static func askPlace(_ title: String, name: String) -> URL? {
        let p = NSSavePanel()
        p.title = title
        p.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-")
        p.allowedContentTypes = [type]
        p.canCreateDirectories = true
        return p.runModal() == .OK ? p.url : nil
    }

    /// A file someone gave, or one's own backup.
    @MainActor static func askReceived() -> URL? {
        let p = NSOpenPanel()
        p.title = tr("Choisir un fichier")
        p.message = tr("Choisis une sauvegarde ou un partage (fichier .hush).")
        p.allowedContentTypes = [type]
        p.allowsMultipleSelection = false
        return p.runModal() == .OK ? p.url : nil
    }
}

/// Tick boxes: which projects go in a file.
struct ProjectPicker: View {
    @EnvironmentObject var store: VaultStore
    @Binding var chosen: Set<UUID>

    private var all: Bool { chosen.count == store.investigations.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HushLabel("Projets")
                Spacer()
                if store.investigations.count > 1 {
                    Button(all ? tr("Tout décocher") : tr("Tout cocher")) { chosen = all ? [] : Set(store.investigations.map(\.uuid)) }
                        .buttonStyle(.plain).font(.system(size: 11.5)).foregroundColor(HushTheme.accent)
                }
            }
            PanelScroll(max: 190) {
                VStack(spacing: 2) {
                    ForEach(store.investigations) { p in
                        TickRow(title: p.title, detail: store.copies.contains { $0.investigation == p.uuid } ? tr("Ma copie") : nil, on: chosen.contains(p.uuid)) { chosen.formSymmetricDifference([p.uuid]) }
                    }
                }
            }
        }
    }
}

struct TickRow: View {
    let title: String
    var detail: String?
    let on: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: detail == nil ? .center : .top, spacing: 9) {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14)).foregroundColor(on ? HushTheme.accent : HushTheme.muted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.system(size: 13)).foregroundColor(HushTheme.text).lineLimit(1)
                    if let detail {
                        Text(verbatim: detail).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct SheetTitle: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: title).font(.system(size: 17, weight: .bold)).foregroundColor(HushTheme.text)
            Text(verbatim: detail).font(.system(size: 12)).foregroundColor(HushTheme.secondary).lineLimit(2)
        }
    }
}

private struct Problem: View {
    let text: String?

    var body: some View {
        if let text {
            Text(verbatim: text).font(.system(size: 11.5)).foregroundColor(HushTheme.red).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ShowInFinder: View {
    let url: URL

    var body: some View {
        Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Label("Montrer dans le Finder", systemImage: "folder") }
            .buttonStyle(HushButtonStyle())
    }
}

/// Gives projects to someone else: one file, and the one code that opens it.
struct ShareSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let first: Set<UUID>
    @State private var chosen: Set<UUID> = []
    @State private var working = false
    @State private var problem: String?
    @State private var done: (url: URL, code: String)?
    @State private var copied = false

    private var ready: Bool { !chosen.isEmpty && !working }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetTitle(title: done == nil ? tr("Partager") : tr("Partage enregistré"),
                       detail: done?.url.lastPathComponent ?? tr("Un seul fichier, ouvert par un seul code."))
            if let done { result(done.url, done.code) } else { form }
        }
        .padding(22)
        .frame(width: 460)
        .background(HushTheme.window)
        .interactiveDismissDisabled(working || done != nil)
        .onAppear { chosen = first }
    }

    @ViewBuilder private var form: some View {
        ProjectPicker(chosen: $chosen).disabled(working)
        VStack(alignment: .leading, spacing: 8) {
            note("clock.arrow.circlepath", "La personne verra tout ce que ces projets contiennent, même les anciennes versions, la corbeille et les pseudos des membres.")
            note("arrow.uturn.backward.circle", "Un partage ne se reprend pas : elle garde sa copie, en fait ce qu'elle veut et peut la donner.")
            note("person.2", "Pour travailler à plusieurs sur le même projet, invite-la plutôt depuis les membres.")
        }
        Problem(text: problem)
        HStack {
            Spacer()
            Button("Annuler") { dismiss() }
                .buttonStyle(HushButtonStyle()).keyboardShortcut(.cancelAction).disabled(working)
            Button(working ? tr("Partage…") : tr("Partager…"), action: share)
                .buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                .disabled(!ready).opacity(ready ? 1 : 0.5)
        }
    }

    @ViewBuilder private func result(_ url: URL, _ code: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HushLabel("Code")
            HStack {
                Text(verbatim: code).font(.system(size: 17, weight: .semibold, design: .monospaced)).foregroundColor(HushTheme.text)
                    .textSelection(.enabled).lineLimit(1).minimumScaleFactor(0.7)
                    .environment(\.layoutDirection, .leftToRight)
                Spacer(minLength: 8)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                } label: { Label(copied ? "Copié" : "Copier", systemImage: copied ? "checkmark" : "doc.on.doc") }
                    .buttonStyle(HushButtonStyle())
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.75))
        }
        Text("Donne le fichier et le code par deux chemins différents. Hush ne garde pas ce code : une fois cette fenêtre fermée, tu ne le reverras plus.")
            .font(.system(size: 12)).foregroundColor(HushTheme.secondary)
            .fixedSize(horizontal: false, vertical: true)
        HStack {
            ShowInFinder(url: url)
            Spacer()
            Button("OK") { dismiss() }.buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
        }
    }

    private func note(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: symbol).font(.system(size: 12)).foregroundColor(HushTheme.muted).frame(width: 16)
            Text(text).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func share() {
        guard ready else { return }
        problem = nil
        let one = chosen.count == 1 ? store.investigations.first { chosen.contains($0.uuid) }?.title : nil
        guard let url = HushFiles.askPlace(tr("Partager"), name: tr("\(one ?? tr("Projets")) — partage.hush")) else { return }
        working = true
        Task {
            do {
                done = (url, try await store.share(chosen, to: url))
            } catch {
                problem = error.localizedDescription
            }
            working = false
        }
    }
}

/// Backs up projects for oneself: which ones, the password, then where to put the file.
struct BackupSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let first: Set<UUID>
    @State private var chosen: Set<UUID> = []
    @State private var password = ""
    @State private var again = ""
    @State private var working = false
    @State private var problem: String?
    @State private var done: URL?
    @FocusState private var focused: Bool

    private var strength: Strength? { password.isEmpty ? nil : HushCore.strength(password) }
    private var ready: Bool { strength?.acceptable == true && password == again && !chosen.isEmpty && !working }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetTitle(title: done == nil ? tr("Sauvegarder") : tr("Sauvegarde enregistrée"),
                       detail: done?.lastPathComponent ?? tr("Pour toi. Tu retrouves ton rôle sur un autre appareil."))
            if let done { saved(done) } else { form }
        }
        .padding(22)
        .frame(width: 460)
        .background(HushTheme.window)
        .interactiveDismissDisabled(working)
        .onAppear {
            chosen = first
            focused = true
        }
        .onDisappear { (password, again) = ("", "") }
    }

    @ViewBuilder private var form: some View {
        ProjectPicker(chosen: $chosen).disabled(working)
        VStack(alignment: .leading, spacing: 8) {
            HushLabel("Mot de passe de la sauvegarde")
            HushField(placeholder: "Une phrase de 6 mots ou plus", text: $password, secure: true).focused($focused)
            HushField(placeholder: "Encore une fois", text: $again, secure: true)
            if let strength { StrengthBar(strength: strength) }
            if !again.isEmpty && again != password {
                Text("Les deux mots de passe sont différents.").font(.system(size: 11.5)).foregroundColor(HushTheme.red)
            }
        }
        .disabled(working)
        Text("Si tu l'oublies, la sauvegarde est perdue. Et qui a le fichier avec son mot de passe peut prendre ta place : garde-les pour toi.")
            .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Problem(text: problem)
        HStack {
            Spacer()
            Button("Annuler") { dismiss() }
                .buttonStyle(HushButtonStyle()).keyboardShortcut(.cancelAction).disabled(working)
            Button(working ? tr("Sauvegarde…") : tr("Sauvegarder…"), action: save)
                .buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                .disabled(!ready).opacity(ready ? 1 : 0.5)
        }
    }

    @ViewBuilder private func saved(_ url: URL) -> some View {
        Text("Pour la rouvrir : double-clique dessus, ou « Ajouter un projet » sur l'accueil. Elle ne se met pas à jour toute seule : refais-en une de temps en temps.")
            .font(.system(size: 12)).foregroundColor(HushTheme.secondary)
            .fixedSize(horizontal: false, vertical: true)
        HStack {
            ShowInFinder(url: url)
            Spacer()
            Button("OK") { dismiss() }.buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
        }
    }

    private func save() {
        guard ready else { return }
        problem = nil
        let one = chosen.count == 1 ? store.investigations.first { chosen.contains($0.uuid) }?.title : nil
        guard let url = HushFiles.askPlace(tr("Sauvegarder"), name: tr("\(one ?? store.meta?.name ?? "Hush") — sauvegarde.hush")) else { return }
        working = true
        Task {
            do {
                try await store.backUp(chosen, to: url, password: password)
                (password, again) = ("", "")
                done = url
            } catch {
                problem = error.localizedDescription
            }
            working = false
        }
    }
}

/// A file was chosen: its password or its code, which of its projects to take, then what came in.
struct ReceiveSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let file: URL
    @State private var secret = ""
    @State private var problem: String?
    @State private var offers: [Offer]?
    @State private var chosen: Set<UUID> = []
    /// For a project we have copies of: the one to update (none: another copy).
    @State private var updates: [UUID: UUID] = [:]
    @State private var results: [Received]?
    @State private var working = false
    @FocusState private var focused: Bool

    private var purpose: HeaderInfo.Purpose { (try? HushCore.info(file))?.purpose ?? .vault }

    private var title: String {
        if results != nil { return tr("C'est dans ton coffre") }
        return switch purpose {
        case .share: tr("Un partage")
        case .backup: tr("Ta sauvegarde")
        case .vault: tr("Ajouter un projet")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetTitle(title: title, detail: file.lastPathComponent)
            if let results { list(results) } else if let offers { choose(offers) } else { form }
        }
        .padding(22)
        .frame(width: 480)
        .background(HushTheme.window)
        .interactiveDismissDisabled(working)
        .onAppear { focused = true }
        .onDisappear { secret = "" }
    }

    @ViewBuilder private var form: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch purpose {
            case .share: HushLabel("Code du partage")
            case .backup: HushLabel("Mot de passe de la sauvegarde")
            case .vault: HushLabel("Mot de passe ou code")
            }
            HushField(placeholder: "", text: $secret, secure: purpose != .share).focused($focused).onSubmit(look).disabled(working)
            if purpose == .share {
                Text("Les 20 caractères donnés avec le fichier.").font(.system(size: 11.5)).foregroundColor(HushTheme.muted)
            }
            Problem(text: problem)
        }
        buttons(working ? tr("Ouverture…") : tr("Continuer"), ready: !secret.isEmpty, action: look)
    }

    @ViewBuilder private func choose(_ offers: [Offer]) -> some View {
        PanelScroll(max: 340) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(offers) { o in
                    VStack(alignment: .leading, spacing: 4) {
                        TickRow(title: o.title, detail: o.sentence, on: chosen.contains(o.id)) { chosen.formSymmetricDifference([o.id]) }
                        if !o.member, !o.copies.isEmpty, chosen.contains(o.id) {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(o.copies) { c in
                                    way(o, tr("Mettre à jour « \(c.title) »"), tr("Ajoute les nouveautés sans effacer tes changements."), c.id)
                                }
                                way(o, tr("Créer une autre copie"), nil, nil)
                            }
                            .padding(.leading, 23)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.75))
                }
            }
        }
        .disabled(working)
        Problem(text: problem)
        buttons(working ? tr("Ajout…") : tr("Ajouter à mon coffre"), ready: !chosen.isEmpty, action: take)
    }

    private func way(_ o: Offer, _ title: String, _ detail: String?, _ copy: UUID?) -> some View {
        let on = updates[o.id] == copy
        return Button { updates[o.id] = copy } label: {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 13)).foregroundColor(on ? HushTheme.accent : HushTheme.muted)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title).font(.system(size: 12.5)).foregroundColor(HushTheme.text).lineLimit(1)
                    if let detail { Text(verbatim: detail).font(.system(size: 11)).foregroundColor(HushTheme.muted) }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func buttons(_ title: String, ready: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Spacer()
            Button("Annuler") { dismiss() }.buttonStyle(HushButtonStyle()).keyboardShortcut(.cancelAction).disabled(working)
            Button(title, action: action)
                .buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                .disabled(!ready || working).opacity(!ready || working ? 0.5 : 1)
        }
    }

    @ViewBuilder private func list(_ results: [Received]) -> some View {
        PanelScroll(max: 380) {
            VStack(spacing: 8) {
                ForEach(results) { r in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: r.conflicts > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 13)).foregroundColor(r.conflicts > 0 ? HushTheme.amber : HushTheme.green)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: r.title).font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
                            Text(verbatim: r.sentence).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                            if let place = r.place {
                                Text(verbatim: place).font(.system(size: 11.5)).foregroundColor(r.restored ? HushTheme.accent : HushTheme.secondary)
                            }
                            if r.conflicts > 0 {
                                Text("Conflits à trancher : \(r.conflicts)").font(.system(size: 11.5)).foregroundColor(HushTheme.amber)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("Ouvrir") {
                            dismiss()
                            store.open(r.investigation)
                        }
                        .buttonStyle(HushButtonStyle())
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.75))
                }
            }
        }
        HStack {
            Spacer()
            Button("OK") { dismiss() }.buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
        }
    }

    private func look() {
        guard !secret.isEmpty else { return }
        run {
            let found = try await store.lookInto(file, secret: secret)
            chosen = Set(found.map(\.id))
            updates = Dictionary(uniqueKeysWithValues: found.compactMap { o in o.copies.first.map { (o.id, $0.id) } })
            offers = found
        }
    }

    private func take() {
        guard !chosen.isEmpty else { return }
        run {
            results = try await store.receive(file, secret: secret, picks: Dictionary(uniqueKeysWithValues: chosen.map { ($0, updates[$0]) }))
            secret = ""
        }
    }

    private func run(_ body: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        problem = nil
        working = true
        Task {
            do {
                try await body()
            } catch let e as HushError where e.code == "bad_credentials" {
                problem = switch purpose {
                case .share: tr("Ce code n'ouvre pas ce fichier.")
                case .backup: tr("Ce mot de passe n'ouvre pas ce fichier.")
                case .vault: tr("Ce mot de passe ou ce code n'ouvre pas ce fichier.")
                }
            } catch {
                problem = error.localizedDescription
            }
            working = false
        }
    }
}

/// On the home page: a copy has changes its original could take.
struct MergeOffer: View {
    let copy: CopyInfo
    let title: String
    let show: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.merge").font(.system(size: 13)).foregroundColor(HushTheme.accent)
            Text("Ta copie « \(title) » a des changements que l'original n'a pas.")
                .font(.system(size: 12.5)).foregroundColor(HushTheme.text).lineLimit(2)
            Spacer(minLength: 8)
            Button("Fusionner…", action: show).buttonStyle(HushButtonStyle())
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
        .padding(.bottom, 10)
    }
}

/// Puts one's own copy into the original: what it changes, then what to do with the copy.
struct MergeSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let copy: CopyInfo
    @State private var preview: Received?
    @State private var done: Received?
    @State private var working = false
    @State private var problem: String?

    private var original: String { copy.intoTitle ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetTitle(title: done == nil ? tr("Fusionner dans l'original") : tr("C'est fusionné"), detail: tr("Dans « \(original) »"))
            if let done { finished(done) } else { form }
        }
        .padding(22)
        .frame(width: 460)
        .background(HushTheme.window)
        .interactiveDismissDisabled(working)
        .task {
            guard let into = copy.into else { return }
            do {
                preview = try await store.previewMerge(copy.investigation, into: into)
                // nothing to merge: noted, so that the home page stops offering it
                if preview?.outcome == .upToDate { _ = try await store.mergeCopy(copy.investigation, into: into) }
            } catch { problem = error.localizedDescription }
        }
    }

    @ViewBuilder private var form: some View {
        if let p = preview {
            if p.outcome == .upToDate {
                Text("L'original a déjà tout ce que contient ta copie.").font(.system(size: 12.5)).foregroundColor(HushTheme.text)
            } else {
                counts(p)
                Text("Tout arrive en une seule version, signée par toi. Les autres membres la reçoivent à la prochaine synchro. Le titre de l'original ne change pas.")
                    .font(.system(size: 12)).foregroundColor(HushTheme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } else if problem == nil {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Comparaison…").font(.system(size: 12)).foregroundColor(HushTheme.secondary)
            }
        }
        Problem(text: problem)
        let ready = preview.map { $0.outcome != .upToDate } == true && !working
        HStack {
            Spacer()
            Button("Annuler") { dismiss() }.buttonStyle(HushButtonStyle()).keyboardShortcut(.cancelAction).disabled(working)
            Button(working ? tr("Fusion…") : tr("Fusionner"), action: merge)
                .buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                .disabled(!ready).opacity(ready ? 1 : 0.5)
        }
    }

    private func counts(_ r: Received) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if r.added > 0 { line("plus.circle", tr("Ajouts : \(r.added)"), HushTheme.green) }
            if r.changed > 0 { line("pencil.circle", tr("Modifications : \(r.changed)"), HushTheme.accent) }
            if r.removed > 0 { line("trash.circle", tr("Mis à la corbeille : \(r.removed)"), HushTheme.secondary) }
            if r.conflicts > 0 { line("exclamationmark.triangle", tr("Conflits à trancher : \(r.conflicts)"), HushTheme.amber) }
            if r.added + r.changed + r.removed + r.conflicts == 0 { line("arrow.triangle.merge", tr("Liens, dessins ou placement"), HushTheme.accent) }
        }
    }

    private func line(_ symbol: String, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundColor(color).frame(width: 18)
            Text(verbatim: text).font(.system(size: 13)).foregroundColor(HushTheme.text)
        }
    }

    @ViewBuilder private func finished(_ r: Received) -> some View {
        if r.conflicts > 0 {
            line("exclamationmark.triangle", tr("Conflits à trancher : \(r.conflicts)"), HushTheme.amber)
        }
        Text("Tu peux garder ta copie pour continuer à part, ou la supprimer. Le détail de ses versions n'existe que dans la copie.")
            .font(.system(size: 12)).foregroundColor(HushTheme.secondary).fixedSize(horizontal: false, vertical: true)
        HStack {
            Button("Supprimer ma copie") {
                store.deleteInvestigation(copy.investigation)
                dismiss()
            }
            .buttonStyle(HushButtonStyle(danger: true))
            Spacer()
            Button("Garder ma copie") { dismiss() }.buttonStyle(HushButtonStyle())
            Button("Ouvrir l'original") {
                dismiss()
                store.open(r.investigation)
            }
            .buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
        }
    }

    private func merge() {
        guard let into = copy.into, !working else { return }
        working = true
        problem = nil
        Task {
            do { done = try await store.mergeCopy(copy.investigation, into: into) } catch { problem = error.localizedDescription }
            working = false
        }
    }
}
