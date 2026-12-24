import AppKit
import SwiftUI

/// An investigation being renamed: which one, and its title before.
struct Renaming: Identifiable {
    let id: UUID
    let title: String
}

/// Asks for a new title. Enter saves, Escape cancels.
struct RenameSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let renaming: Renaming
    @State private var title = ""
    @FocusState private var focused: Bool

    private var clean: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Renommer le projet").font(.system(size: 17, weight: .bold)).foregroundColor(HushTheme.text)
            HushField(placeholder: "Titre du projet", text: $title)
                .focused($focused)
                .onSubmit(save)
            Text("Le nouveau nom est gardé dans l'historique et arrive chez les autres membres à la prochaine synchro.")
                .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }
                    .buttonStyle(HushButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Renommer", action: save)
                    .buttonStyle(HushButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(clean.isEmpty || clean == renaming.title)
            }
        }
        .padding(22)
        .frame(width: 420)
        .background(HushTheme.window)
        .onAppear {
            title = renaming.title
            focused = true
        }
    }

    private func save() {
        guard !clean.isEmpty, clean != renaming.title else { return }
        store.renameInvestigation(renaming.id, to: clean)
        dismiss()
    }
}

enum InvestigationActions {
    /// Asks before taking an investigation out of the vault.
    static func confirmDelete(_ title: String) -> Bool {
        let a = NSAlert()
        a.messageText = tr("Supprimer « \(title) » ?")
        a.informativeText = tr("Le projet disparaît de ce coffre. Les autres membres gardent leur copie, et tu ne recevras plus ses mises à jour. Son contenu reste dans le fichier jusqu'au prochain ménage.")
        a.addButton(withTitle: tr("Supprimer"))
        a.addButton(withTitle: tr("Annuler"))
        a.buttons.first?.hasDestructiveAction = true
        return a.runModal() == .alertFirstButtonReturn
    }
}

/// What a project's menu opens.
enum ProjectSheet: Identifiable {
    case rename(Renaming), share(UUID), backUp(UUID), merge(CopyInfo)

    var id: String {
        switch self {
        case .rename(let r): "rename-\(r.id)"
        case .share(let u): "share-\(u)"
        case .backUp(let u): "backup-\(u)"
        case .merge(let c): "merge-\(c.id)"
        }
    }
}

extension View {
    func projectSheets(_ sheet: Binding<ProjectSheet?>, _ store: VaultStore) -> some View {
        self.sheet(item: sheet) { s in
            Group {
                switch s {
                case .rename(let r): RenameSheet(renaming: r)
                case .share(let u): ShareSheet(first: [u])
                case .backUp(let u): BackupSheet(first: [u])
                case .merge(let c): MergeSheet(copy: c)
                }
            }
            .environmentObject(store)
        }
    }
}

/// A project's menu, under its "…" button or a right click.
struct ProjectMenuItems: View {
    @EnvironmentObject var store: VaultStore
    let id: UUID
    let title: String
    @Binding var sheet: ProjectSheet?

    var body: some View {
        Button { sheet = .rename(Renaming(id: id, title: title)) } label: { Label("Renommer…", systemImage: "pencil") }
        Button { sheet = .share(id) } label: { Label("Partager…", systemImage: "square.and.arrow.up") }
        Button { sheet = .backUp(id) } label: { Label("Sauvegarder…", systemImage: "externaldrive") }
        if let c = store.copies.first(where: { $0.investigation == id }), c.into != nil {
            Button { sheet = .merge(c) } label: { Label("Fusionner dans l'original…", systemImage: "arrow.triangle.merge") }
        }
        Divider()
        Button(role: .destructive) {
            if InvestigationActions.confirmDelete(title) { store.deleteInvestigation(id) }
        } label: { Label("Supprimer le projet…", systemImage: "trash") }
    }
}

/// The "…" button.
struct InvestigationMenu: View {
    let id: UUID
    let title: String
    @Binding var sheet: ProjectSheet?

    var body: some View {
        Menu {
            ProjectMenuItems(id: id, title: title, sheet: $sheet)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(HushTheme.secondary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Renommer, partager, sauvegarder ou supprimer le projet")
    }
}
