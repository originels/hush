import SwiftUI

/// A date of a card. Without a year, Hush did not understand it.
struct CardDate: Decodable, Hashable, Sendable {
    let item: UUID
    /// The detail it is in. None: the date of the card itself.
    let field: String?
    /// As it was written.
    let value: String
    let year: Int?
    let month: Int?
    let day: Int?
    /// In UTC when its time zone was written.
    let hour: Int?
    let minute: Int?
    let second: Int?
    /// None: nothing says where that hour is.
    let zone: Int?
    /// The day and the month could be the other way round.
    let unsure: Bool
    /// « vers 2019 »
    let about: Bool
    /// « 2019 – 2021 », « depuis 2019 »: it is put at its first date.
    let period: Bool
    /// The last date of a period that has two.
    let to: Last?
    /// The detail that last date is in, and how it was written there, when it is not in the same one.
    let lastIn: [String]?
    /// Where it starts and ends, in seconds since 1970. None: open on that side.
    let start: Int?
    let end: Int?

    struct Last: Decodable, Hashable, Sendable { let year, month, day, hour, minute, second, zone: Int? }

    enum CodingKeys: String, CodingKey {
        case item, field, value, year, month, day, hour, minute, second, zone, unsure, about, period, to, start, end
        case lastIn = "until"
    }

    /// As it was written, in one detail or in two. It keeps its own direction among the words around it.
    var asSaid: String { "\u{2068}" + [value, lastIn?.last].compactMap { $0 }.joined(separator: " – ") + "\u{2069}" }

    /// « 14:30:05 UTC », or as it was written when nothing says where.
    var atHour: String? { Self.clock(hour, minute, second, zone) }

    private static func clock(_ hour: Int?, _ minute: Int?, _ second: Int?, _ zone: Int?) -> String? {
        guard let hour else { return nil }
        let two = IntegerFormatStyle<Int>.number.precision(.integerLength(2)).locale(appLocale)
        return [hour, minute ?? 0, second].compactMap { $0?.formatted(two) }.joined(separator: ":") + (zone == nil ? "" : " UTC")
    }

    /// The day alone does not say all that was written.
    var saysMore: Bool { unsure || about || period || hour != nil }

    /// « 12 mars », « juin », or nothing when only the year is known.
    var inYear: String? {
        guard month != nil else { return nil }
        return Self.said(year, month, day, year: false)
    }

    /// « 12 mars 2021 », « juin 2021 », « 2021 », or the same without its year.
    private static func said(_ year: Int?, _ month: Int?, _ day: Int?, year withYear: Bool) -> String? {
        guard let year else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let date = calendar.date(from: DateComponents(year: year, month: month ?? 1, day: day ?? 1)) else { return nil }
        // the year is one of ours in every language
        let style = Date.FormatStyle(locale: appLocale, calendar: calendar, timeZone: .gmt)
        guard month != nil else { return written(year) }
        let named = withYear ? style.year().month(.wide) : style.month(.wide)
        return date.formatted(day == nil ? named : named.day())
    }

    /// « 15 juin 2021 14:30 », « 2019 → 2021 », « 2019 → », « ≈ 2019 »: as Hush understood it. None: it did not.
    var understood: String? {
        guard let first = Self.said(year, month, day, year: true) else { return nil }
        let arrow = appLayoutDirection == .rightToLeft ? "←" : "→"
        let a = [first, atHour].compactMap { $0 }.joined(separator: " ")
        let b = to.flatMap { t in Self.said(t.year, t.month, t.day, year: true).map { [$0, Self.clock(t.hour, t.minute, t.second, t.zone)].compactMap { $0 }.joined(separator: " ") } }
        let text = !period ? a : start == nil ? "\(arrow) \(a)" : [a, arrow, b].compactMap { $0 }.joined(separator: " ")
        let lost = hour != nil && zone == nil || to?.hour != nil && to?.zone == nil
        return (about ? "≈ " : "") + text + (lost ? " · " + tr("fuseau inconnu") : "")
    }

    static func written(_ year: Int) -> String { year.formatted(.number.grouping(.never).locale(appLocale)) }

    /// How « 03/04/2021 » is read in the language of the app, in the person's region when it has that language.
    static var reading: [String: Any] {
        let language = appLocale.language.languageCode
        let locale = Locale.current.language.languageCode == language ? Locale.current : appLocale
        let order = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: locale) ?? "dM"
        let monthFirst = (order.firstIndex(of: "M") ?? order.endIndex) < (order.firstIndex(of: "d") ?? order.endIndex)
        return ["month_first": monthFirst, "other_calendar": language == .arabic || language == .persian]
    }
}

