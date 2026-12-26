import AppKit
import SwiftUI

/// What the clicks on a card open on the pages that are not the graph: one shows its details, two change it, and the
/// other button of the mouse opens its menu.
@MainActor
final class CardDesk: ObservableObject {
    struct Notice {
        let text: String
        var item: UUID?
    }

    /// The card whose details are shown, and whether its tags are being written.
    @Published private(set) var item: UUID?
    @Published private(set) var writing = false
    /// In the window.
    @Published var menu: GraphMenuRequest?
    @Published var looking: UUID?
    @Published var notice: Notice?
    /// Where the details are in the window: they scroll by themselves.
    @Published var frame = CGRect.zero

    /// One click or two.
    func click(_ u: UUID, _ store: VaultStore) {
        if (NSApp.currentEvent?.clickCount ?? 1) > 1 { return store.openItem(u) }
        store.selection = u
        read(u)
    }

    func read(_ u: UUID, writing: Bool = false) {
        withAnimation(HushMotion.snap) { (item, self.writing) = (u, writing) }
    }

    func ask(_ u: UUID, at p: CGPoint, _ store: VaultStore) {
        store.selection = u
        menu = GraphMenuRequest(at: p, item: u)
    }

    func close() {
        guard item != nil else { return }
        withAnimation(HushMotion.snap) { item = nil }
    }

    func say(_ text: String, _ item: UUID? = nil) { notice = Notice(text: text, item: item) }

    /// Escape closes what was opened last.
    func escape() -> Bool {
        if Viewer.shared.large != nil { withAnimation(HushMotion.snap) { Viewer.shared.large = nil } } else if menu != nil { menu = nil } else if looking != nil { withAnimation(HushMotion.snap) { looking = nil } } else if item != nil { close() } else { return false }
        return true
    }
}

/// The details of the card that was clicked.
struct CardDetails: View {
    @EnvironmentObject var store: VaultStore
    @ObservedObject var desk: CardDesk
    /// It may come over the card that was clicked: a second click still goes to the card.
    @State private var ready = false

