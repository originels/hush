import SwiftUI
import AppKit

struct HomePage: View {
    @EnvironmentObject var store: VaultStore
    @State private var title = ""
    @State private var naming = false
    @State private var adding = false
    @State private var sheet: ProjectSheet?

    var body: some View {
        PageFrame(title: tr("Bonjour \(store.identity?.name ?? store.author)"), subtitle: subtitle, trailing: {
            HStack(spacing: 6) {
                Button { adding = true } label: {
                    Label("Ajouter un projet", systemImage: "tray.and.arrow.down")
                }
                .buttonStyle(HushButtonStyle())
                .help("Avec un fichier reçu, ta sauvegarde ou une invitation")
                Button { store.showSettings = true } label: {
                    Label("Réglages", systemImage: "gearshape")
                }
                .buttonStyle(HushButtonStyle())
                Button { store.close() } label: {
                    Label("Verrouiller", systemImage: "lock")
                }
                .buttonStyle(HushButtonStyle())
            }
        }) {
            if store.investigations.isEmpty {
                VStack(spacing: 18) {
                    EmptyState(title: "Aucun projet pour l'instant",
                               detail: "Un projet rassemble tout ce que tu trouves sur un sujet : notes, liens, fichiers, entités, et les flèches qui les relient.",
                               symbol: "folder.badge.plus")
                        .frame(height: 220)
                    HStack(spacing: 8) {
                        HushField(placeholder: "Titre du premier projet", text: $title)
                            .frame(width: 280)
                            .onSubmit(create)
                        Button("Créer", action: create).buttonStyle(HushButtonStyle(primary: true))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    ForEach(store.copies.filter { $0.ahead && $0.into != nil }) { copy in
                        MergeOffer(copy: copy, title: title(of: copy)) { sheet = .merge(copy) }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12)], spacing: 12) {
                        NewInvestigationCard(naming: $naming, title: $title, create: create)
                        ForEach(store.investigations) { inv in
                            InvestigationCard(inv: inv)
                                .overlay(alignment: .bottomTrailing) {
                                    InvestigationMenu(id: inv.uuid, title: inv.title, sheet: $sheet)
                                        .padding(6)
                                }
                                .contextMenu { ProjectMenuItems(id: inv.uuid, title: inv.title, sheet: $sheet) }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $adding) { AddProjectSheet().environmentObject(store) }
        .projectSheets($sheet, store)
    }

    private var subtitle: String {
        let lock = store.meta?.encrypted == false ? tr("non chiffré") : tr("chiffré")
        return "\(store.meta?.name ?? "Hush") (\(lock)) · " + count
    }

    private var count: String {
        switch store.investigations.count {
        case 0: return tr("Ton coffre est prêt.")
        default: return tr("\(store.investigations.count) projets.")
        }
    }

    private func create() {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        title = ""
        naming = false
        store.createInvestigation(t)
    }

    private func title(of copy: CopyInfo) -> String {
        store.investigations.first { $0.uuid == copy.investigation }?.title ?? ""
    }
}

/// First tile of the grid: a dashed "+ Nouveau projet" that turns into a title field.
private struct NewInvestigationCard: View {
    @Binding var naming: Bool
    @Binding var title: String
    let create: () -> Void
    @State private var hover = false
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if naming {
                VStack(alignment: .leading, spacing: 10) {
                    HushLabel("Nouveau projet")
                    HushField(placeholder: "Titre du projet", text: $title)
                        .focused($focused)
                        .onSubmit(create)
                        .onExitCommand { naming = false; title = "" }
                    Spacer(minLength: 0)
                    HStack {
                        Button("Annuler") { naming = false; title = "" }.buttonStyle(HushButtonStyle())
                        Spacer()
                        Button("Créer", action: create).buttonStyle(HushButtonStyle(primary: true))
                    }
                }
                .padding(14)
                .onAppear { focused = true }
            } else {
                Button { withAnimation(HushMotion.snap) { naming = true } } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "plus").font(.system(size: 18, weight: .semibold))
                        Text("Nouveau projet").font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundColor(hover ? HushTheme.text : HushTheme.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { h in withAnimation(HushMotion.snap) { hover = h } }
                .keyboardShortcut("n", modifiers: .command)
            }
        }
        .frame(height: 128)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(naming ? 0.04 : (hover ? 0.03 : 0))))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.white.opacity(naming || hover ? 0.18 : 0.1), style: StrokeStyle(lineWidth: 1, dash: naming ? [] : [5, 4])))
    }
}

private struct InvestigationCard: View {
    @EnvironmentObject var store: VaultStore
    let inv: InvSummary
    @State private var hover = false

    var body: some View {
        Button { store.open(inv.uuid) } label: {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "magnifyingglass.circle.fill")
                    .font(.system(size: 18))
                    .foregroundColor(HushTheme.accent)
                Text(inv.title)
                    .font(.system(size: 14, weight: .semibold)).foregroundColor(HushTheme.text)
                    .lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Text("Version \(String(inv.head.prefix(7)))")
                        .font(.system(size: 10.5, design: .monospaced)).foregroundColor(HushTheme.muted)
                    if store.copies.contains(where: { $0.investigation == inv.uuid }) {
                        Label("Ma copie", systemImage: "doc.on.doc").font(.system(size: 10.5)).foregroundColor(HushTheme.secondary)
                            .help("Ta copie d'un projet reçu en fichier : elle est à toi, à part de l'original.")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .frame(height: 128)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(hover ? 0.05 : 0.025)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(hover ? 0.14 : 0.08), lineWidth: 0.75))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(HushMotion.snap) { hover = h } }
    }
}
