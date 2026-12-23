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
            // the home page is the list of investigations, full width, without the sidebar
            if store.page != .home {
                Sidebar()
                    .frame(width: Sidebar.width - 1)
                    // it lies over the graph, whose clicks stop here
                    .background(Color.black.opacity(0.001))
                    .padding(.trailing, 1)
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(store.onBoard ? Color.clear : HushTheme.line).frame(width: 1)
                    }
                    .zIndex(1)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            Group {
                switch store.page {
                case .home: HomePage()
                case .investigation: InvestigationPage()
                case .files: FilesPage()
                case .history: HistoryPage()
                case .trash: TrashPage()
                case .members: MembersPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea(edges: .top)
        .overlay(alignment: .bottom) { SyncToast() }
        .sheet(isPresented: $store.showSettings) { SettingsPage().environmentObject(store) }
        .sheet(item: $store.opened) { OpenedSheet(target: $0).environmentObject(store) }
        .animation(.easeOut(duration: 0.2), value: store.syncNote)
    }
}

struct Sidebar: View {
    static let width: CGFloat = 205

    @EnvironmentObject var store: VaultStore
    @State private var checkpointing = false
    @State private var shared: ShareReady?
    @State private var renaming: Renaming?

    private func share(_ data: InvestigationData) {
        guard let url = SharePanels.askDestination(title: data.tree.title),
              let code = store.share(data.tree.uuid, to: url) else { return }
        shared = ShareReady(title: data.tree.title, file: url, code: code)
    }

    private func statusMenu(_ data: InvestigationData) -> some View {
        Menu {
            ForEach(Status.allCases, id: \.self) { s in
                Button(s.label) { store.setStatus(s) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(data.tree.status.label).font(.system(size: 11.5, weight: .medium))
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundColor(HushTheme.text)
            .padding(.horizontal, 10).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                HushLogo(size: 22)
                VStack(alignment: .leading, spacing: 0) {
                    // the investigation's name; the vault's while none is open
                    Text(verbatim: store.current?.tree.title ?? store.meta?.name ?? "Hush")
                        .font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text).lineLimit(1)
                        .help(store.current?.tree.title ?? store.meta?.name ?? "Hush")
                    if let data = store.current {
                        Text(verbatim: data.counts).font(.system(size: 10.5)).foregroundColor(HushTheme.secondary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .help(data.tree.summary.isEmpty ? data.counts : data.tree.summary)
                            .padding(.vertical, 2)
                    }
                    HStack(spacing: 4) {
                        LockBadge(encrypted: store.meta?.encrypted ?? true)
                        Text(store.meta?.encrypted == false ? "Non chiffré" : "Chiffré")
                            .font(.system(size: 10.5)).foregroundColor(HushTheme.muted)
                    }
                }
                if let data = store.current {
                    Spacer(minLength: 0)
                    InvestigationMenu(rename: { renaming = Renaming(id: data.tree.uuid, title: data.tree.title) },
                                      share: { share(data) },
                                      delete: {
                                          if InvestigationActions.confirmDelete(data.tree.title) { store.deleteInvestigation(data.tree.uuid) }
                                      })
                }
            }
            .padding(.leading, 14).padding(.trailing, 8)
            .padding(.top, 40)
            .padding(.bottom, 10)
            if let data = store.current {
                statusMenu(data).padding(.horizontal, 12).padding(.bottom, 10)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    SidebarItem(title: tr("Retour"), symbol: "arrow.uturn.backward", selected: store.page == .home) { goHome() }

                    if store.currentInvestigation != nil || store.page == .files || store.page == .history || store.page == .trash || store.page == .members {
                        HushLabel("Cette enquête")
                            .padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 4)
                        SidebarItem(title: tr("Graphe"), symbol: "point.3.connected.trianglepath.dotted", selected: store.onBoard) {
                            if !store.onBoard, let inv = store.current?.tree.uuid { store.open(inv) }
                        }
                        SidebarItem(title: tr("Fichiers"), symbol: "folder", badge: badge(store.items.filter { $0.file != nil }.count), selected: store.page == .files) { store.page = .files }
                        SidebarItem(title: tr("Historique"), symbol: "clock.arrow.circlepath", badge: badge(store.history.count), selected: store.page == .history) { store.page = .history }
                        SidebarItem(title: tr("Corbeille"), symbol: "trash", badge: badge(store.current?.trash.count ?? 0), selected: store.page == .trash) { store.page = .trash }
                        SidebarItem(title: tr("Membres"), symbol: "person.2", dot: (store.membersData?.requests.isEmpty == false || store.membersData?.view.pending.isEmpty == false || store.membersData?.alerts.isEmpty == false) ? HushTheme.amber : nil, badge: badge(store.membersData?.view.members.filter { $0.status == "in" }.count ?? store.current?.tree.members.count ?? 0), selected: store.page == .members) { store.page = .members }

                        SidebarItem(title: tr("Point d'étape"), symbol: "flag", selected: false) { checkpointing = true }
                            .padding(.top, 14)
                            .help("Fige l'enquête avec un message, comme un commit")
                        if let data = store.current {
                            SidebarItem(title: tr("Partager"), symbol: "square.and.arrow.up", selected: false) { share(data) }
                                .help("Écrit cette enquête seule dans un fichier fermé par un code, pour la donner à quelqu'un")
                        }
                    }
                }
                .padding(.horizontal, 8)
            }

            Spacer(minLength: 0)
            SyncBar()
                .padding(.horizontal, 8)
            VStack(spacing: 2) {
                SidebarItem(title: tr("Réglages du coffre"), symbol: "gearshape", selected: store.showSettings) { store.showSettings = true }
                SidebarItem(title: tr("Verrouiller"), symbol: "lock", selected: false) { store.close() }
            }
            .padding(8)
        }
        .sheet(isPresented: $checkpointing) { CheckpointSheet() }
        .sheet(item: $shared) { ShareResultSheet(share: $0) }
        .sheet(item: $renaming) { RenameSheet(renaming: $0).environmentObject(store) }
    }

    private func badge(_ n: Int) -> String? { n > 0 ? "\(n)" : nil }

    private func goHome() {
        withAnimation(HushMotion.slide) {
            store.selection = nil
            store.selectedLink = nil
            store.opened = nil
            store.page = .home
        }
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
