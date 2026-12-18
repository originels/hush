import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Sharing an investigation through a file (docs/SYNC.md, step 1): the share, its code,
// receiving it, and choosing between two versions when both sides changed the same thing.

enum SharePanels {
    static var hushType: UTType { UTType(filenameExtension: "hush") ?? .data }

    /// Where to write the share of `title`.
    @MainActor static func askDestination(title: String) -> URL? {
        let p = NSSavePanel()
        p.title = "Partager « \(title) »"
        p.message = "Le partage contient seulement cette enquête et son historique, fermés par un code."
        p.nameFieldStringValue = "\(title) — partage.hush"
        p.allowedContentTypes = [hushType]
        p.canCreateDirectories = true
        return p.runModal() == .OK ? p.url : nil
    }

    /// A share received from someone.
    @MainActor static func askShare() -> URL? {
        let p = NSOpenPanel()
        p.title = "Recevoir un partage"
        p.message = "Choisis le fichier .hush qu'on t'a donné."
        p.allowedContentTypes = [hushType]
        p.allowsMultipleSelection = false
        return p.runModal() == .OK ? p.url : nil
    }
}

/// A file and its code, ready to give.
struct ShareReady: Identifiable {
    let title: String
    let file: URL
    let code: String
    var id: String { code }
}

struct ShareResultSheet: View {
    let share: ShareReady
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                CatMark(size: 34, mood: .shh)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Partage prêt").font(.system(size: 17, weight: .bold)).foregroundColor(HushTheme.text)
                    Text("« \(share.title) », seule, avec son historique.")
                        .font(.system(size: 12)).foregroundColor(HushTheme.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HushLabel("Code")
                HStack(spacing: 10) {
                    Text(share.code)
                        .font(.system(size: 19, weight: .semibold, design: .monospaced))
                        .foregroundColor(HushTheme.text)
                        .textSelection(.enabled)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(share.code, forType: .string)
                        withAnimation(HushMotion.snap) { copied = true }
                    } label: {
                        Label(copied ? "Copié" : "Copier", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(HushButtonStyle())
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HushTheme.accent.opacity(0.35), lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 7) {
                bullet("doc.zipper", "Le fichier : \(share.file.lastPathComponent)")
                bullet("arrow.triangle.branch", "Donne le fichier et le code par deux chemins différents : le fichier par clé USB ou messagerie, le code de vive voix.")
                bullet("lock", "Le code n'ouvre que ce fichier. Tes autres enquêtes et ton mot de passe ne partent pas.")
                bullet("arrow.left.arrow.right", "Quand l'autre personne te renvoie un partage, « Recevoir un partage » fusionne ses changements avec les tiens.")
            }

            HStack {
                Button { NSWorkspace.shared.activateFileViewerSelecting([share.file]) } label: {
                    Label("Montrer dans le Finder", systemImage: "folder")
                }
                .buttonStyle(HushButtonStyle())
                Spacer()
                Button("OK") { dismiss() }
                    .buttonStyle(HushButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 480)
        .background(HushTheme.window)
    }

    private func bullet(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundColor(HushTheme.muted).frame(width: 14)
            Text(text).font(.system(size: 12)).foregroundColor(HushTheme.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The share file has been chosen: type the code, receive, see what happened.
struct ReceiveSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let file: URL
    @State private var code = ""
    @State private var problem: String?
    @State private var results: [Received]?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                CatMark(size: 34, mood: results == nil ? .idle : .wink)
                VStack(alignment: .leading, spacing: 2) {
                    Text(results == nil ? "Recevoir un partage" : "Partage reçu")
                        .font(.system(size: 17, weight: .bold)).foregroundColor(HushTheme.text)
                    Text(file.lastPathComponent).font(.system(size: 12)).foregroundColor(HushTheme.secondary).lineLimit(1)
                }
            }
            if let results {
                VStack(spacing: 8) {
                    ForEach(results) { r in
                        HStack(spacing: 10) {
                            Image(systemName: r.conflicts > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundColor(r.conflicts > 0 ? HushTheme.amber : HushTheme.green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.title).font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
                                Text(r.sentence).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                                if r.conflicts > 0 {
                                    Text("\(r.conflicts) conflit\(r.conflicts > 1 ? "s" : "") à trancher : vous avez modifié la même chose tous les deux.")
                                        .font(.system(size: 11.5)).foregroundColor(HushTheme.amber)
                                }
                            }
                            Spacer()
                            Button("Ouvrir") {
                                dismiss()
                                store.open(r.investigation)
                            }
                            .buttonStyle(HushButtonStyle())
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.04)))
                    }
                }
                HStack {
                    Spacer()
                    Button("OK") { dismiss() }.buttonStyle(HushButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HushLabel("Code du partage")
                    HushField(placeholder: "XXXX-XXXX-XXXX-XXXX-XXXX", text: $code)
                        .font(.system(size: 14, design: .monospaced))
                        .onSubmit(receive)
                    if let problem {
                        Text(problem).font(.system(size: 11.5)).foregroundColor(HushTheme.red)
                    } else {
                        Text("Majuscules, espaces et tirets n'ont pas d'importance.")
                            .font(.system(size: 11.5)).foregroundColor(HushTheme.muted)
                    }
                }
                Text("Une enquête nouvelle est ajoutée à ton coffre. Une enquête que tu as déjà est fusionnée : ses changements rejoignent les tiens, rien n'est effacé.")
                    .font(.system(size: 12)).foregroundColor(HushTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Annuler") { dismiss() }.buttonStyle(HushButtonStyle()).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(working ? "Réception…" : "Recevoir", action: receive)
                        .buttonStyle(HushButtonStyle(primary: true))
                        .keyboardShortcut(.defaultAction)
                        .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty || working)
                }
            }
        }
        .padding(22)
        .frame(width: 480)
        .background(HushTheme.window)
    }

    private func receive() {
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty, !working else { return }
        working = true
        problem = nil
        // let the button show "Réception…" before the key derivation runs
        DispatchQueue.main.async {
            do {
                let r = try store.receive(file, code: c)
                withAnimation(HushMotion.snap) { results = r }
            } catch let e as HushError where e.code == "bad_credentials" {
                problem = "Ce code n'ouvre pas ce partage. Vérifie-le avec la personne qui te l'a donné."
            } catch {
                problem = error.localizedDescription
            }
            working = false
        }
    }
}

