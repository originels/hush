import SwiftUI

/// Which edge of the window the sidebar floats along.
enum SidebarSide: String, CaseIterable {
    case left, right

    /// Where reading starts, until one is chosen.
    static var natural: SidebarSide { appLayoutDirection == .rightToLeft ? .right : .left }

    var label: String { self == .left ? tr("À gauche") : tr("À droite") }

    /// Left and right are the window's own, whatever way the language reads.
    var edge: Edge.Set { self == SidebarSide.natural ? .leading : .trailing }
    var alignment: Alignment { self == SidebarSide.natural ? .leading : .trailing }
}

/// Where the sidebar stands and the room it takes. Hovering unfolds it over the page; kept
/// unfolded, the page makes room for it.
struct SidebarPlace: DynamicProperty {
    @AppStorage("sidebarSide") var side = SidebarSide.natural
    @AppStorage("sidebarPinned") var pinned = false

    static let folded: CGFloat = 54
    static let unfolded: CGFloat = 236
    static let margin: CGFloat = 10
    /// Where it is in the window, for the graph's mouse monitor.
    static var frame = CGRect.zero
    /// A panel is open beside it: the graph leaves the mouse to it.
    static var panelOpen = false

    var lane: CGFloat { Self.margin + (pinned ? Self.unfolded : Self.folded) }
    var left: CGFloat { side == .left ? lane : 0 }
    var right: CGFloat { side == .right ? lane : 0 }
}

/// The side and folding, for the sidebar's own menus and the settings.
struct SidebarOptions: View {
    private let place = SidebarPlace()

    var body: some View {
        Picker(selection: place.$side.animation(HushMotion.slide)) {
            ForEach(SidebarSide.allCases, id: \.self) { Text(verbatim: $0.label).tag($0) }
        } label: {
            Text("Barre latérale")
        }
        .pickerStyle(.inline)
        Toggle("Garder la barre dépliée", isOn: place.$pinned.animation(HushMotion.slide))
    }
}

/// A floating capsule: icons alone when folded, with their names when unfolded.
struct Sidebar: View {
    @EnvironmentObject var store: VaultStore
    @ObservedObject private var network = NetworkWatch.shared
    /// The panel beside it; the window closes it on a click elsewhere.
    @Binding var panel: SidebarPanel?
    private let place = SidebarPlace()
    @State private var hover = false
    @State private var hoverTask: Task<Void, Never>?
    /// The height a panel may take.
    @State private var room: CGFloat = 500

