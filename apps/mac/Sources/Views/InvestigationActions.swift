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
            Text("Renommer l'enquête").font(.system(size: 17, weight: .bold)).foregroundColor(HushTheme.text)
            HushField(placeholder: "Titre de l'enquête", text: $title)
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
        a.informativeText = tr("L'enquête disparaît de ce coffre. Les autres membres gardent leur copie, et tu ne recevras plus ses mises à jour. Son contenu reste dans le fichier jusqu'au prochain ménage.")
        a.addButton(withTitle: tr("Supprimer"))
        a.addButton(withTitle: tr("Annuler"))
        a.buttons.first?.hasDestructiveAction = true
        return a.runModal() == .alertFirstButtonReturn
    }
}

/// The "…" button: rename, share, delete.
struct InvestigationMenu: View {
    let rename: () -> Void
    let share: () -> Void
    let delete: () -> Void

    var body: some View {
        Menu {
            Button { rename() } label: { Label("Renommer…", systemImage: "pencil") }
            Button { share() } label: { Label("Partager…", systemImage: "square.and.arrow.up") }
            Divider()
            Button(role: .destructive) { delete() } label: { Label("Supprimer l'enquête…", systemImage: "trash") }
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
        .help("Renommer, partager ou supprimer l'enquête")
    }
}