enum DateFilter: CaseIterable {
    case all, accounts, people, files

    var title: String {
        switch self {
        case .all: tr("Tout")
        case .accounts: tr("Comptes")
        case .people: tr("Personnes")
        case .files: tr("Fichiers")
        }
    }

    func takes(_ i: Item) -> Bool {
        switch self {
        case .all: true
        case .accounts:
            i.kind == .entity && (i.entityType?.lowercased() == "pseudo"
                || EntityTypes.symbol(i.entityType).hasPrefix(Glyph.logo) && !Brands.wallets.contains(EntityTypes.kind(i.entityType)?.key ?? ""))
        case .people: i.kind == .entity && i.entityType?.lowercased() == "personne"
        case .files: i.file != nil
        }
    }
}

/// The cards of a project by date. It is made of the dates in their details, and keeps nothing of its own.
struct TimelinePage: View {
    @EnvironmentObject var store: VaultStore
    @State private var dates: [CardDate]?
    @State private var filter = DateFilter.all
    @State private var choosing = false
    /// The time on screen, none before the dates are read.
    @State private var span: TimeSpan?
    @State private var sliding: Task<Void, Never>?
    /// The dates picked on the drawing.
    @State private var chosen: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var still
    /// The card a date is being added to.
    @State private var dating: Item?
    /// A new event is being written.
    @State private var newEvent = false
    /// The dates there were when one began to be added.
    @State private var before: Set<String>?
    @StateObject private var desk = CardDesk()
    @ObservedObject private var viewer = Viewer.shared
    private let place = SidebarPlace()
    @State private var folded = false
    /// Where the list is in the window, and the height of what is in it.
    @State private var listFrame = CGRect.zero
    @State private var inList = CGFloat.infinity

    /// Of the page, which what floats keeps.
    private static let margin: CGFloat = 20
    private var onLeading: Bool { place.side.edge == .leading }

    private struct Line: Identifiable {
        let dated: Dated
        /// The year is written once for all its dates.
        let newYear: Bool
        let last: Bool
        var id: String { dated.id }
    }

