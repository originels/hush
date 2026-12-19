import SwiftUI
import AppKit

struct HomePage: View {
    @EnvironmentObject var store: VaultStore
    @State private var title = ""
    @State private var naming = false
    @State private var receiving: URL?
    @State private var joining = false
    @State private var shared: ShareReady?
    @State private var renaming: Renaming?

    var body: some View {
        PageFrame(title: "Bonjour \(store.identity?.name ?? store.author)", subtitle: subtitle, trailing: {
            HStack(spacing: 6) {
                Button {
                    joining = true
                } label: {
                    Label("Rejoindre", systemImage: "person.badge.plus")
                }
                .buttonStyle(HushButtonStyle())
                .help("Rejoindre une enquête avec une invitation reçue d'un membre")
                Button {
                    receiving = SharePanels.askShare()
                } label: {
                    Label("Recevoir un partage", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(HushButtonStyle())
                .help("Ajoute une enquête qu'on t'a partagée, ou fusionne ses changements avec la tienne")
                Button { store.showSettings = true } label: {
                    Label("Réglages du coffre", systemImage: "gearshape")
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
                    EmptyState(title: "Aucune enquête pour l'instant",
                               detail: "Une enquête rassemble tout ce que tu trouves sur un sujet : notes, liens, fichiers, entités, et les flèches qui les relient.",
                               symbol: "folder.badge.plus")
                        .frame(height: 220)
                    HStack(spacing: 8) {
                        HushField(placeholder: "Titre de la première enquête", text: $title)
                            .frame(width: 280)
                            .onSubmit(create)
                        Button("Créer", action: create).buttonStyle(HushButtonStyle(primary: true))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12)], spacing: 12) {
                        NewInvestigationCard(naming: $naming, title: $title, create: create)
                        ForEach(store.investigations) { inv in
                            InvestigationCard(inv: inv)
                                .overlay(alignment: .bottomTrailing) {
                                    InvestigationMenu(rename: { renaming = Renaming(id: inv.uuid, title: inv.title) },
                                                      share: { share(inv) },
                                                      delete: { confirmDelete(inv) })
                                        .padding(6)
                                }
                                .contextMenu {
                                    Button("Renommer…") { renaming = Renaming(id: inv.uuid, title: inv.title) }
                                    Button("Partager…") { share(inv) }
                                    Divider()
                                    Button("Supprimer l'enquête…", role: .destructive) { confirmDelete(inv) }
                                }
                        }
                    }
                }
            }
        }
        .sheet(item: $receiving) { ReceiveSheet(file: $0) }
        .sheet(isPresented: $joining) { JoinSheet() }
        .sheet(item: $shared) { ShareResultSheet(share: $0) }
        .sheet(item: $renaming) { RenameSheet(renaming: $0).environmentObject(store) }
        // the home page has no sidebar: the sync bar sits in the bottom-left corner
        .overlay(alignment: .bottomLeading) {
            SyncBar().frame(width: 230).padding(16)
        }
    }

    private var subtitle: String {
        let lock = store.meta?.encrypted == false ? "non chiffré" : "chiffré"
        return "\(store.meta?.name ?? "Hush") (\(lock)) · " + count
    }

    private var count: String {
        let open = store.investigations.filter { $0.status == .open }.count
        switch store.investigations.count {
        case 0: return "Ton coffre est prêt."
        case 1: return "1 enquête, \(open) en cours."
        default: return "\(store.investigations.count) enquêtes, \(open) en cours."
        }
    }

    private func create() {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        title = ""
        naming = false
        store.createInvestigation(t)
    }

    private func share(_ inv: InvSummary) {
        guard let url = SharePanels.askDestination(title: inv.title),
              let code = store.share(inv.uuid, to: url) else { return }
        shared = ShareReady(title: inv.title, file: url, code: code)
    }

    private func confirmDelete(_ inv: InvSummary) {
        if InvestigationActions.confirmDelete(inv.title) { store.deleteInvestigation(inv.uuid) }
    }
}

/// First tile of the grid: a dashed "+ Nouvelle enquête" that turns into a title field.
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
                    HushLabel("Nouvelle enquête")
                    HushField(placeholder: "Titre de l'enquête", text: $title)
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
                        Text("Nouvelle enquête").font(.system(size: 13, weight: .semibold))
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
                HStack {
                    Image(systemName: "magnifyingglass.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(inv.status == .open ? HushTheme.accent : HushTheme.muted)
                    Spacer()
                    Text(inv.status.label)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(HushTheme.secondary)
                        .padding(.horizontal, 7).frame(height: 18)
                        .background(Capsule().fill(Color.white.opacity(0.06)))
                }
                Text(inv.title)
                    .font(.system(size: 14, weight: .semibold)).foregroundColor(HushTheme.text)
                    .lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text("Version \(inv.head.prefix(7))")
                    .font(.system(size: 10.5, design: .monospaced)).foregroundColor(HushTheme.muted)
            }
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