    private var open: Bool { place.pinned || hover || panel != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            separator
            SidebarRow(title: tr("Topologie"), symbol: "point.3.connected.trianglepath.dotted", open: open, selected: store.onBoard) {
                if !store.onBoard, let inv = store.current?.tree.uuid { store.open(inv) }
            }
            SidebarRow(title: tr("Cartographie"), symbol: "globe", open: open, selected: store.page == .places) { store.page = .places }
            SidebarRow(title: tr("Chronologie"), symbol: "calendar", open: open, selected: store.page == .timeline) { store.page = .timeline }
            SidebarRow(title: tr("Exploration"), symbol: "location.magnifyingglass", open: open, lit: store.exploring != nil) { store.exploring = Exploring() }
            SidebarRow(title: tr("Médiathèque"), symbol: "folder", badge: store.items.filter { $0.file != nil }.count, open: open, selected: store.page == .files) { store.page = .files }
            historyRow
            SidebarRow(title: tr("Corbeille"), symbol: "trash", badge: store.current?.trash.count ?? 0, open: open, lit: panel == .trash) { toggle(.trash) }
            SidebarRow(title: tr("Membres"), symbol: "person.2",
                       badge: store.membersData?.view.members.filter { $0.status == "in" }.count ?? store.current?.tree.members.count ?? 0,
                       alert: membersWaiting, open: open, lit: panel == .members) { toggle(.members) }
            separator
            Button { toggle(.tor) } label: {
                SidebarRowLabel(title: SyncLabel.title(store.syncPhase), note: SyncLabel.note(store), open: open, lit: panel == .tor) {
                    OnionMark(size: 16, color: SyncLabel.tint(store.syncPhase))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel([SyncLabel.title(store.syncPhase), SyncLabel.note(store)].compactMap { $0 }.joined(separator: ", "))
            accountRow
        }
        .padding(.vertical, 10)
        .padding(.horizontal, SidebarRowLabel<EmptyView>.inset)
        .frame(width: open ? SidebarPlace.unfolded : SidebarPlace.folded, alignment: .leading)
        .floating(shape)
        .contentShape(shape)
        .shadow(color: .black.opacity(0.5), radius: 18, y: 6)
        .onHover(perform: hovered)
        .contextMenu { SidebarOptions() }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
            SidebarPlace.frame = $0
            // the panels stand on its bottom edge, under the graph's toolbar
            room = $0.maxY - 66
        }
        .overlay(alignment: place.side.edge == .leading ? .bottomLeading : .bottomTrailing) {
            if let panel {
                Group {
                    switch panel {
                    case .account: AccountPanel(home: goHome, close: close)
                    case .tor: TorPanel(close: close)
                    case .history: HistoryPanel(room: room, close: close)
                    case .trash: TrashPanel(room: room, close: close)
                    case .members: MembersPanel(room: room, close: close)
                    }
                }
                .fixedSize()
                .padding(place.side.edge, SidebarPlace.unfolded + 8)
                .transition(.opacity)
            }
        }
        .animation(HushMotion.slide, value: open)
        .animation(.easeOut(duration: 0.12), value: panel)
        .onChange(of: panel) { _, p in SidebarPlace.panelOpen = p != nil }
        .onChange(of: store.page) { panel = nil }
        .onDisappear {
            SidebarPlace.panelOpen = false
            panel = nil
        }
    }

