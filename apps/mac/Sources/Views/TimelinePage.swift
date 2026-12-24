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
    /// The day and the month could be the other way round.
    let unsure: Bool

    /// « 12 mars », « juin », or nothing when only the year is known.
    var inYear: String? {
        guard let year, let month else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day ?? 1)) else { return nil }
        // the year is one of ours in every language
        let style = Date.FormatStyle(locale: appLocale, calendar: calendar, timeZone: .gmt)
        return date.formatted(day == nil ? style.month(.wide) : style.month(.wide).day())
    }

    static func written(_ year: Int) -> String { year.formatted(.number.grouping(.never).locale(appLocale)) }

    /// How « 03/04/2021 » is read in the language of the app, in the person's region when it has that language.
    static let reading: [String: Any] = {
        let language = appLocale.language.languageCode
        let locale = Locale.current.language.languageCode == language ? Locale.current : appLocale
        let order = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: locale) ?? "dM"
        let monthFirst = (order.firstIndex(of: "M") ?? order.endIndex) < (order.firstIndex(of: "d") ?? order.endIndex)
        return ["month_first": monthFirst, "other_calendar": language == .arabic || language == .persian]
    }()
}

private enum DateFilter: CaseIterable {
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
    /// The card a date is being added to.
    @State private var dating: Item?

    private struct Line: Identifiable {
        let id: Int
        let date: CardDate
        let item: Item
        /// The year is written once for all its dates.
        let newYear: Bool
    }

    var body: some View {
        let shown = (dates ?? []).compactMap { d in store.item(d.item).map { (d, $0) } }.filter { filter.takes($0.1) }
        let known = shown.filter { $0.0.year != nil }, unread = shown.filter { $0.0.year == nil }
        let lines = known.enumerated().map { n, x in Line(id: n, date: x.0, item: x.1, newYear: n == 0 || known[n - 1].0.year != x.0.year) }
        PageFrame(title: tr("Frise"), subtitle: about(known.compactMap(\.0.year))) {
            HStack(spacing: 6) {
                ForEach(DateFilter.allCases, id: \.self) { f in FilterPill(title: f.title, on: f == filter) { filter = f } }
                add.padding(.leading, 6)
            }
        } content: {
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
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { l in
                            TimelineRow(date: l.date, item: l.item, year: l.newYear, last: l.id == lines.count - 1) { store.openItem(l.item.uuid) }
                        }
                        if !unread.isEmpty { misread(unread).padding(.top, lines.isEmpty ? 0 : 18) }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .task(id: store.items) { dates = await store.timeline() }
        .sheet(item: $dating) { CardSheet(editing: $0, asking: "Date").environmentObject(store).background(Color.black) }
    }

    private var add: some View {
        Button { choosing = true } label: { Label("Ajouter une date", systemImage: "plus").fixedSize() }
            .buttonStyle(HushButtonStyle(primary: true))
            .help("Choisis une carte, puis écris sa date")
            .popover(isPresented: $choosing, arrowEdge: .bottom) {
                GraphPicker(prompt: tr("Choisis la carte à dater"), empty: tr("Rien encore"), items: store.items) { i in
                    choosing = false
                    // the window opens once this one is gone
                    DispatchQueue.main.async { dating = i }
                } close: { choosing = false }
            }
    }

    private func about(_ years: [Int]) -> String {
        guard let first = years.first, let last = years.last else { return store.current?.tree.title ?? "" }
        let (a, b) = (CardDate.written(first), CardDate.written(last))
        return first == last ? tr("\(years.count) dates") + " · " + a : tr("\(years.count) dates, de \(a) à \(b)")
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

private struct FilterPill: View {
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
    let date: CardDate
    let item: Item
    /// The year is written: it is the first date of it.
    let year: Bool
    let last: Bool
    let open: () -> Void
    @State private var hover = false

    private var about: String {
        [item.shownType, date.field.map { FieldCatalog.label($0, among: item.fields ?? []) },
         date.month == nil ? tr("année seulement") : date.unsure ? tr("écrit « \(date.value) »") : nil].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    if year, let y = date.year { Text(verbatim: CardDate.written(y)).font(.system(size: 16, weight: .semibold)).foregroundColor(HushTheme.text) }
                    if let d = date.inYear { Text(verbatim: d).font(.system(size: 12)).foregroundColor(HushTheme.secondary).padding(.top, year ? 0 : 3) }
                }
                .lineLimit(1)
                .frame(width: 118, alignment: .leading)
                .padding(.top, 9)
                Circle().fill(item.tint).frame(width: 9, height: 9)
                    .padding(.top, 15)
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
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(hover ? 0.06 : 0)))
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