    var body: some View {
        let shown = (dates ?? []).compactMap { d in store.item(d.item).map { (d, $0) } }.filter { filter.takes($0.1) }
        let known = shown.filter { $0.0.year != nil }, unread = shown.filter { $0.0.year == nil }
        let all = known.map { Dated(date: $0.0, item: $0.1) }, room = TimeSpan.room(known.map(\.0)), span = (span ?? room).within(room)
        ZStack {
            Color.black
            if dates == nil {
                Color.clear
            } else if shown.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "calendar").font(.system(size: 22)).foregroundColor(HushTheme.muted)
                    Text(filter == .all ? "Aucune date" : "Rien trouvé").font(.system(size: 14, weight: .semibold)).foregroundColor(HushTheme.text)
                    if filter == .all {
                        Text("Écris une date dans les détails d'une carte, comme une naissance ou la création d'un compte : elle se range ici toute seule.")
                            .font(.system(size: 12)).foregroundColor(HushTheme.secondary).multilineTextAlignment(.center).frame(maxWidth: 340)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(place.side.edge, place.lane)
            } else {
                GeometryReader { g in
                    ZStack {
                        if !all.isEmpty {
                            TimelineChart(dates: all, span: span, chosen: chosen, lane: (place.left, place.right), list: listFrame, over: desk.menu == nil && viewer.large == nil ? desk.frame : .infinite, look: look, slide: slide,
                                          pick: { pick($0, in: span, room) }, ask: ask)
                            moves(all, span, room)
                                .padding(Self.margin).padding(place.side.edge, place.lane)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: onLeading ? .bottomLeading : .bottomTrailing)
                        }
                        // across from the sidebar
                        list(all, unread, span, most: g.size.height * 0.38 - 52)
                            .padding(Self.margin)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: onLeading ? .bottomTrailing : .bottomLeading)
                        // over the list
                        CardDetails(desk: desk)
                            .padding(.horizontal, Self.margin).padding(.top, 66).padding(.bottom, listFrame.height + Self.margin + 10)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: onLeading ? .topTrailing : .topLeading)
                    }
                }
            }
        }
        // over the drawing, which takes the whole page
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 6) {
                ForEach(DateFilter.allCases, id: \.self) { f in FilterPill(title: f.title, on: f == filter) {
                    guard f != filter else { return }
                    filter = f
                    // other dates: they are all shown first
                    sliding?.cancel()
                    self.span = nil
                } }
                add.padding(.leading, 6)
            }
            .padding(6)
            .floating(Capsule())
            .padding(.top, 14)
            .padding(.trailing, Self.margin)
            .padding(place.side.edge, place.lane)
        }
        .modifier(CardMenus(desk: desk))
        .modifier(LargeView())
        .task(id: store.items) {
            let now = await store.timeline()
            guard !Task.isCancelled else { return }
            dates = now
            // what was just added is picked, among all the dates
            guard let had = before else { return }
            let fresh = Set(now.filter { $0.year != nil }.map(Dated.key)).subtracting(had)
            guard !fresh.isEmpty else { return }
            before = nil
            filter = .all
            sliding?.cancel()
            self.span = nil
            chosen = fresh
        }
        .sheet(isPresented: $newEvent, onDismiss: added) { CardSheet(adding: "événement", asking: "Date").environmentObject(store).background(Color.black) }
        .onDisappear { sliding?.cancel() }
        .sheet(item: $dating, onDismiss: added) { CardSheet(editing: $0, asking: "Date").environmentObject(store).background(Color.black) }
    }

    private func look(_ to: TimeSpan) {
        sliding?.cancel()
        span = to
    }

    /// The same, smoothly.
    private func slide(_ to: TimeSpan) {
        sliding?.cancel()
        let known = (dates ?? []).filter { d in d.year != nil && store.item(d.item).map(filter.takes) == true }
        guard !still, let from = Optional(span ?? .room(known)) else { return span = to }
        sliding = Task {
            let start = ContinuousClock.now
            while !Task.isCancelled {
                let t = (ContinuousClock.now - start) / .milliseconds(280)
                span = from.toward(to, t)
                if t >= 1 { return }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    /// Several dates: closer, until they come apart. One: its card, as on the graph.
    private func pick(_ dates: [Dated], in span: TimeSpan, _ room: TimeSpan) {
        if dates.count > 1 {
            let to = TimeSpan.around(dates.map(\.date), in: room)
            if to.width < span.width * 0.98 { return slide(to) }
            folded = false
        } else {
            desk.click(dates[0].item.uuid, store)
        }
        chosen = Set(dates.map(\.id))
    }

    /// The menu of a card. Several dates: they are shown in the list, where each has its own.
    private func ask(_ dates: [Dated], at p: CGPoint) {
        chosen = Set(dates.map(\.id))
        if dates.count > 1 { folded = false } else { desk.ask(dates[0].item.uuid, at: p, store) }
    }

    /// The ways to another time.
    private func moves(_ all: [Dated], _ span: TimeSpan, _ room: TimeSpan) -> some View {
        let before = all.map(\.date).filter { $0.until < span.a }, after = all.map(\.date).filter { $0.since > span.b }
        let (back, on) = appLayoutDirection == .rightToLeft ? ("→", "←") : ("←", "→")
        return VStack(alignment: onLeading ? .leading : .trailing, spacing: 8) {
            HStack(spacing: 6) {
                if !before.isEmpty { FilterPill(title: "\(back) " + tr("\(before.count) avant"), on: false) { slide(TimeSpan(a: TimeSpan.around(before, in: room).a, b: span.b).within(room)) }.background(Capsule().fill(HushTheme.window)) }
                if !after.isEmpty { FilterPill(title: tr("\(after.count) après") + " \(on)", on: false) { slide(TimeSpan(a: span.a, b: TimeSpan.around(after, in: room).b).within(room)) }.background(Capsule().fill(HushTheme.window)) }
            }
            HStack(spacing: 0) {
                zoom("minus", tr("Réduire")) { slide(span.widened(3, in: room)) }
                zoom("plus", tr("Agrandir")) { slide(span.widened(1.0 / 3, in: room)) }
                Button { slide(room) } label: { Text(verbatim: tr("Tout voir")).font(.system(size: 12)).fixedSize().padding(.horizontal, 10).frame(height: 28).contentShape(Rectangle()) }
            }
            .buttonStyle(.plain).foregroundColor(HushTheme.text)
            .padding(4)
            .floating(Capsule())
        }
    }

    /// Which part of the dates is on screen. A click folds the list, or opens it again.
    private func range(_ all: [Dated], here: Int, _ span: TimeSpan) -> some View {
        let w = span.width, day = TimeSpan.day, how = w > 3 * TimeSpan.year ? "y" : w > 50 * day ? "MMMMy" : w > 2 * day ? "dMMMMy" : w >= 900 ? "dMMMMyHHmm" : "dMMMMyHHmmss"
        let on = appLayoutDirection == .rightToLeft ? "←" : "→"
        let text = ["\(TimeText.say(span.a, how)) \(on) \(TimeText.say(span.b, how))", w < 4 * day ? tr("heures en UTC") : nil]
        return Button { folded.toggle() } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: tr("À l'écran : \(here) sur \(all.count)")).font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
                    Text(verbatim: text.compactMap { $0 }.joined(separator: " · ")).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
                }
                .monospacedDigit().lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: folded ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundColor(HushTheme.secondary)
            }
            .padding(.horizontal, 16).frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func zoom(_ symbol: String, _ name: String, act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).font(.system(size: 11, weight: .medium)).frame(width: 32, height: 28).contentShape(Rectangle()) }
            .help(Text(verbatim: name)).accessibilityLabel(Text(verbatim: name))
    }

    /// What starts in the time on screen, what had already started, then what was not understood.
    private func list(_ all: [Dated], _ unread: [(CardDate, Item)], _ span: TimeSpan, most: CGFloat) -> some View {
        let here = all.filter { $0.date.until >= span.a && $0.date.since <= span.b }
        let during = here.filter { $0.date.since < span.a }, begun = here.filter { $0.date.since >= span.a }
        let lines = begun.enumerated().map { n, d in Line(dated: d, newYear: n == 0 || begun[n - 1].date.year != d.date.year, last: n == begun.count - 1) }
        return VStack(spacing: 0) {
            if !all.isEmpty { range(all, here: here.count, span) }
            if !folded || all.isEmpty, !here.isEmpty || !unread.isEmpty {
                if !all.isEmpty { Rectangle().fill(HushTheme.line).frame(height: 1) }
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if !during.isEmpty { going(during) }
                            ForEach(lines) { l in
                                TimelineRow(dated: l.dated, year: l.newYear, last: l.last, on: chosen.contains(l.id)) { chosen = [l.id]; desk.click(l.dated.item.uuid, store) }
                                    .overlay(RightClick { _, at in ask([l.dated], at: at) })
                            }
                            if !unread.isEmpty { misread(unread).padding(.top, here.isEmpty ? 0 : 10).padding(.bottom, 8) }
                        }
                        .padding(.horizontal, 14).padding(.top, 8)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { inList = $0 }
                    }
                    .onChange(of: chosen, initial: true) { _, c in
                        if let l = lines.first(where: { c.contains($0.id) }) { withAnimation(still ? nil : HushMotion.slide) { scroll.scrollTo(l.id) } }
                    }
                }
                .frame(height: min(inList, max(120, most)))
            }
        }
        .frame(width: 400)
        .clipShape(RoundedRectangle(cornerRadius: HushTheme.corner, style: .continuous))
        .floatingPanel()
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { listFrame = $0 }
        .onDisappear { listFrame = .zero }
    }

    private func going(_ list: [Dated]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text(verbatim: tr("En cours à ce moment-là")).font(.system(size: 12)).foregroundColor(HushTheme.secondary).padding(.trailing, 4)
                ForEach(list) { d in
                    FilterPill(title: d.item.title.count > 30 ? d.item.title.prefix(29) + "…" : d.item.title, on: chosen.contains(d.id)) {
                        chosen = [d.id]
                        desk.click(d.item.uuid, store)
                    }
                    .overlay(RightClick { _, at in ask([d], at: at) })
                    .help(Text(verbatim: d.date.asSaid))
                }
            }
            .padding(1)
        }
        .padding(.bottom, 12)
    }

    /// The window is gone: when nothing came of it, a date from someone else is not taken for the one it was for.
    private func added() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            if !newEvent, dating == nil { before = nil }
        }
    }

    private var add: some View {
        Button { choosing = true } label: { Label("Ajouter une date", systemImage: "plus").fixedSize() }
            .buttonStyle(HushButtonStyle(primary: true))
            .help("Choisis une carte, puis écris sa date")
            .popover(isPresented: $choosing, arrowEdge: .bottom) {
                GraphPicker(prompt: tr("Choisis la carte à dater"), empty: tr("Rien encore"), items: store.items,
                            first: .init(symbol: "calendar", title: tr("Nouvel événement"), detail: tr("Ce qui s'est passé")) {
                                choosing = false
                                before = Set((dates ?? []).map(Dated.key))
                                DispatchQueue.main.async { newEvent = true }
                            }) { i in
                    choosing = false
                    before = Set((dates ?? []).map(Dated.key))
                    // the window opens once this one is gone
                    DispatchQueue.main.async { dating = i }
                } close: { choosing = false }
            }
    }

    /// What was not understood is shown as it was written, never guessed.
    private func misread(_ list: [(CardDate, Item)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "calendar.badge.exclamationmark").font(.system(size: 14)).foregroundColor(HushTheme.amber)
                Text(tr("\(list.count) dates n'ont pas été comprises")).font(.system(size: 12.5, weight: .medium)).foregroundColor(HushTheme.text)
            }
            ForEach(list, id: \.0) { d, i in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: d.value).font(.system(size: 12.5)).foregroundColor(HushTheme.text).lineLimit(1)
                        Text(verbatim: [i.title, d.field.map { FieldCatalog.label($0, among: i.fields ?? []) }].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button("Corriger") { store.openItem(i.uuid) }.buttonStyle(HushButtonStyle())
                }
            }
        }
        .padding(13)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.11), lineWidth: 1))
    }
}

