import SwiftUI

struct RootView: View {
    @EnvironmentObject var store: VaultStore

    var body: some View {
        ZStack {
            HushTheme.window.ignoresSafeArea()
            if store.needsAccount {
                AccountStart()
            } else if store.isOpen {
                MainWindow()
            } else {
                WelcomeView()
            }
        }
        .sheet(isPresented: $store.showAccount) { AccountPage().environmentObject(store) }
        // a file opened from the Finder waits for the account
        .onReceive(NotificationCenter.default.publisher(for: .hushOpenURL)) { n in
            if store.needsAccount { store.waiting = n.object as? URL }
        }
        .alert("Hush", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: {
            Text(store.error ?? "")
        }
    }
}

/// The page, and the sidebar floating over one of its edges.
struct MainWindow: View {
    @EnvironmentObject var store: VaultStore
    private let place = SidebarPlace()
    @State private var panel: SidebarPanel?

    var body: some View {
        ZStack(alignment: place.side.alignment) {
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
            // the graph goes on behind the sidebar
            .padding(place.side.edge, store.page == .home || store.onBoard ? 0 : place.lane)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // the home page is the list of investigations, full width, without the sidebar
            if store.page != .home {
                // a click anywhere else closes the sidebar's panel
                if panel != nil {
                    Color.clear.contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onEnded { _ in panel = nil })
                        .zIndex(0.5)
                }
                Sidebar(panel: $panel)
                    // under the window's buttons
                    .padding(.top, 38).padding(.bottom, 10)
                    .padding(place.side.edge, SidebarPlace.margin)
                    .zIndex(1)
                    .transition(.move(edge: place.side.edge == .leading ? .leading : .trailing).combined(with: .opacity))
            }
        }
        .ignoresSafeArea(edges: .top)
        .overlay(alignment: .bottom) { SyncToast() }
        .sheet(isPresented: $store.showSettings) { SettingsPage().environmentObject(store) }
        .sheet(item: $store.opened) { OpenedSheet(target: $0).environmentObject(store) }
        .animation(.easeOut(duration: 0.2), value: store.syncNote)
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