    var body: some View {
        ZStack {
            if let u = desk.item, let i = store.item(u) {
                GraphDetails(item: i, writing: desk.writing) { desk.read($0) } close: { desk.close() }
                    .id("\(u)\(desk.writing)")
                    .transition(.opacity)
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { desk.frame = $0 }
        .allowsHitTesting(ready)
        .task(id: desk.item == nil) {
            ready = false
            guard desk.item != nil else { return }
            try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
            ready = !Task.isCancelled
        }
    }
}

/// The menu of a card, the large preview of its file, and what is said once it is done, over a page.
struct CardMenus: ViewModifier {
    @EnvironmentObject var store: VaultStore
    @ObservedObject var desk: CardDesk
    private let side = SidebarPlace()

    func body(content: Content) -> some View {
        content
            .overlay { GeometryReader { menu(in: $0) } }
            .overlay {
                if let u = desk.looking, let i = store.item(u) {
                    QuickLookOverlay(files: [i], current: $desk.looking, beside: (side.left, side.right))
                }
            }
            .overlay(alignment: .top) {
                if let n = desk.notice {
                    GraphNotice(text: n.text, action: n.item.map { u in (tr("Ouvrir"), { desk.notice = nil; store.openItem(u) }) }) { desk.notice = nil }
                        .padding(.top, 70)
                        .task(id: n.text) {
                            try? await Task.sleep(for: .seconds(4))
                            if !Task.isCancelled { desk.notice = nil }
                        }
                }
            }
            .background {
                if desk.menu != nil || desk.looking != nil || desk.item != nil {
                    PreviewKeys { key in
                        if key == KeyCode.space, desk.looking != nil { return desk.escape() }
                        return key == KeyCode.escape && desk.escape()
                    }
                }
            }
    }

    @ViewBuilder private func menu(in g: GeometryProxy) -> some View {
        if let m = desk.menu, let i = store.item(m.item) {
            let page = g.frame(in: .global)
            ZStack(alignment: .topLeading) {
                // a click anywhere else closes the menu
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onEnded { _ in desk.menu = nil })
                GraphMenuPanel(kicker: i.shownType, title: i.title, groups: lines(i), at: CGPoint(x: m.at.x - page.minX, y: m.at.y - page.minY),
                               room: CGSize(width: page.width - side.right, height: page.height), color: i.color,
                               paint: { store.update(i.uuid, ["color": $0]) }) { desk.menu = nil }
                    .environment(\.layoutDirection, appLayoutDirection)
                    .id(m.id)
            }
            .coordinateSpace(name: "graph")
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    /// The menu the card has on the graph, without what only makes sense there.
    private func lines(_ i: Item) -> [[GraphMenuEntry]] {
        let u = i.uuid
        var first = [GraphMenuEntry(title: tr("Modifier"), symbol: "pencil") { store.openItem(u) }]
        if i.file != nil {
            first += [
                GraphMenuEntry(title: tr("Aperçu"), symbol: "eye") { withAnimation(HushMotion.snap) { desk.looking = u } },
                GraphMenuEntry(title: tr("Ouvrir le fichier"), symbol: "doc") { store.preview(i) },
                GraphMenuEntry(title: tr("Exporter…"), symbol: "square.and.arrow.up") { store.export(i) },
            ]
        }
        if let s = i.url, let url = URL(string: s), url.scheme != nil {
            first.append(GraphMenuEntry(title: tr("Voir le site ici, par Tor"), symbol: "arrow.up.forward.square") {
                guard let link = WebLink(url.absoluteString, expected: true) else { return }
                Viewer.shared.visit(u, "", link, store)
                desk.read(u)
            })
        }
        first += [
            GraphMenuEntry(title: tr("Style"), symbol: "paintpalette", colors: true),
            GraphMenuEntry(title: tr("Afficher les détails"), symbol: "sidebar.right") { desk.read(u) },
            GraphMenuEntry(title: tr("Voir sur le graphe"), symbol: "scope") {
                if let inv = store.currentInvestigation { store.open(inv); store.toShow = u }
            },
            GraphMenuEntry(title: tr("Étiquettes et notes"), symbol: "tag") { desk.read(u, writing: true) },
            GraphMenuEntry(title: tr("Copier le nom"), symbol: "square.on.square") { copy(i.title, tr("Nom copié")) },
        ]
        // a file's content is not text to copy
        if i.file == nil { first.append(GraphMenuEntry(title: tr("Copier le contenu"), symbol: "doc.on.clipboard") { copy(i.asText, tr("Contenu copié")) }) }
        var second: [GraphMenuEntry] = []
        if i.file != nil {
            let on = store.isSpoiler(u)
            if on, !store.isCovered(u) { second.append(GraphMenuEntry(title: tr("Flouter à nouveau"), symbol: "drop") { store.revealed.remove(u) }) }
            second.append(GraphMenuEntry(title: on ? tr("Retirer le spoiler") : tr("Mettre en spoiler"), symbol: on ? "drop.fill" : "drop") { store.setSpoiler(u, !on) })
        }
        second += [
            GraphMenuEntry(title: tr("Ajouter au rapport"), symbol: "doc.badge.plus", disabled: store.current?.tree.report == u) {
                // under all the cards, when there is no report yet
                let all = (store.current?.tree.layout ?? [:]).values, x = all.map(\.x).min() ?? 0, y = (all.map(\.y).max() ?? 0) + 200
                if let r = store.addToReport(i, at: CGPoint(x: x, y: y)) { desk.say(tr("Ajouté au rapport"), r) }
            },
            GraphMenuEntry(title: i.starred == true ? tr("Retirer des favoris") : tr("Mettre en favori"), symbol: i.starred == true ? "bookmark.fill" : "bookmark") {
                store.update(u, ["starred": !(i.starred ?? false)])
            },
        ]
        return [first, second, [GraphMenuEntry(title: tr("Mettre à la corbeille"), symbol: "trash", danger: true) { store.delete(u) }]]
    }

    private func copy(_ text: String, _ said: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        desk.say(said)
    }
}

/// The other button of the mouse, or a click with Control, over a view: SwiftUI only has its own menus for it. Every other click goes through.
struct RightClick: NSViewRepresentable {
    /// Where, in the view and in the window, both from the top left.
    let act: (CGPoint, CGPoint) -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ v: Catcher, context: Context) { v.act = act }

    final class Catcher: NSView {
        var act: ((CGPoint, CGPoint) -> Void)?
        override var isFlipped: Bool { true }

        override func hitTest(_ p: NSPoint) -> NSView? {
            guard let e = NSApp.currentEvent, Self.isRight(e) else { return nil }
            return super.hitTest(p)
        }
        override func rightMouseDown(with e: NSEvent) { tell(e) }
        override func mouseDown(with e: NSEvent) { if Self.isRight(e) { tell(e) } else { super.mouseDown(with: e) } }

        private static func isRight(_ e: NSEvent) -> Bool {
            e.type == .rightMouseDown || e.type == .leftMouseDown && e.modifierFlags.contains(.control)
        }
        private func tell(_ e: NSEvent) {
            let p = e.locationInWindow
            act?(convert(p, from: nil), CGPoint(x: p.x, y: (window?.contentView?.bounds.height ?? 0) - p.y))
        }
    }
}
