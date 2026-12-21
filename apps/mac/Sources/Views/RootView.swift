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
                    .frame(width: 204)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                Rectangle().fill(HushTheme.line).frame(width: 1)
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
    @EnvironmentObject var store: VaultStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                HushLogo(size: 22)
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
                    SidebarItem(title: tr("Retour"), symbol: "arrow.uturn.backward", selected: store.page == .home) { goHome() }

                    if store.currentInvestigation != nil || store.page == .files || store.page == .history || store.page == .trash || store.page == .members {
                        HushLabel("Cette enquête")
                            .padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 4)
                        SidebarItem(title: tr("Graphe"), symbol: "point.3.connected.trianglepath.dotted", selected: store.currentInvestigation != nil) {
                            if let inv = store.current?.tree.uuid {
                                store.tab = .graph
                                store.open(inv)
                            }
                        }
                        SidebarItem(title: tr("Fichiers"), symbol: "folder", badge: badge(store.items.filter { $0.file != nil }.count), selected: store.page == .files) { store.page = .files }
                        SidebarItem(title: tr("Historique"), symbol: "clock.arrow.circlepath", badge: badge(store.history.count), selected: store.page == .history) { store.page = .history }
                        SidebarItem(title: tr("Corbeille"), symbol: "trash", badge: badge(store.current?.trash.count ?? 0), selected: store.page == .trash) { store.page = .trash }
                        SidebarItem(title: tr("Membres"), symbol: "person.2", dot: (store.membersData?.requests.isEmpty == false || store.membersData?.view.pending.isEmpty == false || store.membersData?.alerts.isEmpty == false) ? HushTheme.amber : nil, badge: badge(store.membersData?.view.members.filter { $0.status == "in" }.count ?? store.current?.tree.members.count ?? 0), selected: store.page == .members) { store.page = .members }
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