struct FilterPill: View {
    let title: String
    let on: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(verbatim: title).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
                .foregroundColor(on ? HushTheme.onPrimary : HushTheme.text)
                .padding(.horizontal, 12).frame(height: 28)
                .background(Capsule().fill(on ? HushTheme.text : Color.white.opacity(hover ? 0.08 : 0)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(on ? 0 : 0.18), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct TimelineRow: View {
    let dated: Dated
    /// The year is written: it is the first date of it.
    let year: Bool
    let last: Bool
    /// Picked on the drawing.
    let on: Bool
    let open: () -> Void
    @State private var hover = false

    private var date: CardDate { dated.date }
    private var item: Item { dated.item }

    private var about: String {
        [item.shownType, dated.label.isEmpty ? nil : dated.label,
         date.saysMore ? tr("écrit « \(date.asSaid) »") : date.month == nil ? tr("année seulement") : nil,
         date.hour != nil && date.zone == nil ? tr("fuseau inconnu") : nil].compactMap { $0 }.joined(separator: " · ")
    }

    /// Whole when it is exact, longer for a period, dashed when it is not sure.
    @ViewBuilder private var dot: some View {
        if date.about {
            Circle().stroke(item.tint, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])).frame(width: 9, height: 9)
        } else {
            Capsule().fill(item.tint).frame(width: 9, height: date.period ? 19 : 9)
        }
    }

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    if year, let y = date.year { Text(verbatim: CardDate.written(y)).font(.system(size: 15, weight: .semibold)).foregroundColor(HushTheme.text) }
                    if let d = date.inYear { Text(verbatim: d).font(.system(size: 12)).foregroundColor(HushTheme.secondary).padding(.top, year ? 0 : 3) }
                    if let h = date.atHour { Text(verbatim: h).font(.system(size: 11.5)).monospacedDigit().foregroundColor(HushTheme.secondary) }
                }
                .lineLimit(1)
                .frame(width: 96, alignment: .leading)
                .padding(.top, 9)
                dot
                    .padding(.top, date.period && !date.about ? 10 : 15)
                    .frame(width: 17).frame(maxHeight: .infinity, alignment: .top)
                    .background(alignment: .top) {
                        // from one dot to the next
                        if !last { Rectangle().fill(Color.white.opacity(0.16)).frame(width: 1).padding(.top, 28).padding(.bottom, -25) }
                    }
                HStack(spacing: 11) {
                    Glyph(item.symbol, size: 13).foregroundColor(item.tint)
                        .frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(item.tint.opacity(0.14)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.title).font(.system(size: 13, weight: .medium)).foregroundColor(HushTheme.text).lineLimit(1).truncationMode(.middle)
                        Text(verbatim: about).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(on ? HushTheme.accent.opacity(0.14) : Color.white.opacity(hover ? 0.06 : 0)))
            }
            .padding(.bottom, 14)
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { hover = $0 }
    }
}
