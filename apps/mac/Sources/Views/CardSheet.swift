import SwiftUI

/// The window to add an entity, and to change any card: one required box at the top, the type as a grid
/// of buttons, optional details that only appear once picked, a description, then Cancel / Add or Save.
struct CardSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    /// Where its card goes on the graph; a free place otherwise.
    private let at: CGPoint?
    /// The card being changed, as it was when the window opened; none to add one.
    private let editing: Item?
    /// The detail it opens on, ready to be written.
    private var asking: String?

    @State private var value: String
    @State private var text: String
    @State private var address: String
    @State private var entityType: String
    @State private var drafts: [DetailDraft]
    @State private var showHistory = false
    /// The window to choose its picture.
    @State private var choosing = false
    /// What is typed is already on another card of this project.
    @State private var titleTaken = false
    @State private var detailTaken = false
    /// The details that hold a date, and what Hush understands of each.
    @State private var read: [(name: String, value: String, date: CardDate)] = []
    /// The menu « Plus de types », and the family it shows.
    @State private var moreOpen = false
    /// The most the middle part can take in the window.
    @State private var room = max(320, ((NSApp.mainWindow ?? NSApp.keyWindow)?.frame.height ?? 760) - 190)
    @FocusState private var focused: Bool
    @FocusState private var detailFocus: DetailFocus?

    /// Shown as buttons; the rest sits under « Plus de types ».
    static let mainTypes = ["e-mail", "téléphone", "pseudo", "personne", "ip", "domaine", "autre"]

    init(at: CGPoint? = nil) {
        self.init(at: at, editing: nil)
    }

    init(editing item: Item, asking: String? = nil) {
        self.init(at: nil, editing: item)
        self.asking = asking
    }

    /// A new card of this type, ready for one of its details.
    init(adding type: String, asking: String) {
        self.init(at: nil, editing: nil)
        _entityType = State(initialValue: type)
        _drafts = State(initialValue: [DetailDraft(name: FieldCatalog.label(asking), value: "")])
    }

    private init(at: CGPoint?, editing item: Item?) {
        self.at = at
        editing = item
        _value = State(initialValue: item?.title ?? "")
        _text = State(initialValue: item?.text ?? "")
        _address = State(initialValue: item?.kind == .link ? item?.url ?? "" : "")
        _entityType = State(initialValue: item?.entityType ?? EntityTypes.other.key)
        let fields = item?.fields ?? []
        var list = fields.map { f in
            // the number shows beside the name, which stays the same to edit
            let twin = FieldCatalog.number(f.name, among: fields) != nil
            return DetailDraft(name: twin ? FieldCatalog.label(FieldCatalog.base(f.name)) : FieldCatalog.label(f.name, among: fields), value: f.value, key: f.name)
        }
        if let item, item.kind != .link, let url = item.url, !url.isEmpty {
            let place = item.urlAt.map { min(max($0, 0), list.count) } ?? list.count
            list.insert(DetailDraft(name: FieldCatalog.label(FieldCatalog.link), value: url), at: place)
        }
        if let item {
            func add(_ key: String, _ value: String?) {
                if let value, !value.isEmpty { list.append(DetailDraft(name: FieldCatalog.label(key), value: value)) }
            }
            add(FieldCatalog.source, item.source)
            add(FieldCatalog.tags, item.tags?.joined(separator: ", "))
        }
        _drafts = State(initialValue: list.isEmpty ? [DetailDraft(name: "", value: "")] : list)
    }

    @ObservedObject private var sights = Sights.shared

    private var isTrip: Bool { isEntity && EntityTypes.kind(entityType)?.key == "trajet" }

    /// A trip is named after its two ends, unless one writes something else.
    private var named: String {
        let end = { (n: String) in clean(drafts.first { FieldCatalog.stored($0.name) == n }?.value ?? "") }
        guard clean(value).isEmpty, isTrip, !end("Départ").isEmpty, !end("Arrivée").isEmpty else { return clean(value) }
        return "\(end("Départ")) → \(end("Arrivée"))"
    }

    /// The place a line speaks of.
    private func sight(_ d: DetailDraft) -> Sight? {
        guard isEntity, !clean(d.value).isEmpty else { return nil }
        let name = FieldCatalog.stored(d.name)
        let s = sights.of(name: name, value: clean(d.value), type: entityType, others: drafts.filter { $0.id != d.id && !clean($0.value).isEmpty }.map { Field(name: FieldCatalog.stored($0.name), value: clean($0.value)) })
        return s?.canShow == true ? s : nil
    }

    /// The detail being dragged, and how far from its place.
    @State private var dragged: (id: UUID, dy: CGFloat)?

    private var isEntity: Bool { editing.map { $0.kind == .entity } ?? true }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            line
            // with many details the middle scrolls: the title and the buttons stay in the window
            ScrollViewReader { proxy in
                UpTo(height: room) { ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if let item = pictured { photoButton(item) }
                        VStack(alignment: .leading, spacing: 0) {
                            mainField
                            SameCards(values: lookedTitle, except: editing?.uuid, here: $titleTaken, away: .top) { dismiss() }
                        }
                        if let f = editing?.file, let item = editing { fileRow(item, f) }
                        if editing?.kind == .link { addressField }
                        if isEntity { typeGrid }
                        if isTrip { TripForm(drafts: $drafts) }
                        detailsSection.zIndex(1)
                        if editing?.kind != .folder { descriptionSection }
                        if showHistory, let item = editing { history(item) }
                    }
                    .padding(.horizontal, 26)
                    .padding(.vertical, 22)
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize) }
                .onChange(of: showHistory) { _, on in
                    if on { DispatchQueue.main.async { withAnimation { proxy.scrollTo("history", anchor: .top) } } }
                }
                .onChange(of: detailFocus) { _, f in
                    switch f {
                    case .name(let id), .value(let id): withAnimation { proxy.scrollTo(id) }
                    case nil: break
                    }
                }
            }
            line
            footer
        }
        .frame(width: 580)
        .background(Color.black)
        .overlayPreferenceValue(MoreAnchor.self) { anchor in
            GeometryReader { geo in
                if moreOpen, let anchor {
                    TypeMenu(button: geo[anchor], size: geo.size, current: entityType, pick: choose) { moreOpen = false }
                }
            }
        }
        // changing a card: the system would select the title, and one key would erase it
        .background { if editing != nil { QuietFocus().frame(width: 0, height: 0) } }
        .task(id: drafts) { await readDates() }
        .onAppear {
            focused = editing == nil
            // a new card is named first: its line is there, ready
            if let asking, editing != nil { DispatchQueue.main.async { open(asking) } }
        }
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                Text(editing == nil ? "Nouvelle entité" : "Modifier la carte").font(.system(size: 16, weight: .bold)).foregroundColor(HushTheme.text)
                Text(editing == nil ? "Seule la première case est obligatoire. Tu pourras tout changer ensuite." : "Change ce que tu veux, puis enregistre.")
                    .font(.system(size: 12.5)).foregroundColor(HushTheme.secondary)
            }
            Spacer(minLength: 12)
            Button { if moreOpen { moreOpen = false } else { dismiss() } } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                    .foregroundColor(HushTheme.text).frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help(tr("Fermer"))
        }
        .padding(.horizontal, 26)
        .padding(.top, 22)
        .padding(.bottom, 18)
    }

    /// The card as it is now: its picture is changed at once, not with « Enregistrer ». A file shows itself.
    private var pictured: Item? { store.item(editing?.uuid).flatMap { $0.hasPicture ? nil : $0 } }

    private func photoButton(_ item: Item) -> some View {
        Button { choosing = true } label: {
            CardPhoto(item: item, size: 92) {
                Glyph(item.symbol, size: 22, weight: .medium).foregroundColor(item.tint)
                    .frame(width: 60, height: 60)
                    .background(Circle().fill(item.tint.opacity(0.15)))
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(tr("Changer la photo de profil"))
        .accessibilityLabel(tr("Changer la photo de profil"))
        .frame(maxWidth: .infinity)
        .sheet(isPresented: $choosing) { PhotoPicker(item: item).environmentObject(store) }
    }

    private var line: some View {
        Rectangle().fill(Color.white.opacity(0.10)).frame(height: 0.75)
    }

    private var mainField: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(editing == nil ? "Qu'est-ce que tu ajoutes ?" : "Titre").font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
            TextField(isEntity ? (EntityTypes.kind(entityType) ?? EntityTypes.other).example : "", text: $value)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundColor(HushTheme.text)
                .focused($focused)
                .padding(.horizontal, 13)
                .frame(height: 40)
                .background(box)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(HushTheme.accent.opacity(focused ? 0.9 : 0), lineWidth: 1))
                .overlay(RoundedRectangle(cornerRadius: 12.5, style: .continuous)
                    .strokeBorder(HushTheme.accent.opacity(focused ? 0.28 : 0), lineWidth: 2.5).padding(-2.5))
        }
    }

    /// The title of an entity says what it is; a note may well have the title of another.
    private var lookedTitle: [LookedValue] {
        var all: [LookedValue] = []
        if isEntity, clean(value) != editing?.title { all.append(LookedValue(value: clean(value), sure: true)) }
        if editing?.kind == .link, clean(address) != editing?.url { all.append(LookedValue(value: clean(address), sure: true)) }
        return all.filter { !$0.value.isEmpty }
    }

    /// The stored file: what it is, and what to do with it.
    private func fileRow(_ item: Item, _ f: FileRef) -> some View {
        HStack(spacing: 11) {
            Glyph(item.symbol, size: 15).foregroundColor(item.tint)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(item.tint.opacity(0.15)))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: f.name).font(.system(size: 12.5, weight: .medium)).foregroundColor(HushTheme.text).lineLimit(1).truncationMode(.middle)
                Text(verbatim: "\(f.size.humanSize) · SHA-256 \(f.sha256.prefix(12))…").font(.system(size: 11)).foregroundColor(HushTheme.secondary)
                    .textSelection(.enabled).help(f.sha256)
            }
            Spacer(minLength: 8)
            Button("Ouvrir") { store.preview(item) }.buttonStyle(HushButtonStyle())
            Button("Exporter…") { store.export(item) }.buttonStyle(HushButtonStyle())
        }
        .padding(10)
        .background(box)
    }

    private var addressField: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Adresse").font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
            HStack(spacing: 8) {
                TextField("https://…", text: $address)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundColor(HushTheme.text)
                    .padding(.horizontal, 13)
                    .frame(height: 36)
                    .background(box)
                if let link = WebLink(clean(address), expected: true) {
                    TorLink(link: link) { open in
                        Button(action: open) {
                            Image(systemName: "arrow.up.forward.square").font(.system(size: 13)).foregroundColor(HushTheme.text)
                                .frame(width: 36, height: 36).background(box).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(tr("Voir le site ici, par Tor"))
                    }
                }
            }
        }
    }

    /// Who added the card, and what it was at each change.
    private func history(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Historique").font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
            Text("\(item.created.shown(date: .long, time: .shortened)) par \(item.addedBy)")
                .font(.system(size: 12)).foregroundColor(HushTheme.secondary)
            ForEach(Array(store.itemHistory(item.uuid).enumerated()), id: \.offset) { _, entry in
                let (v, state) = entry
                HStack(alignment: .top, spacing: 8) {
                    Text(v.short.prefix(7)).font(.system(size: 10.5, design: .monospaced)).foregroundColor(HushTheme.muted)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(state.map { "« \($0.title) »" } ?? tr("supprimé")).font(.system(size: 12)).foregroundColor(HushTheme.body)
                        HStack(spacing: 6) {
                            VersionAuthor(version: v)
                            Text(verbatim: "· " + v.date.shown(date: .abbreviated, time: .shortened))
                                .font(.system(size: 10.5)).foregroundColor(HushTheme.muted)
                        }
                    }
                }
            }
        }
        .id("history")
    }

    private var typeGrid: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Type").font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(Self.mainTypes, id: \.self) { t in
                    Button { choose(t) } label: {
                        typeLabel(t == "autre" ? "doc" : EntityTypes.symbol(t).replacingOccurrences(of: ".fill", with: ""), EntityTypes.label(t), selected: entityType == t)
                    }
                    .buttonStyle(.plain)
                }
                moreButton
            }
        }
    }

    /// « Plus de types », or the type picked there.
    private var moreButton: some View {
        let picked = !Self.mainTypes.contains(entityType)
        return Button {
            focused = false
            detailFocus = nil
            moreOpen.toggle()
        } label: {
            HStack(spacing: 5) {
                if picked {
                    Glyph(EntityTypes.symbol(entityType), size: 12.5)
                        .foregroundColor(HushTheme.accent)
                }
                Text(picked ? EntityTypes.label(entityType) : tr("Plus de types"))
                    .font(.system(size: 12.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: moreOpen ? "chevron.up" : "chevron.down").font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(picked ? HushTheme.accent : HushTheme.text)
            }
            .foregroundColor(HushTheme.text)
            .padding(.horizontal, 9)
            .frame(height: 36)
            .background(chip(selected: picked || moreOpen))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .anchorPreference(key: MoreAnchor.self, value: .bounds) { $0 }
    }

    /// A new type brings its own details: the lines left empty under the old one go.
    private func choose(_ type: String) {
        moreOpen = false
        guard type != entityType else { return }
        entityType = type
        let fits = Set(FieldCatalog.suggestions(type: type))
        drafts.removeAll { clean($0.value).isEmpty && !clean($0.name).isEmpty && !fits.contains(FieldCatalog.stored($0.name)) }
    }

    private func typeLabel(_ symbol: String, _ label: String, selected: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 13))
                .foregroundColor(selected ? HushTheme.accent : HushTheme.text)
                .frame(width: 16)
            Text(label).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                .foregroundColor(HushTheme.text)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .frame(height: 36)
        .background(chip(selected: selected))
        .contentShape(Rectangle())
    }

    private func chip(selected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(selected ? HushTheme.accent.opacity(0.16) : Color.clear)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? HushTheme.accent.opacity(0.85) : Color.white.opacity(0.16), lineWidth: 1))
    }

    private var box: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.white.opacity(0.03))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
    }

    /// The chips to offer: the type's own details and the common ones. One already open can be added again.
    private var chips: [String] {
        let open = Set(drafts.map { FieldCatalog.stored($0.name) })
        let all = isTrip ? TripWay.read(drafts.first { FieldCatalog.stored($0.name) == TripWay.field }?.value, drafts.map { Field(name: FieldCatalog.stored($0.name), value: $0.value) }).details
            : isEntity ? FieldCatalog.suggestions(type: entityType) : [FieldCatalog.source, FieldCatalog.tags, "Auteur", "Date", "Lieu"]
        return all.filter { !FieldCatalog.single.contains($0) || !open.contains($0) }
    }

    /// Which one a line is among those of the same name. None when it is alone.
    private func number(_ d: DetailDraft) -> Int? {
        let name = FieldCatalog.stored(d.name).lowercased()
        let twins = drafts.filter { FieldCatalog.stored($0.name).lowercased() == name }
        guard !name.isEmpty, twins.count > 1, !FieldCatalog.single.contains(FieldCatalog.stored(d.name)) else { return nil }
        return twins.firstIndex { $0.id == d.id }.map { $0 + 1 }
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Détails (facultatif)").font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
                Text("Choisis ce que tu sais. Ce qui reste vide est ignoré.")
                    .font(.system(size: 12)).foregroundColor(HushTheme.secondary)
            }
            let _ = sights.arrived
            ForEach(drafts.filter { !isTrip || !TripForm.fields.contains(FieldCatalog.stored($0.name)) }) { d in
                let id = d.id
                DetailRow(draft: draftBinding(d.id), focus: $detailFocus,
                          used: Set(drafts.filter { $0.id != id }.map { FieldCatalog.stored($0.name) })
                              .union(editing?.kind == .link ? [FieldCatalog.link] : []),
                          number: number(d), sight: isTrip ? nil : sight(d)) {
                    detailFocus = nil
                    withAnimation(.easeOut(duration: 0.15)) { drafts.removeAll { $0.id == id } }
                }
                .overlay(alignment: .leading) { if movable(d) { grip(d).offset(x: -22) } }
                .offset(y: shift(d))
                .animation(dragged == nil || dragged?.id == id ? nil : .easeOut(duration: 0.15), value: shift(d))
                .zIndex(dragged?.id == id ? 5 : 0)
            }
            if !read.isEmpty { reading }
            VStack(alignment: .leading, spacing: 0) {
                SameCards(values: LookedValue.details(drafts, but: editing), except: editing?.uuid, here: $detailTaken, away: .bottom) { dismiss() }
                WrapLayout(spacing: 8) {
                    ForEach(chips, id: \.self) { key in
                        chip(FieldCatalog.label(key), symbol: FieldCatalog.symbol(key), accent: false) { open(key) }
                    }
                    chip(tr("Autre champ…"), accent: true) { open("") }
                }
            }
        }
    }

    /// What the timeline understands of the dates written above, and how to write one.
    private var reading: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(read.enumerated()), id: \.offset) { _, r in
                if !r.value.isEmpty {
                    let said = r.date.understood
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Image(systemName: said == nil ? "calendar.badge.exclamationmark" : "calendar").font(.system(size: 11))
                        Text(verbatim: said.map { "\(r.name) · \($0)" } ?? "\u{2068}\(r.value)\u{2069} · " + tr("date pas comprise"))
                    }
                    .foregroundColor(said == nil ? HushTheme.amber : HushTheme.secondary)
                }
            }
            if read.contains(where: { $0.date.year == nil }) {
                Text("Tu peux écrire « 15 juin 2021, 14:30 », « 2019 – 2021 », « depuis 2019 » ou « vers 2019 ».")
                    .foregroundColor(HushTheme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 12))
    }

    private func readDates() async {
        let all = drafts.map { (name: clean($0.name), value: clean($0.value)) }.filter { !$0.name.isEmpty }
        let found = await store.readDates(all.map { (FieldCatalog.stored($0.name), $0.value) })
        guard !Task.isCancelled else { return }
        read = zip(all, found).compactMap { x, d in d.map { (x.name, x.value, $0) } }
    }

    // MARK: Order

    /// A line and the space under it.
    private static let step: CGFloat = 46

    /// The source and the tags have a place of their own, under the others.
    private func fixed(_ d: DetailDraft) -> Bool {
        [FieldCatalog.source, FieldCatalog.tags].contains(FieldCatalog.stored(d.name))
    }

    private func movable(_ d: DetailDraft) -> Bool { !fixed(d) && drafts.filter { !fixed($0) }.count > 1 }

    /// Where the dragged line is, and where it would land.
    private var trip: (from: Int, to: Int)? {
        guard let dragged, let from = drafts.firstIndex(where: { $0.id == dragged.id }) else { return nil }
        let to = from + Int((dragged.dy / Self.step).rounded())
        return (from, min(max(to, 0), max(from, drafts.lastIndex { !fixed($0) } ?? from)))
    }

    /// The dragged line follows the mouse; the others make room.
    private func shift(_ d: DetailDraft) -> CGFloat {
        guard let dragged, let trip, let i = drafts.firstIndex(where: { $0.id == d.id }) else { return 0 }
        if i == trip.from { return min(max(dragged.dy, CGFloat(-i) * Self.step), CGFloat(drafts.count - 1 - i) * Self.step) }
        if i > trip.from, i <= trip.to { return -Self.step }
        if i < trip.from, i >= trip.to { return Self.step }
        return 0
    }

    private func move(_ id: UUID, to: Int) {
        guard let from = drafts.firstIndex(where: { $0.id == id }), drafts.indices.contains(to), from != to else { return }
        drafts.insert(drafts.remove(at: from), at: to)
    }

    private func grip(_ d: DetailDraft) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(dragged?.id == d.id ? HushTheme.accent : HushTheme.muted)
            .frame(width: 18, height: 36)
            .contentShape(Rectangle())
            .onHover { $0 ? NSCursor.openHand.push() : NSCursor.pop() }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    if dragged == nil { detailFocus = nil }
                    dragged = (d.id, g.translation.height)
                }
                .onEnded { _ in
                    if let trip { move(d.id, to: trip.to) }
                    dragged = nil
                })
            .help(tr("Glisser pour changer l'ordre"))
            .accessibilityLabel(tr("Glisser pour changer l'ordre"))
            .accessibilityAdjustableAction { way in
                guard let i = drafts.firstIndex(where: { $0.id == d.id }) else { return }
                move(d.id, to: way == .increment ? i - 1 : i + 1)
            }
    }

    private func chip(_ label: String, symbol: String = "", accent: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if symbol.hasPrefix(Glyph.logo) {
                    Glyph(symbol, size: 11.5)
                } else {
                    Image(systemName: "plus").font(.system(size: 10.5, weight: .semibold))
                }
                Text(verbatim: label).font(.system(size: 12.5, weight: .medium))
            }
            .foregroundColor(accent ? HushTheme.accent : HushTheme.text)
            .padding(.horizontal, 13)
            .frame(height: 30)
            .background(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Opens a line: with its name for a chip (the value is next), empty for « Autre champ… ».
    private func open(_ key: String) {
        // already open and still empty: that one
        if !key.isEmpty, let d = drafts.first(where: { FieldCatalog.stored($0.name) == key && clean($0.value).isEmpty }) {
            detailFocus = .value(d.id)
            return
        }
        var d = DetailDraft(name: key.isEmpty ? "" : FieldCatalog.label(key), value: "")
        // the blank line is used first
        if let i = drafts.firstIndex(where: { clean($0.name).isEmpty && clean($0.value).isEmpty }) {
            drafts[i].name = d.name
            d = drafts[i]
        } else {
            // above the source and the tags
            let end = (drafts.lastIndex { !fixed($0) } ?? -1) + 1
            withAnimation(.easeOut(duration: 0.15)) { drafts.insert(d, at: fixed(d) ? drafts.count : end) }
        }
        DispatchQueue.main.async { detailFocus = key.isEmpty ? .name(d.id) : .value(d.id) }
    }

    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Description (facultative)")
                .font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Une courte note, par exemple comment tu le sais")
                        .font(.system(size: 13)).foregroundColor(HushTheme.muted)
                        .padding(.horizontal, 13).padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $text)
                    .font(.system(size: 13))
                    .foregroundColor(HushTheme.text)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .padding(.horizontal, 8).padding(.vertical, 9)
            }
            .frame(height: 72)
            .background(box)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let item = editing {
                small("trash", tr("Mettre à la corbeille"), HushTheme.red) {
                    dismiss()
                    store.delete(item.uuid)
                }
                small("clock.arrow.circlepath", showHistory ? tr("Masquer son historique") : tr("Voir son historique"), showHistory ? HushTheme.accent : HushTheme.secondary) {
                    showHistory.toggle()
                }
                // from the window of the card only: another one could not open after it
                if store.opened != nil, !item.hasPicture {
                    small("location.magnifyingglass", tr("Explorer cette carte"), HushTheme.secondary) {
                        store.exploreNext = item.uuid
                        dismiss()
                    }
                }
            }
            Spacer()
            Button { dismiss() } label: {
                Text("Annuler").font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
                    .padding(.horizontal, 16).frame(height: 34)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: editing == nil ? add : save) {
                Text(editing != nil ? "Enregistrer" : titleTaken || detailTaken ? "Ajouter quand même" : "Ajouter l'entité").font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.onPrimary)
                    .padding(.horizontal, 16).frame(height: 34)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(HushTheme.accent))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
            .disabled(!valid)
            .opacity(valid ? 1 : 0.45)
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 16)
    }

    private func small(_ symbol: String, _ help: String, _ color: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundColor(color)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    /// A line found by its id, not its place: removing a line never leaves a box reading a gone index.
    private func draftBinding(_ id: UUID) -> Binding<DetailDraft> {
        Binding(
            get: { drafts.first { $0.id == id } ?? DetailDraft(name: "", value: "") },
            set: { v in if let i = drafts.firstIndex(where: { $0.id == id }) { drafts[i] = v } }
        )
    }

    private func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var valid: Bool {
        !named.isEmpty
    }

    // MARK: Add

    private func add() {
        guard valid else { return }
        let d = DetailValues(drafts)
        let body = clean(text).isEmpty ? nil : text
        store.addItem(kind: .entity, title: named, text: body, url: d.url, urlAt: d.urlAt, entityType: entityType,
                      source: d.source, tags: d.tags, fields: d.asArgs, at: at)
        dismiss()
    }

    /// Writes only what was changed here: what another member changed meanwhile stays.
    private func save() {
        guard valid, let old = editing else { return }
        let d = DetailValues(drafts)
        var f: [String: Any?] = [:]
        if named != old.title { f["title"] = named }
        if isEntity, entityType != old.entityType ?? EntityTypes.other.key { f["entity_type"] = entityType }
        if text != (old.text ?? "") { f.updateValue(clean(text).isEmpty ? nil : text, forKey: "text") }
        if (d.source ?? "") != (old.source ?? "") { f["source"] = d.source ?? "" }
        let url = old.kind == .link ? clean(address) : d.url ?? ""
        if url != (old.url ?? "") { f.updateValue(url.isEmpty ? nil : url, forKey: "url") }
        if old.kind != .link, d.urlAt != old.urlAt { f.updateValue(d.urlAt, forKey: "url_at") }
        if d.tags != (old.tags ?? []) { f["tags"] = d.tags }
        if d.fields != (old.fields ?? []) { f["fields"] = d.asArgs }
        dismiss()
        if !f.isEmpty { store.update(old.uuid, f) }
    }
}

