import AppKit
import SwiftUI

/// A right-click on the graph: where, and on which card (none: the background).
struct GraphMenuRequest: Equatable {
    let id = UUID()
    let at: CGPoint
    let item: UUID?
}

struct GraphMenuEntry: Identifiable {
    let title: String
    /// Empty: the four joined points.
    let symbol: String
    var key = ""
    var danger = false
    var disabled = false
    /// Opens the colours under the line instead of closing the menu.
    var colors = false
    var action: () -> Void = {}
    var id: String { title }
}

/// The menu of a right-click: a grip to move it, what it is about, then the lines; it scrolls when the window is short.
struct GraphMenuPanel: View {
    let kicker: String
    var title: String?
    let groups: [[GraphMenuEntry]]
    let at: CGPoint
    let room: CGSize
    /// The card's colour, and how to change it.
    var color: String?
    var paint: (String) -> Void = { _ in }
    let close: () -> Void
    @State private var moved: CGSize = .zero
    @State private var moving: CGSize = .zero
    @State private var showColors = false

    static let width: CGFloat = 236
    private static let line: CGFloat = 32
    private var head: CGFloat { 25 + (title == nil ? 32 : 53) }
    private var list: CGFloat {
        CGFloat(groups.map(\.count).reduce(0, +)) * Self.line + CGFloat(groups.count) * 9 + (showColors ? 34 : 0)
    }

