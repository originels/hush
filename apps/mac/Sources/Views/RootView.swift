import SwiftUI

struct RootView: View {
    @EnvironmentObject var store: VaultStore

    var body: some View {
        ZStack {
            HushTheme.window.ignoresSafeArea()
            if store.isOpen {
                MainWindow()
            } else {
                WelcomeView()
            }
        }
        .alert("Hush", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: {
            Text(store.error ?? "")
        }
    }
}

/// Nook Hub's layout: 204 pt sidebar, a hairline, the page (docs/DESIGN.md §3).
struct MainWindow: View {
    @EnvironmentObject var store: VaultStore

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: 204)
            Rectangle().fill(HushTheme.line).frame(width: 1)
            Group {
                switch store.page {
                case .home: HomePage()
                case .investigation: InvestigationPage()
                case .files: FilesPage()
                case .history: HistoryPage()
                case .trash: TrashPage()
                case .settings: SettingsPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea(edges: .top)
    }
}

struct Sidebar: View {
    @EnvironmentObject var store: VaultStore
    @State private var naming = false
    @State private var newTitle = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                CatMark(size: 26, mood: .wink, showsCoin: false)
                VStack(alignment: .leading, spacing: 0) {
                    Text(store.meta?.name ?? "Hush")
                        .font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text).lineLimit(1)
                    HStack(spacing: 4) {
                        LockBadge(encrypted: store.meta?.encrypted ?? true)
                        Text(store.meta?.encrypted == false ? "Non chiffré" : "Chiffré")
                            .font(.system(size: 10.5)).foregroundColor(HushTheme.muted)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 40)
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    SidebarItem(title: "Accueil", symbol: "house", selected: store.page == .home) { store.page = .home }

                    HStack {
                        HushLabel("Enquêtes")
                        Spacer()
                        Button { naming = true } label: {
                            Image(systemName: "plus").font(.system(size: 10.5, weight: .bold)).foregroundColor(HushTheme.muted)
                        }
                        .buttonStyle(.plain)
                        .help("Nouvelle enquête")
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 14)
                    .padding(.bottom, 4)

                    if naming {
                        HushField(placeholder: "Titre de l'enquête", text: $newTitle)
                            .onSubmit(createInvestigation)
                            .onExitCommand { naming = false; newTitle = "" }
                            .padding(.bottom, 4)
                    }

                    ForEach(store.investigations) { inv in
                        SidebarItem(title: inv.title, dot: color(inv.status), selected: store.page == .investigation(inv.uuid)) {
                            store.open(inv.uuid)
                        }
                        .contextMenu {
                            Button("Supprimer l'enquête…", role: .destructive) { confirmDelete(inv) }
                        }
                    }

                    if store.currentInvestigation != nil || store.page == .files || store.page == .history || store.page == .trash {
                        HushLabel("Cette enquête")
                            .padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 4)
                        SidebarItem(title: "Fichiers", symbol: "folder", badge: badge(store.items.filter { $0.file != nil }.count), selected: store.page == .files) { store.page = .files }
                        SidebarItem(title: "Historique", symbol: "clock.arrow.circlepath", badge: badge(store.history.count), selected: store.page == .history) { store.page = .history }
                        SidebarItem(title: "Corbeille", symbol: "trash", badge: badge(store.current?.trash.count ?? 0), selected: store.page == .trash) { store.page = .trash }
                    }
                }
                .padding(.horizontal, 8)
            }

            Spacer(minLength: 0)
            VStack(spacing: 2) {
                SidebarItem(title: "Réglages du coffre", symbol: "gearshape", selected: store.page == .settings) { store.page = .settings }
                SidebarItem(title: "Verrouiller", symbol: "lock", selected: false) { store.close() }
            }
            .padding(8)
        }
    }

    private func badge(_ n: Int) -> String? { n > 0 ? "\(n)" : nil }

    private func color(_ s: Status) -> Color {
        switch s {
        case .open: HushTheme.accent
        case .paused: HushTheme.amber
        case .closed: HushTheme.muted
        }
    }

    private func createInvestigation() {
        let t = newTitle.trimmingCharacters(in: .whitespaces)
        naming = false
        newTitle = ""
        if !t.isEmpty { store.createInvestigation(t) }
    }

    private func confirmDelete(_ inv: InvSummary) {
        let a = NSAlert()
        a.messageText = "Supprimer « \(inv.title) » ?"
        a.informativeText = "L'enquête disparaît de la liste. Son contenu reste dans le fichier jusqu'au prochain ménage."
        a.addButton(withTitle: "Supprimer")
        a.addButton(withTitle: "Annuler")
        a.buttons.first?.hasDestructiveAction = true
        if a.runModal() == .alertFirstButtonReturn { store.deleteInvestigation(inv.uuid) }
    }
}

/// The page frame: hero on top, content under it, 20 pt margins.
struct PageFrame<Content: View, Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HushHero(title: title, subtitle: subtitle, trailing: trailing)
            content()
        }
        .padding(.horizontal, 20)
        .padding(.top, 34)
        .padding(.bottom, 20)
    }
}

extension PageFrame where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = { EmptyView() }
        self.content = content
    }
}