/// Above the graph when a merge left choices to make.
struct ConflictBanner: View {
    let conflicts: [ConflictInfo]
    let open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(HushTheme.amber)
            Text(text).font(.system(size: 12, weight: .medium)).foregroundColor(HushTheme.text)
            Spacer()
            Button("Choisir", action: open).buttonStyle(HushButtonStyle(primary: true))
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(HushTheme.amber.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HushTheme.amber.opacity(0.35), lineWidth: 0.75))
    }

    private var text: String {
        let who = Set(conflicts.map(\.theirsAuthor)).sorted().joined(separator: ", ")
        let n = conflicts.count
        return "\(n) élément\(n > 1 ? "s" : "") modifié\(n > 1 ? "s" : "") des deux côtés (toi et \(who)) : choisis quelle version garder."
    }
}

/// Each conflicting item: the two versions side by side, keep mine or take theirs.
struct ConflictsSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let conflicts = store.current?.conflicts ?? []
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Conflits").font(.system(size: 17, weight: .bold)).foregroundColor(HushTheme.text)
                Spacer()
                Button("Fermer") { dismiss() }.buttonStyle(HushButtonStyle()).keyboardShortcut(.cancelAction)
            }
            Text("Vous avez modifié la même chose tous les deux. Ta version reste en place tant que tu n'as pas choisi ; l'autre est gardée dans l'historique quoi qu'il arrive.")
                .font(.system(size: 12)).foregroundColor(HushTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if conflicts.isEmpty {
                EmptyState(title: "Tout est tranché", detail: "Il n'y a plus de conflit dans cette enquête.", mood: .wink)
                    .frame(height: 200)
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(conflicts) { c in ConflictCard(conflict: c) }
                    }
                }
            }
        }
        .padding(22)
        .frame(width: 620, height: 520)
        .background(HushTheme.window)
    }
}

private struct ConflictCard: View {
    @EnvironmentObject var store: VaultStore
    let conflict: ConflictInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: conflict.ours.symbol).foregroundColor(conflict.ours.tint)
                Text(conflict.ours.title).font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text).lineLimit(1)
            }
            ForEach(conflict.fields, id: \.self) { f in
                VStack(alignment: .leading, spacing: 6) {
                    HushLabel(FieldNames.label(f))
                    HStack(alignment: .top, spacing: 8) {
                        side("Ta version", FieldNames.value(f, of: conflict.ours), HushTheme.accent)
                        side("Version de \(conflict.theirsAuthor)", FieldNames.value(f, of: conflict.theirs), HushTheme.amber)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Garder la mienne") { store.resolveConflict(conflict.item, takeTheirs: false) }
                    .buttonStyle(HushButtonStyle())
                Button("Prendre celle de \(conflict.theirsAuthor)") { store.resolveConflict(conflict.item, takeTheirs: true) }
                    .buttonStyle(HushButtonStyle(primary: true))
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
    }

    private func side(_ title: String, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10.5, weight: .semibold)).foregroundColor(tint)
            Text(value).font(.system(size: 12)).foregroundColor(HushTheme.text)
                .lineLimit(8).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.07)))
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