    var body: some View {
        let h = min(head + list, room.height - 16)
        let x = at.x + Self.width + 8 > room.width ? at.x - Self.width : at.x
        VStack(spacing: 0) {
            grip
            rule
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: kicker.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.5).foregroundColor(HushTheme.secondary)
                if let title { Text(verbatim: title).font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text).lineLimit(1) }
            }
            .padding(.horizontal, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: head - 25)
            rule
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(groups.enumerated()), id: \.offset) { i, g in
                        if i > 0 { rule }
                        VStack(spacing: 0) {
                            ForEach(g) { e in
                                GraphMenuLine(entry: e, open: e.colors && showColors) {
                                    if e.colors { showColors.toggle() } else { close(); e.action() }
                                }
                                if e.colors && showColors { swatches }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .frame(width: Self.width, height: max(120, h))
        .clipShape(RoundedRectangle(cornerRadius: HushTheme.corner, style: .continuous))
        .floatingPanel()
        .shadow(color: .black.opacity(0.7), radius: 18, y: 8)
        .contentShape(Rectangle())
        .onTapGesture {}
        .offset(x: clamp(x + moved.width + moving.width, room.width - Self.width - 8),
                y: clamp(at.y + moved.height + moving.height, room.height - h - 8))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title ?? kicker)
    }

    private func clamp(_ v: CGFloat, _ most: CGFloat) -> CGFloat { min(max(v, 8), max(8, most)) }

    private var rule: some View { Rectangle().fill(Color.white.opacity(0.11)).frame(height: 1) }

    private var grip: some View {
        VStack(spacing: 2.5) {
            ForEach(0..<2, id: \.self) { _ in
                HStack(spacing: 2.5) { ForEach(0..<3, id: \.self) { _ in Circle().frame(width: 2, height: 2) } }
            }
        }
        .foregroundColor(HushTheme.muted)
        .frame(maxWidth: .infinity).frame(height: 24)
        .contentShape(Rectangle())
        .pointerStyle(.grabIdle)
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("graph"))
            .onChanged { moving = $0.translation }
            .onEnded { v in
                moved = CGSize(width: moved.width + v.translation.width, height: moved.height + v.translation.height)
                moving = .zero
            })
    }

    private var swatches: some View {
        HStack(spacing: 8) {
            ForEach(CardColor.allCases) { c in
                Button { paint(color == c.rawValue ? "" : c.rawValue) } label: {
                    Circle().fill(c.color).frame(width: 17, height: 17)
                        .overlay(Circle().strokeBorder(Color.white, lineWidth: color == c.rawValue ? 2 : 0).padding(-3))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(c.label)
                .accessibilityLabel(c.label)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 42)
        .frame(height: 34)
    }
}

private struct GraphMenuLine: View {
    let entry: GraphMenuEntry
    let open: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let ink = entry.danger ? Color(hex: "#FF6B6B") : HushTheme.body
        Button(action: action) {
            HStack(spacing: 11) {
                Group {
                    if entry.symbol.isEmpty {
                        NodesIcon().stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round)).frame(width: 14, height: 14)
                    } else {
                        Image(systemName: entry.symbol).font(.system(size: 13))
                    }
                }
                .foregroundColor(entry.danger ? ink : HushTheme.secondary)
                .frame(width: 18)
                Text(verbatim: entry.title).font(.system(size: 13.5)).foregroundColor(ink).lineLimit(1)
                Spacer(minLength: 6)
                if entry.colors {
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundColor(HushTheme.muted)
                } else if !entry.key.isEmpty {
                    Text(verbatim: entry.key).font(.system(size: 11, design: .monospaced)).foregroundColor(HushTheme.muted)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(hover && !entry.disabled ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 5)
        .disabled(entry.disabled)
        .opacity(entry.disabled ? 0.4 : 1)
        .onHover { hover = $0 }
        .help(entry.title)
    }
}

extension Item {
    /// Every word is somewhere in the card.
    func matches(_ query: String) -> Bool {
        var all = [title, typeLabel, text ?? "", url ?? "", source ?? "", file?.name ?? ""] + (tags ?? [])
        all += known.flatMap { [FieldCatalog.label($0.name), $0.value] }
        return all.joined(separator: "\n").holds(query)
    }
}

extension String {
    func holds(_ query: String) -> Bool {
        query.split(separator: " ").allSatisfy { range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

/// A list to choose an item from, with a box to filter it.
struct GraphPicker: View {
    let prompt: String
    let empty: String
    let items: [Item]
    /// A line that makes a card instead.
    var first: First?
    let pick: (Item) -> Void
    let close: () -> Void
    @State private var text = ""

    struct First {
        let symbol: String
        let title: String
        let detail: String
        let act: () -> Void
    }
    @FocusState private var focus: Bool

    private var found: [Item] { items.filter { $0.matches(text) } }

    var body: some View {
        let list = found
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").font(.system(size: 12.5)).foregroundColor(HushTheme.muted)
                TextField(prompt, text: $text)
                    .textFieldStyle(.plain).font(.system(size: 13.5)).foregroundColor(HushTheme.text)
                    .focused($focus)
                    .onSubmit { if let first, text.isEmpty || list.isEmpty { first.act() } else if let f = list.first { pick(f) } }
                    .onExitCommand(perform: close)
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundColor(HushTheme.muted) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("Fermer"))
            }
            .padding(.horizontal, 13).frame(height: 42)
            Rectangle().fill(Color.white.opacity(0.11)).frame(height: 1)
            if list.isEmpty, first == nil {
                Text(verbatim: items.isEmpty ? empty : tr("Rien trouvé"))
                    .font(.system(size: 12)).foregroundColor(HushTheme.secondary)
                    .multilineTextAlignment(.center)
                    .padding(16).frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        // after the cards once some were looked for
                        if let first, text.isEmpty { GraphPickerRow(first) }
                        ForEach(list) { i in GraphPickerRow(item: i) { pick(i) } }
                        if let first, !text.isEmpty { GraphPickerRow(first) }
                    }
                    .padding(5)
                }
                .frame(height: min(CGFloat(list.count + (first == nil ? 0 : 1)) * 43 + 10, 270))
            }
        }
        .frame(width: 330)
        .floatingPanel()
        .shadow(color: .black.opacity(0.6), radius: 14, y: 6)
        .contentShape(Rectangle())
        .onTapGesture {}
        .onAppear { DispatchQueue.main.async { focus = true } }
    }
}