    /// The number of versions; in manual mode, what waits instead: drafts, to send, to take in.
    private var historyRow: some View {
        let m = store.manual.flatMap { $0.manual ? $0 : nil }
        let note = m.map { m in
            [m.pending > 0 ? "\(m.pending)" : nil,
             m.toSend.isEmpty ? nil : "↑\(m.toSend.count)",
             m.received == 0 ? nil : "↓\(m.received)"].compactMap { $0 }.joined(separator: "  ")
        } ?? ""
        return Button { toggle(.history) } label: {
            SidebarRowLabel(title: tr("Journal"), badge: note.isEmpty ? store.history.count : 0, note: note.isEmpty ? nil : note,
                            alert: (m?.received ?? 0) > 0, open: open, lit: panel == .history) {
                Image(systemName: "clock.arrow.circlepath")
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(note.isEmpty ? tr("Journal") : [tr("Journal"), tr("Changements"), note].joined(separator: " "))
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: SidebarPlace.folded / 2, style: .continuous) }

    private var membersWaiting: Bool {
        guard let m = store.membersData else { return false }
        return !m.requests.isEmpty || !m.view.pending.isEmpty || !m.alerts.isEmpty
    }

    private var separator: some View {
        Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
            .padding(.horizontal, 8).padding(.vertical, 6)
    }

    /// The investigation's name; the vault's while none is open.
    private var header: some View {
        let title = store.current?.tree.title ?? store.meta?.name ?? "Hush"
        return HStack(spacing: 0) {
            HushLogo(size: 21).frame(width: SidebarRowLabel<EmptyView>.height)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
                    .lineLimit(1).help(title)
                if let data = store.current {
                    Text(verbatim: data.counts).font(.system(size: 10.5)).foregroundColor(HushTheme.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .help(data.tree.summary.isEmpty ? data.counts : data.tree.summary)
                }
            }
            .padding(.leading, 8)
            Spacer(minLength: 10)
        }
        .modifier(Unfolding(open: open, height: 38))
        .allowsHitTesting(open)
    }

    /// Who is writing, in which vault; opens the panel beside the sidebar.
    private var accountRow: some View {
        let encrypted = store.meta?.encrypted ?? true
        return Button { toggle(.account) } label: {
            HStack(spacing: 0) {
                ProfilePhoto(size: 28)
                    .frame(width: SidebarRowLabel<EmptyView>.height)
                VStack(alignment: .leading, spacing: 1) {
                    Pseudo.text(store.myHandle).font(.system(size: 12.5, weight: .medium)).foregroundColor(HushTheme.text)
                    HStack(spacing: 4) {
                        LockBadge(encrypted: encrypted).scaleEffect(0.8)
                        Text(verbatim: encrypted ? store.meta?.name ?? "" : tr("Non chiffré"))
                            .font(.system(size: 10.5)).foregroundColor(encrypted ? HushTheme.secondary : HushTheme.amber)
                    }
                }
                .lineLimit(1)
                .padding(.leading, 8)
                Spacer(minLength: 4)
                Image(systemName: "chevron.forward").font(.system(size: 10, weight: .semibold)).foregroundColor(HushTheme.muted)
                    .padding(.trailing, 10)
            }
            .modifier(Unfolding(open: open, height: 40))
            .background(Capsule().fill(Color.white.opacity(panel == .account ? 0.09 : 0)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(store.myHandle)
        .padding(.top, 4)
    }

    /// A short wait, so that crossing it doesn't open it and slipping out doesn't close it.
    private func hovered(_ on: Bool) {
        hoverTask?.cancel()
        hoverTask = Task {
            try? await Task.sleep(for: .milliseconds(on ? 90 : 220))
            if !Task.isCancelled { hover = on }
        }
    }

    private func close() { panel = nil }
    private func toggle(_ p: SidebarPanel) { panel = panel == p ? nil : p }

    private func goHome() {
        withAnimation(HushMotion.slide) {
            store.selection = nil
            store.selectedLink = nil
            store.opened = nil
            store.page = .home
        }
    }
}

/// Laid out at its full width and cut down to the icon when folded, so nothing moves inside.
private struct Unfolding: ViewModifier {
    let open: Bool
    let height: CGFloat

    func body(content: Content) -> some View {
        let full = SidebarPlace.unfolded - 2 * SidebarRowLabel<EmptyView>.inset
        content
            .frame(width: full, height: height, alignment: .leading)
            .frame(width: open ? full : SidebarRowLabel<EmptyView>.height, alignment: .leading)
            .clipped()
            .contentShape(Rectangle())
    }
}

struct SidebarRowLabel<Icon: View>: View {
    static var height: CGFloat { 36 }
    static var inset: CGFloat { (SidebarPlace.folded - 36) / 2 }

    let title: String
    var badge = 0
    /// A few words at the end of the row.
    var note: String?
    var alert = false
    let open: Bool
    var selected = false
    /// Its panel is open.
    var lit = false
    @ViewBuilder let icon: () -> Icon
    @State private var hover = false

    var body: some View {
        HStack(spacing: 0) {
            icon()
                .font(.system(size: 14.5, weight: .regular))
                .overlay(alignment: .topTrailing) {
                    if alert { Circle().fill(HushTheme.amber).frame(width: 6, height: 6).offset(x: 4, y: -3) }
                }
                .frame(width: Self.height)
            Text(verbatim: title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.leading, 8)
            Spacer(minLength: 4)
            Group {
                if badge > 0 { Text(verbatim: "\(badge)").font(.system(size: 10.5, weight: .semibold)) }
                if let note { Text(verbatim: note).font(.system(size: 10.5, weight: .medium)).monospacedDigit().lineLimit(1) }
            }
            .opacity(0.65)
            .padding(.trailing, 12)
        }
        .foregroundColor(selected ? HushTheme.onPrimary : (hover ? HushTheme.text : HushTheme.sidebarIdle))
        .modifier(Unfolding(open: open, height: Self.height))
        .background(Capsule().fill(selected ? HushTheme.text : Color.white.opacity(lit ? 0.09 : hover ? 0.07 : 0)))
        .onHover { hover = $0 }
    }
}

private struct SidebarRow: View {
    let title: String
    let symbol: String
    var badge = 0
    var alert = false
    let open: Bool
    var selected = false
    var lit = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SidebarRowLabel(title: title, badge: badge, alert: alert, open: open, selected: selected, lit: lit) { Image(systemName: symbol) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
