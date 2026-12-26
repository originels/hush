import SwiftUI

/// What the panel of a card shows at its top: the map of one of its places, or the site of one of its links, through Tor.
/// Nothing of it is kept.
@MainActor final class Viewer: ObservableObject {
    static let shared = Viewer()

    enum Large {
        case map(Item, Sight), site(Site)
    }

    /// The card it was asked for, and the line.
    @Published private(set) var card: UUID?
    @Published private(set) var line: String?
    @Published private(set) var site: Site?
    @Published var large: Large?
    private weak var store: VaultStore?

    /// The line that was chosen. None: the map is closed, as it is at first.
    func sight(_ item: Item, _ all: [Sight]) -> Sight? {
        card == item.uuid ? all.first { $0.canShow && $0.line == line } : nil
    }

    func look(_ u: UUID, _ l: String) {
        close()
        (card, line) = (u, l)
    }

    /// Only a click on a link comes here: no site is asked for by itself.
    func visit(_ u: UUID, _ l: String, _ link: WebLink, _ store: VaultStore) {
        if shows(u, l), site?.link == link { return }
        close()
        self.store = store
        (card, line, site) = (u, l, Site(link, store))
    }

    func shows(_ u: UUID, _ l: String) -> Bool { site != nil && card == u && line == l }

    func leave() {
        close()
        (card, line, large) = (nil, nil, nil)
    }

    private func close() {
        guard let s = site else { return }
        s.close()
        site = nil
        store?.closePassage()
    }
}

/// The large map or the large site, over the whole page.
struct LargeView: ViewModifier {
    @ObservedObject private var viewer = Viewer.shared
    private let side = SidebarPlace()

    func body(content: Content) -> some View {
        content.overlay {
            Group {
                switch viewer.large {
                case .map(let i, let s): SightWindow(sight: s, item: i, beside: (side.left, side.right), close: close)
                case .site(let s): SiteWindow(site: s, beside: (side.left, side.right), close: close)
                case nil: EmptyView()
                }
            }
            .background {
                if viewer.large != nil {
                    PreviewKeys { key in
                        guard key == KeyCode.escape else { return false }
                        close()
                        return true
                    }
                }
            }
        }
    }

    private func close() { withAnimation(HushMotion.snap) { viewer.large = nil } }
}

/// A preview that opens large.
struct Enlarge: ViewModifier {
    let act: () -> Void

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .pointerStyle(.link)
            .onTapGesture { withAnimation(HushMotion.snap, act) }
            .help(tr("Ouvrir en grand"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, act)
    }
}

/// A link in a form: its site is seen over the form, through Tor.
struct TorLink<Label: View>: View {
    let link: WebLink
    @ViewBuilder let label: (@escaping () -> Void) -> Label
    @EnvironmentObject private var store: VaultStore
    @State private var site: Site?

    var body: some View {
        label { site = Site(link, store) }
            .sheet(isPresented: Binding { site != nil } set: { if !$0 { leave() } }) {
                if let site {
                    SiteWindow(site: site, margin: 0, close: leave).environmentObject(store)
                        .frame(minWidth: 900, idealWidth: 1120, minHeight: 600, idealHeight: 740).background(Color.black)
                }
            }
    }

    private func leave() {
        guard let s = site else { return }
        site = nil
        s.close()
        if Viewer.shared.site == nil { store.closePassage() }
    }
}

/// At the end of a line that names a place: shows its map over the panel.
struct PinButton: View {
    let on: Bool
    let size: CGFloat
    /// A second click closes the map.
    var shuts = false
    let act: () -> Void

    var body: some View {
        Button(action: act) {
            Image(systemName: on ? "mappin.circle.fill" : "mappin.and.ellipse").font(.system(size: size, weight: .semibold))
                .foregroundColor(on ? HushTheme.text : HushTheme.secondary).frame(width: 17, height: 17).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help(shuts && on ? tr("Fermer") : tr("Voir sur la carte"))
        .accessibilityLabel(shuts && on ? tr("Fermer") : tr("Voir sur la carte"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