private struct GraphPickerRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    let action: () -> Void
    @State private var hover = false

    init(item: Item, action: @escaping () -> Void) {
        (symbol, tint, title) = (item.symbol, item.tint, item.title)
        detail = item.file == nil ? item.shownType : item.caption ?? item.shownType
        self.action = action
    }

    init(_ f: GraphPicker.First) {
        (symbol, tint, title, detail, action) = (f.symbol, HushTheme.accent, f.title, f.detail, f.act)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Glyph(symbol, size: 12).foregroundColor(tint)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.14)))
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(verbatim: title).font(.system(size: 12.5, weight: .medium)).foregroundColor(HushTheme.text).lineLimit(1).truncationMode(.middle)
                    Text(verbatim: detail)
                        .font(.system(size: 10.5)).foregroundColor(HushTheme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(height: 42)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(hover ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// The whole graph in small: the cards, and what the window shows. A click or a drag goes there.
struct GraphMinimap: View {
    let cards: [(rect: CGRect, tint: Color)]
    let view: CGRect
    let go: (CGPoint) -> Void
    static let size = CGSize(width: 176, height: 112)

    var body: some View {
        let all = cards.reduce(view) { $0.union($1.rect) }
        let k = min(Self.size.width / max(1, all.width), Self.size.height / max(1, all.height))
        let ox = (Self.size.width - all.width * k) / 2, oy = (Self.size.height - all.height * k) / 2
        Canvas { ctx, _ in
            func small(_ r: CGRect) -> CGRect {
                CGRect(x: (r.minX - all.minX) * k + ox, y: (r.minY - all.minY) * k + oy, width: max(2, r.width * k), height: max(2, r.height * k))
            }
            for c in cards { ctx.fill(Path(roundedRect: small(c.rect), cornerRadius: 1.5), with: .color(c.tint.opacity(0.65))) }
            let v = Path(roundedRect: small(view).insetBy(dx: 0.75, dy: 0.75), cornerRadius: 10)
            ctx.fill(v, with: .color(HushTheme.accent.opacity(0.1)))
            ctx.stroke(v, with: .color(HushTheme.accent), lineWidth: 1.5)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
            go(CGPoint(x: (v.location.x - ox) / k + all.minX, y: (v.location.y - oy) / k + all.minY))
        })
        .padding(6)
        .floatingPanel()
        .accessibilityLabel(tr("Mini-carte"))
    }
}

/// A line under the tools: what is going on, and a way out of it.
struct GraphNotice: View {
    let text: String
    var action: (title: String, run: () -> Void)?
    let close: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(verbatim: text).font(.system(size: 12, weight: .medium)).foregroundColor(HushTheme.text).lineLimit(1)
            if let action {
                Button(action: action.run) { Text(verbatim: action.title).font(.system(size: 12, weight: .semibold)).foregroundColor(HushTheme.accent) }
                    .buttonStyle(.plain)
            }
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundColor(HushTheme.muted).frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("Fermer"))
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(height: 32)
        .floating(Capsule())
    }
}

/// A card's details beside the graph. Tags and notes are written here; the rest is changed in its sheet.
struct GraphDetails: View {
    @EnvironmentObject var store: VaultStore
    let item: Item
    /// Opened to write the tags.
    let writing: Bool
    /// Changes a value on its card, where there is one on the screen.
    let edit: ((String) -> Void)?
    @ObservedObject private var viewer = Viewer.shared
    @ObservedObject private var sights = Sights.shared
    @Environment(\.displayScale) private var scale
    let go: (UUID) -> Void
    let close: () -> Void
    @State private var tags: String
    @State private var notes: String
    /// The masked values that were clicked.
    @State private var bare: Set<String> = []
    /// The window to choose its picture.
    @State private var choosing = false
    @FocusState private var focus: Bool
    static let width: CGFloat = 300

    init(item: Item, writing: Bool, edit: ((String) -> Void)? = nil, go: @escaping (UUID) -> Void, close: @escaping () -> Void) {
        self.item = item
        self.writing = writing
        self.edit = edit
        self.go = go
        self.close = close
        _tags = State(initialValue: (item.tags ?? []).joined(separator: ", "))
        _notes = State(initialValue: item.text ?? "")
    }

    var body: some View {
        VStack(spacing: 8) {
            preview
            told
        }
        .frame(width: Self.width)
        .onAppear { if writing { DispatchQueue.main.async { focus = true } } }
        // closing keeps what was typed
        .onDisappear {
            if store.item(item.uuid) != nil { save() }
            if viewer.card == item.uuid { viewer.leave() }
        }
    }