/// Its content at its own height, up to a limit.
struct UpTo: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let s = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? s.width, height: min(s.height, height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

private struct MoreAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// The types, under the button « Plus de types »: a short list, and a search that narrows it at each letter.
private struct TypeMenu: View {
    let button: CGRect
    let size: CGSize
    let current: String
    let pick: (String) -> Void
    let close: () -> Void

    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var searching: Bool

    private let width: CGFloat = 300
    private let listHeight: CGFloat = 238
    private let margin: CGFloat = 12

    private struct Section: Identifiable {
        let id: String
        let title: String?
        let rows: [Row]
    }

    private struct Row: Identifiable {
        let rank: Int
        let kind: EntityKind
        // by its name, not its rank: a search changes who is first
        var id: String { kind.key }
    }

    /// By family while nothing is typed; then the closest names first, whatever their family.
    private var sections: [Section] {
        var n = 0
        func rows(_ kinds: [EntityKind]) -> [Row] { kinds.map { defer { n += 1 }; return Row(rank: n, kind: $0) } }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else {
            return [Section(id: "own", title: nil, rows: rows([EntityTypes.other]))]
                + EntityTypes.groups.map { Section(id: $0.id, title: $0.label, rows: rows($0.kinds)) }
        }
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        func has(_ text: String, _ more: String.CompareOptions = []) -> Bool { text.range(of: q, options: opts.union(more)) != nil }
        var starts: [EntityKind] = [], inside: [EntityKind] = [], family: [EntityKind] = []
        for g in EntityTypes.groups {
            for k in g.kinds {
                let name = EntityTypes.label(k.key)
                if has(name, .anchored) || k.hint == Brands.tickers[k.key] && has(k.hint, .anchored) { starts.append(k) } else if has(name) { inside.append(k) } else if has(g.label) || has(k.hint) { family.append(k) }
            }
        }
        return [Section(id: "found", title: nil, rows: rows(starts + inside + family))]
    }

    var body: some View {
        let shown = sections, all = shown.flatMap(\.rows)
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture(perform: close)
            VStack(spacing: 0) {
                search(all)
                Rectangle().fill(Color.white.opacity(0.10)).frame(height: 0.75)
                if all.isEmpty {
                    Text("Rien trouvé").font(.system(size: 12.5)).foregroundColor(HushTheme.secondary)
                        .frame(maxWidth: .infinity).frame(height: 60)
                } else {
                    list(shown, count: all.count)
                }
            }
            .frame(width: width)
            .background(panel)
            .offset(x: max(margin, button.maxX - width),
                    y: max(margin, min(button.maxY + 6, size.height - listHeight - 41 - margin)))
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .onAppear { DispatchQueue.main.async { searching = true } }
    }

    private func search(_ all: [Row]) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundColor(HushTheme.secondary)
            TextField("Rechercher", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(HushTheme.text)
                .focused($searching)
                .onChange(of: query) { highlighted = 0 }
                .onKeyPress(.downArrow) { move(1, all.count) }
                .onKeyPress(.upArrow) { move(-1, all.count) }
                .onKeyPress(.return) {
                    if all.indices.contains(highlighted) { pick(all[highlighted].kind.key) }
                    return .handled
                }
                .onKeyPress(.escape) {
                    close()
                    return .handled
                }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundColor(HushTheme.muted).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Effacer"))
            }
        }
        .padding(.horizontal, 13)
        .frame(height: 40)
    }

    private func list(_ shown: [Section], count: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { s in
                        if let t = s.title {
                            Text(verbatim: t).font(.system(size: 11, weight: .medium)).foregroundColor(HushTheme.muted)
                                .padding(.horizontal, 9).frame(height: 28, alignment: .bottomLeading).padding(.bottom, 4)
                        }
                        ForEach(s.rows) { line($0) }
                    }
                }
                .padding(6)
            }
            .scrollIndicators(.never)
            .frame(height: query.isEmpty ? listHeight : min(CGFloat(count) * 34 + 12, listHeight))
            .onChange(of: highlighted) {
                if let r = shown.flatMap(\.rows).first(where: { $0.rank == highlighted }) { proxy.scrollTo(r.id) }
            }
        }
    }

    private func line(_ r: Row) -> some View {
        let on = r.rank == highlighted, own = r.kind.key == EntityTypes.other.key
        return Button { pick(r.kind.key) } label: {
            HStack(spacing: 10) {
                Glyph(own ? "doc" : r.kind.symbol.replacingOccurrences(of: ".fill", with: ""), size: 12.5)
                    .foregroundColor(on ? HushTheme.accent : HushTheme.secondary).frame(width: 20)
                Text(verbatim: own ? tr("Personnalisé / autre") : EntityTypes.label(r.kind.key))
                    .font(.system(size: 13)).foregroundColor(HushTheme.text).lineLimit(1)
                if let t = Brands.tickers[r.kind.key] {
                    Text(verbatim: t).font(.system(size: 11)).foregroundColor(HushTheme.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                if r.kind.key == current {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundColor(HushTheme.accent)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HushTheme.accent.opacity(on ? 0.14 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(r.kind.hint)
        .id(r.id)
        .onHover { if $0 { highlighted = r.rank } }
    }

    private func move(_ d: Int, _ count: Int) -> KeyPress.Result {
        guard count > 0 else { return .ignored }
        highlighted = (highlighted + d + count) % count
        return .handled
    }

    private var panel: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(hex: "#0B0C0F"))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
            .shadow(color: .black.opacity(0.6), radius: 18, y: 8)
    }
}

/// Takes the keyboard when a window opens, so that no box is selected before a click.
private struct QuietFocus: NSViewRepresentable {
    final class Holder: NSView {
        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.initialFirstResponder = self
            DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(self) }
        }
    }

    func makeNSView(context: Context) -> Holder { Holder() }
    func updateNSView(_ view: Holder, context: Context) {}
}