    private var told: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Glyph(item.symbol, size: 12.5).foregroundColor(item.tint)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(item.tint.opacity(0.15)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.title).font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text).lineLimit(1)
                    Text(verbatim: item.shownType).font(.system(size: 11)).foregroundColor(HushTheme.secondary)
                }
                Spacer(minLength: 0)
                if let on = maps[Sight.titleKey] { pin(on, Sight.titleKey) }
                Button { store.openItem(item.uuid) } label: { Image(systemName: "pencil").font(.system(size: 12)) }
                    .help(tr("Modifier")).accessibilityLabel(tr("Modifier"))
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .accessibilityLabel(tr("Fermer"))
            }
            .buttonStyle(.plain)
            .foregroundColor(HushTheme.secondary)
            .padding(13)
            Rectangle().fill(Color.white.opacity(0.11)).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    if let i = store.item(item.uuid), store.photo(of: i) != nil {
                        Button { choosing = true } label: { CardPhoto(item: i, size: 92) { EmptyView() }.contentShape(Circle()) }
                            .buttonStyle(.plain).frame(maxWidth: .infinity).padding(.vertical, 3)
                            .help(tr("Changer la photo de profil")).accessibilityLabel(tr("Changer la photo de profil"))
                    }
                    ForEach(item.facts, id: \.name) { f in
                        let web = FieldCatalog.web(f), shown = FieldCatalog.shown(f.name, value: f.value, among: item.fields ?? [])
                        line(shown.label, f.value, shown.symbol, web, item.fields?.contains(f) == true ? f.name : "")
                    }
                    if let s = item.source, !s.isEmpty { line(tr("Source"), s, "quote.bubble") }
                    if let f = item.file { line(tr("Fichier"), f.name, "doc") }
                    if !item.hasPicture {
                        Button { store.exploring = Exploring(from: item.uuid) } label: { Label("Explorer cette carte", systemImage: "location.magnifyingglass") }
                            .buttonStyle(HushButtonStyle())
                    }
                    HushLabel("Étiquettes")
                    HushField(placeholder: "Séparés par des virgules", text: $tags).focused($focus).onSubmit(save)
                    HushLabel("Notes")
                    TextEditor(text: $notes)
                        .font(.system(size: 12.5)).scrollContentBackground(.hidden)
                        .padding(6).frame(height: 130)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.045)))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.07), lineWidth: 0.75))
                    if dirty { Button("Enregistrer", action: save).buttonStyle(HushButtonStyle(primary: true)) }
                    let links = (store.current?.tree.links ?? []).filter { $0.from == item.uuid || $0.to == item.uuid }
                    if !links.isEmpty {
                        HushLabel("Liens")
                        ForEach(links) { l in
                            let out = l.from == item.uuid, other = out ? l.to : l.from
                            Button { go(other) } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: out ? "arrow.right" : "arrow.left").font(.system(size: 9.5, weight: .bold)).foregroundColor(HushTheme.muted)
                                    if !l.label.isEmpty { Text(verbatim: l.label).font(.system(size: 11)).foregroundColor(HushTheme.secondary) }
                                    Text(verbatim: store.item(other)?.title ?? "?").font(.system(size: 11.5, weight: .medium)).foregroundColor(HushTheme.text).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(13)
            }
            .scrollIndicators(.never)
        }
        .frame(width: Self.width)
        .clipShape(RoundedRectangle(cornerRadius: HushTheme.corner, style: .continuous))
        .floatingPanel()
        .contentShape(Rectangle())
        .onTapGesture {}
        .sheet(isPresented: $choosing) { if let i = store.item(item.uuid) { PhotoPicker(item: i).environmentObject(store) } }
    }

    private var all: [Sight] { sights.of(item, store.current?.tree.faces[item.uuid] ?? [:]) ?? [] }

    /// The lines that have a map, and the one that is shown.
    private var maps: [String: Bool] {
        let all = all, on = viewer.site == nil || viewer.card != item.uuid ? viewer.sight(item, all)?.line : nil
        return Dictionary(all.filter(\.canShow).map { ($0.line, $0.line == on) }) { a, _ in a }
    }

    /// The map of a place, or the site of a link; a click opens it large.
    @ViewBuilder private var preview: some View {
        if viewer.card == item.uuid, let site = viewer.site {
            SitePreview(site: site, size: CGSize(width: Self.width, height: (Self.width * Site.page.height / Site.page.width).rounded()))
                .modifier(Enlarge { viewer.large = .site(site) })
                .modifier(PreviewBlock(close: shut))
        } else if let s = viewer.sight(item, all) {
            SightPreview(sight: s, size: CGSize(width: Self.width, height: 190), scale: scale, seen: viewer.large == nil, transport: s.isTrip ? TripWay.of(item) : nil)
                .id(s)
                .modifier(Enlarge { viewer.large = .map(item, s) })
                .modifier(PreviewBlock(close: shut))
        }
    }

    private func shut() { withAnimation(HushMotion.snap) { viewer.leave() } }

    private func pin(_ on: Bool, _ line: String) -> some View {
        PinButton(on: on, size: 10, shuts: true) { if on { shut() } else { withAnimation(HushMotion.snap) { viewer.look(item.uuid, line) } } }
    }

    private func line(_ name: String, _ value: String, _ symbol: String, _ web: WebLink? = nil, _ field: String = "") -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Glyph(symbol, size: 9.5).foregroundColor(item.tint).frame(width: 13)
                Text(verbatim: name).font(.system(size: 10.5)).foregroundColor(HushTheme.muted)
                if let web { OpenLink(link: web, tint: item.tint, size: 8.5, on: viewer.shows(item.uuid, field)) { viewer.visit(item.uuid, field, web, store) } }
                if let on = maps[field], !field.isEmpty {
                    pin(on, field)
                    if let edit { Button { edit(field) } label: { Image(systemName: "pencil").font(.system(size: 9.5)).foregroundColor(HushTheme.secondary).frame(width: 17, height: 17).contentShape(Rectangle()) }.buttonStyle(.plain).help(tr("Modifier")).accessibilityLabel(tr("Modifier")) }
                }
            }
            if store.current?.tree.faces[item.uuid]?[field]?.masked == true, !bare.contains(field) {
                Button { bare.insert(field) } label: { Text(verbatim: String(repeating: "•", count: 8)).font(.system(size: 12.5)).foregroundColor(HushTheme.text).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help(tr("Afficher les détails")).accessibilityLabel(tr("Afficher les détails"))
            } else {
                Text(verbatim: value).font(.system(size: 12.5)).foregroundColor(HushTheme.text).textSelection(.enabled)
            }
        }
    }

    private var tagList: [String] {
        tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private var dirty: Bool { tagList != (item.tags ?? []) || notes != (item.text ?? "") }

    private func save() {
        var f: [String: Any?] = [:]
        if tagList != (item.tags ?? []) { f["tags"] = tagList }
        if notes != (item.text ?? "") { f["text"] = notes }
        if !f.isEmpty { store.update(item.uuid, f) }
    }
}

/// A preview in a block of its own over the details, as wide as they are, with a cross to close it.
private struct PreviewBlock: ViewModifier {
    let close: () -> Void

    func body(content: Content) -> some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: HushTheme.corner, style: .continuous))
            .floatingPanel()
            .overlay(alignment: .topTrailing) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundColor(HushTheme.text)
                        .frame(width: 26, height: 26).background(Circle().fill(Color.black)).overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1)).contentShape(Circle())
                }
                .buttonStyle(.plain).help(tr("Fermer")).accessibilityLabel(tr("Fermer")).padding(8)
            }
            .transition(.opacity)
    }
}

/// The details of a card beside any page, across from the sidebar: one click on a card opens them, two change it.
struct CardPanel: ViewModifier {
    @EnvironmentObject var store: VaultStore
    @Binding var item: UUID?
    var top: CGFloat = 14
    private let side = SidebarPlace()

    func body(content: Content) -> some View {
        content.overlay(alignment: side.side.edge == .trailing ? .leading : .trailing) {
            if let u = item, let i = store.item(u) {
                GraphDetails(item: i, writing: false) { item = $0 } close: { withAnimation(HushMotion.snap) { item = nil } }
                    .id(u)
                    .padding(.horizontal, 14).padding(.top, top).padding(.bottom, 14)
                    .transition(.opacity)
            }
        }
        .modifier(LargeView())
    }

    /// One click or two.
    @MainActor static func click(_ u: UUID, _ item: Binding<UUID?>, _ store: VaultStore) {
        if (NSApp.currentEvent?.clickCount ?? 1) > 1 { return store.openItem(u) }
        store.selection = u
        withAnimation(HushMotion.snap) { item.wrappedValue = u }
    }
}

extension Item {
    /// Everything the card knows, as Markdown.
    var asText: String {
        var out = ["## \(title)", "*\(shownType)*"]
        var facts = self.facts.map { "- **\(FieldCatalog.label($0.name, among: fields ?? []))** : \($0.value)" }
        if let f = file { facts.append("- **\(tr("Fichier"))** : \(f.name)") }
        if let s = source, !s.isEmpty { facts.append("- **\(tr("Source"))** : \(s)") }
        if let t = tags, !t.isEmpty { facts.append("- **\(tr("Étiquettes"))** : \(t.joined(separator: ", "))") }
        if !facts.isEmpty { out.append(facts.joined(separator: "\n")) }
        if let t = text, !t.isEmpty { out.append(t) }
        return out.joined(separator: "\n\n")
    }
}
