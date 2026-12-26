import AppKit
import SwiftUI

/// The part of time on screen, in seconds since 1970, in UTC. The rules here are those of apps/windows/ui/chart.js.
struct TimeSpan: Equatable {
    /// The least time shown.
    static let least = 10.0
    static let day = 86_400.0
    static let year = 365.25 * day

    var a: Double
    var b: Double
    var width: Double { b - a }

    /// All the dates, with a little room around them.
    static func room(_ dates: [CardDate]) -> TimeSpan {
        let a = dates.map(\.firstSecond).min() ?? 0, b = dates.map(\.until).max() ?? 1
        let around = max((b - a) * (dates.count > 1 ? 0.08 : 1), least)
        return TimeSpan(a: a - around, b: b + around)
    }

    /// The nearest time that can be shown: never further than all the dates, never closer than the least.
    func within(_ room: TimeSpan) -> TimeSpan {
        let w = min(room.width, max(Self.least, width))
        let start = min(room.b - w, max(room.a, (a + b - w) / 2))
        return TimeSpan(a: start, b: start + w)
    }

    /// `k` times as much time, around this part of the width.
    func widened(_ k: Double, at: Double = 0.5, in room: TimeSpan) -> TimeSpan {
        let w = min(room.width, max(Self.least, width * k)), start = a + (width - w) * at
        return TimeSpan(a: start, b: start + w).within(room)
    }

    func moved(_ part: Double, in room: TimeSpan) -> TimeSpan {
        TimeSpan(a: a + part * width, b: b + part * width).within(room)
    }

    static func around(_ dates: [CardDate], in room: TimeSpan) -> TimeSpan {
        let a = dates.map(\.firstSecond).min() ?? room.a, b = dates.map(\.until).max() ?? room.b
        let more = max((b - a) * 0.12, 2)
        return TimeSpan(a: a - more, b: b + more).within(room)
    }

    /// On the way to another one, `t` from 0 to 1: each step is as much closer as the one before.
    func toward(_ to: TimeSpan, _ t: Double) -> TimeSpan {
        if t >= 1 { return to }
        let k = 1 - pow(1 - t, 3), less = width - to.width
        let done = abs(less) < width * 0.001 ? k : (width - width * pow(to.width / width, k)) / less
        return TimeSpan(a: a + (to.a - a) * done, b: b + (to.b - b) * done)
    }
}

extension CardDate {
    /// Where it starts and ends: since the beginning, or until now, when nothing says it.
    var since: Double { start.map(Double.init) ?? -.infinity }
    var until: Double { end.map(Double.init) ?? max(Date().timeIntervalSince1970, since + TimeSpan.day) }
    /// Where it can be put, even without a beginning.
    var firstSecond: Double { start.map(Double.init) ?? until - 1 }
}

/// Times written in the language of the app, always in UTC.
@MainActor enum TimeText {
    private static var made: [String: DateFormatter] = [:]
    private static var language = ""

    static func say(_ t: Double, _ template: String) -> String {
        if language != appLocale.identifier {
            language = appLocale.identifier
            made = [:]
        }
        let f = made[template] ?? {
            let f = DateFormatter()
            // the year is one of ours in every language
            var c = Calendar(identifier: .gregorian)
            c.timeZone = .gmt
            f.calendar = c
            f.timeZone = .gmt
            f.locale = appLocale
            f.setLocalizedDateFormatFromTemplate(template)
            made[template] = f
            return f
        }()
        return f.string(from: Date(timeIntervalSince1970: t))
    }

    /// « 15 juin 2021 – 11 janv. 2022 »
    static func between(_ a: Double, _ b: Double) -> String {
        let how = b - a > 330 * TimeSpan.day ? "y" : b - a < 2 * TimeSpan.day ? "dMMMHHmm" : "dMMMy"
        let (x, y) = (say(a, how), say(b, how))
        return x == y ? x : "\(x) – \(y)"
    }
}

/// A mark of the axis.
struct TimeMark: Identifiable {
    let t: Double
    let text: String
    let big: Bool
    var id: Double { t }

    private enum Unit { case year, month, day, second }
    private static let steps: [(Unit, Int)] = [1000, 500, 200, 100, 50, 20, 10, 5, 2, 1].map { (.year, $0) } + [(.month, 6), (.month, 3), (.month, 1), (.day, 14), (.day, 7), (.day, 2), (.day, 1)]
        + [43200, 21600, 10800, 3600, 1800, 600, 300, 60, 30, 15, 5, 1].map { (.second, $0) }

    /// A step of years, months, days, hours, minutes or seconds: the closest that are not too close.
    @MainActor static func all(_ span: TimeSpan, width: Double) -> [TimeMark] {
        func lasts(_ u: Unit) -> Double { switch u { case .year: TimeSpan.year; case .month: TimeSpan.year / 12; case .day: TimeSpan.day; case .second: 1 } }
        let (u, n) = steps.last { Double($0.1) * lasts($0.0) * width / span.width >= 46 } ?? steps[0]
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .gmt
        func at(_ y: Int, _ m: Int = 0) -> Double { c.date(from: DateComponents(year: y + m / 12, month: m % 12 + 1, day: 1))?.timeIntervalSince1970 ?? .infinity }
        let first = c.dateComponents([.year, .month], from: Date(timeIntervalSince1970: span.a)), y0 = first.year ?? 1970
        var all: [Double] = []
        switch u {
        case .year:
            var y = y0 / n * n
            while at(y) <= span.b { all.append(at(y)); y += n }
        case .month:
            var m = 0
            while at(y0, m) <= span.b { all.append(at(y0, m)); m += n }
        case .day where n > 1:
            // days start again with each month, and the last ones are left out rather than too close to the next
            var m = (first.month ?? 1) - 1
            while at(y0, m) <= span.b {
                all += stride(from: 1, through: 30 - n / 2, by: n).map { at(y0, m) + Double($0 - 1) * TimeSpan.day }
                m += 1
            }
        default:
            let step = Double(n) * lasts(u)
            all = Array(stride(from: (span.a / step).rounded(.down) * step, through: span.b, by: step))
        }
        return all.filter { $0 >= span.a && $0 <= span.b }.map { t in
            let day = t.truncatingRemainder(dividingBy: TimeSpan.day) == 0
            let d = c.dateComponents([.month, .day], from: Date(timeIntervalSince1970: t)), newYear = day && d.month == 1 && d.day == 1
            let how = u == .year || u == .month && newYear ? "y" : u == .month ? "MMM" : u == .day || day ? "dMMM" : n < 60 ? "HHmmss" : "HHmm"
            let round = t.truncatingRemainder(dividingBy: n < 60 ? 60 : 3600) == 0
            return TimeMark(t: t, text: TimeText.say(t, how), big: u == .year || u == .month && newYear || u == .second && (day || n < 3600 && round))
        }
    }

    /// Those with their name written: the years first, then what fits between them.
    static func named(_ all: [TimeMark], x: (Double) -> Double, width: Double) -> Set<Double> {
        var put: [Double] = [], named = Set<Double>()
        for big in [true, false] {
            for m in all where m.big == big {
                let p = x(m.t)
                if p > 24, p < width - 24, put.allSatisfy({ abs($0 - p) >= (big ? 48 : 72) }) {
                    put.append(p)
                    named.insert(m.t)
                }
            }
        }
        return named
    }
}

/// A date and its card.
struct Dated: Identifiable, Equatable {
    let date: CardDate
    let item: Item
    var id: String { Self.key(date) }
    static func key(_ d: CardDate) -> String { "\(d.item) \(d.field ?? "")" }

    /// The name of its detail, or of both.
    var label: String { [date.field, date.lastIn?.first].compactMap { $0 }.map { FieldCatalog.label($0, among: item.fields ?? []) }.joined(separator: " – ") }
}

/// A card of the drawing: one date, or several too close to be told apart.
struct TimeCard: Identifiable {
    var dates: [Dated]
    /// Where its time starts and ends, from the start of the drawing.
    let p: Double
    let q: Double
    let lasts: Bool
    var icons: [String] = []
    var name = ""
    var about = ""
    var labelWidth = 0.0
    var width = 0.0
    var x = 0.0
    var line = 0
    var id: String { dates[0].id }

    static let height = 40.0, lineHeight = 57.0
    private static let close = 26.0

    @MainActor private static var widths: [String: Double] = [:]
    @MainActor private static func measure(_ text: String, bold: Bool) -> Double {
        let key = (bold ? "b" : "n") + text
        if let w = widths[key] { return w }
        if widths.count > 4000 { widths = [:] }
        let w = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: bold ? .semibold : .regular)]).width.rounded(.up) + 1
        widths[key] = w
        return w
    }

    /// Where each card goes. `brief`: without what is written after the name.
    /// `edges`: what the sidebar leaves of the width, where a card is kept whole.
    @MainActor static func laidOut(_ all: [Dated], span: TimeSpan, width: Double, edges: ClosedRange<Double>, brief: Bool) -> (cards: [TimeCard], lines: Int) {
        func x(_ t: Double) -> Double { (t - span.a) / span.width * width }
        var found = all.filter { $0.date.until >= span.a && $0.date.since <= span.b }.map { d in
            let p = max(x(d.date.since), -1e5), q = min(x(d.date.until), 1e5)
            return q - p > 14 ? TimeCard(dates: [d], p: p, q: q, lasts: true) : TimeCard(dates: [d], p: (p + q) / 2, q: (p + q) / 2, lasts: false)
        }
        found = found.enumerated().sorted { ($0.element.p, $0.offset) < ($1.element.p, $1.offset) }.map(\.element)
        var cards: [TimeCard] = [], last: Int?
        for c in found {
            if !c.lasts {
                if let l = last, c.p - cards[l].p < close { cards[l].dates += c.dates; continue }
                last = cards.count
            }
            cards.append(c)
        }
        var lines: [[(Double, Double)]] = []
        for n in cards.indices {
            var c = cards[n]
            let d = c.dates[0], many = c.dates.count > 1
            for i in c.dates where c.icons.count < 3 && !c.icons.contains(i.item.symbol) { c.icons.append(i.item.symbol) }
            c.name = many ? tr("\(c.dates.count) dates") : d.item.title
            let starts = c.dates.map(\.date.since)
            c.about = brief ? "" : many ? TimeText.between(max(starts.min() ?? 0, span.a), starts.max() ?? 0) : [d.date.lastIn == nil ? d.label : "", d.date.asSaid].filter { !$0.isEmpty }.joined(separator: " · ")
            c.labelWidth = Double(c.icons.count) * 21 + min(measure(c.name, bold: true), 180) + 20
            c.width = c.labelWidth + 8 + (c.about.isEmpty ? 0 : min(measure(c.about, bold: false), 280) + 22)
            // near the end, a card stands before its date
            let end = edges.upperBound - 6
            c.x = c.lasts ? max(c.p, edges.lowerBound + 10) : c.p
            if c.x + c.width > end { c.x = max(edges.lowerBound + 4, c.lasts ? end - c.width : c.p - c.width) }
            let from = min(c.x, c.lasts ? max(c.p, 0) : c.x) - 5, to = max(c.x + c.width, c.lasts ? min(c.q, width) : 0) + 5
            c.line = lines.firstIndex { $0.allSatisfy { to <= $0.0 || from >= $0.1 } } ?? lines.count
            if c.line == lines.count { lines.append([]) }
            lines[c.line].append((from, to))
            cards[n] = c
        }
        return (cards, max(1, lines.count))
    }

    @MainActor static func laidOut(_ all: [Dated], span: TimeSpan, width: Double, edges: ClosedRange<Double>) -> (cards: [TimeCard], lines: Int) {
        let full = laidOut(all, span: span, width: width, edges: edges, brief: false)
        return full.lines > 6 ? laidOut(all, span: span, width: width, edges: edges, brief: true) : full
    }
}

/// The dates laid out over time, on the whole page. A card stands at its date; the line under it says how long it
/// lasts, whole or dashed when it is not exact.
struct TimelineChart: View {
    let dates: [Dated]
    let span: TimeSpan
    let chosen: Set<String>
    /// What the sidebar hides on each side: time goes on behind it.
    let lane: (left: Double, right: Double)
    /// Where the list is in the window: it scrolls by itself, and the last cards can be brought over it.
    let list: CGRect
    /// What else is over the drawing.
    let over: CGRect
    let look: (TimeSpan) -> Void
    let slide: (TimeSpan) -> Void
    let pick: ([Dated]) -> Void
    /// The other button of the mouse: where in the window.
    let ask: ([Dated], CGPoint) -> Void

    @State private var width = 0.0
    @State private var height = 0.0
    /// How far down the cards are, when there are too many lines.
    @State private var down = 0.0
    @State private var held: (span: TimeSpan, down: Double)?
    @State private var lit: Double?

    /// Under the filters of the page.
    private static let top = 62.0, axis = 52.0
    private var rtl: Bool { appLayoutDirection == .rightToLeft }
    private var room: TimeSpan { TimeSpan.room(dates.map(\.date)) }
    /// What is hidden before the time on screen, and after it.
    private var hidden: (before: Double, after: Double) { rtl ? (lane.right, lane.left) : (lane.left, lane.right) }
    /// The width the sidebar leaves: the time on screen takes it all.
    private var clear: Double { max(1, width - lane.left - lane.right) }
    /// The time of the whole width, behind the sidebar too.
    private var wide: TimeSpan {
        TimeSpan(a: span.a - hidden.before / clear * span.width, b: span.b + hidden.after / clear * span.width)
    }

    var body: some View {
        let wide = wide, (cards, lines) = TimeCard.laidOut(dates, span: wide, width: max(width, 1), edges: hidden.before...(hidden.before + clear))
        let marks = width > 0 ? TimeMark.all(wide, width: width) : []
        let lowest = max(0, Double(lines) * TimeCard.lineHeight + 14 - max(TimeCard.lineHeight, height - Self.top - Self.axis - (list.isEmpty ? 0 : list.height + 20)))
        VStack(spacing: 0) {
            axis(marks).frame(height: Self.axis).padding(.top, Self.top)
            plot(cards, marks)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { (width, height) = ($0.width, $0.height) }
        .background(WheelCatcher(over: [list, over], pinched: { by, at in look(span.widened(1 / max(0.2, 1 + by), at: part(at), in: room)) }, turned: { dx, dy, at in
            if abs(dx) > abs(dy) {
                look(span.moved(-dx * (rtl ? -1 : 1) / clear, in: room))
            } else {
                look(span.widened(exp(min(160, max(-160, -dy)) * 0.004), at: part(at), in: room))
            }
        }))
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 5).onChanged { g in
            let from = held ?? (span, down)
            if held == nil { held = from }
            look(from.span.moved(-g.translation.width * (rtl ? -1 : 1) / clear, in: room))
            down = min(lowest, max(0, from.down - g.translation.height))
        }.onEnded { _ in held = nil })
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, "+", "=", "-"], phases: [.down, .repeat]) { k in
            guard k.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
            switch k.key {
            case .leftArrow: look(span.moved(rtl ? 0.12 : -0.12, in: room))
            case .rightArrow: look(span.moved(rtl ? -0.12 : 0.12, in: room))
            case "-": look(span.widened(1.6, in: room))
            default: look(span.widened(0.6, in: room))
            }
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: tr("Chronologie")))
        // the places are worked out here, from right to left too
        .environment(\.layoutDirection, .leftToRight)
        .onChange(of: lowest) { _, l in down = min(down, l) }
    }

    /// Where a time is, from the left.
    private func x(_ t: Double) -> Double { flip((t - wide.a) / wide.width * width) }
    private func flip(_ x: Double) -> Double { rtl ? width - x : x }
    /// Which part of the time on screen is there, from the left.
    private func part(_ x: Double) -> Double { (flip(x) - hidden.before) / clear }

    private func plot(_ cards: [TimeCard], _ marks: [TimeMark]) -> some View {
        ZStack(alignment: .topLeading) {
            Canvas { g, size in
                for m in marks { g.fill(Path(CGRect(x: x(m.t), y: 0, width: 1, height: size.height)), with: .color(.white.opacity(m.big ? 0.14 : 0.07))) }
            }
            .contentShape(Rectangle())
            // between the cards only: a card opens with two clicks
            .onTapGesture(count: 2, coordinateSpace: .local) { p in slide(span.widened(0.12, at: part(p.x), in: room)) }
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(cards) { c in
                    let y = 14 + Double(c.line) * TimeCard.lineHeight
                    TimeCardView(card: c, on: c.dates.contains { chosen.contains($0.id) }, plot: width, flip: flip) { pick(c.dates) } light: { on in
                        lit = on ? max(c.dates[0].date.since, wide.a) : nil
                    }
                    .offset(y: y)
                }
            }
            .offset(y: -down)
            RightClick { p, at in
                let hit = cards.last { c in
                    CGRect(x: min(flip(c.x), flip(c.x + c.width)), y: 14 + Double(c.line) * TimeCard.lineHeight - down, width: c.width, height: TimeCard.height).contains(p)
                }
                if let hit { ask(hit.dates, at) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
    }

    private func axis(_ marks: [TimeMark]) -> some View {
        Canvas { g, _ in
            let named = TimeMark.named(marks, x: x, width: width)
            let near = lit.flatMap { t in marks.min { abs($0.t - t) < abs($1.t - t) }?.t }
            for m in marks {
                let p = x(m.t)
                g.fill(Path(ellipseIn: CGRect(x: p - 4, y: 36, width: 8, height: 8)), with: .color(m.t == near ? HushTheme.text : m.big ? HushTheme.muted : Color(hex: "#3A3D43")))
                if named.contains(m.t) {
                    g.draw(Text(verbatim: m.text).font(.system(size: 12)).foregroundColor(m.big ? HushTheme.body : HushTheme.secondary), at: CGPoint(x: p, y: 16))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A card, and the line of its time under it.
private struct TimeCardView: View {
    let card: TimeCard
    let on: Bool
    let plot: Double
    let flip: (Double) -> Double
    let pick: () -> Void
    let light: (Bool) -> Void
    @State private var hover = false
    @FocusState private var focused: Bool

    private var bright: Bool { hover || focused }

    var body: some View {
        ZStack(alignment: .topLeading) {
            face.offset(x: min(flip(card.x), flip(card.x + card.width)))
            line.offset(y: TimeCard.height + 5).allowsHitTesting(false)
        }
    }

    private var face: some View {
        HStack(spacing: 11) {
            HStack(spacing: 6) {
                ForEach(card.icons, id: \.self) { Glyph($0, size: 12).frame(width: 15) }
                Text(verbatim: card.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    .foregroundColor(on || bright ? HushTheme.text : Color(hex: "#C9CCD1"))
            }
            .padding(.horizontal, 8)
            .frame(width: card.labelWidth, height: 32, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(hex: "#1B1D20")))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
            if !card.about.isEmpty {
                Text(verbatim: card.about).font(.system(size: 12.5)).lineLimit(1).foregroundColor(on || bright ? HushTheme.body : Color(hex: "#9CA1AA"))
                Spacer(minLength: 0)
            }
        }
        .foregroundColor(on || bright ? HushTheme.text : Color(hex: "#A4A9B2"))
        .padding(4)
        .frame(width: card.width, height: TimeCard.height, alignment: .leading)
        .environment(\.layoutDirection, appLayoutDirection)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color(hex: "#0C0D0F")))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(on ? HushTheme.accent : Color.white.opacity(bright ? 0.75 : 0.15), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .onTapGesture(perform: pick)
        .pointerStyle(.link)
        .onHover { hover = $0; light($0 || focused) }
        .help(Text(verbatim: card.dates.prefix(12).map { "\($0.item.title) · \($0.date.asSaid)" }.joined(separator: "\n") + (card.dates.count > 12 ? "\n…" : "")))
        .focusable(interactions: .activate)
        .focusEffectDisabled()
        .focused($focused)
        .onChange(of: focused) { _, f in light(f || hover) }
        .onKeyPress(keys: [.return, .space]) { _ in pick(); return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [card.name, card.about].filter { !$0.isEmpty }.joined(separator: ", ")))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, pick)
    }

    private var line: some View {
        Canvas { g, size in
            let color = on ? HushTheme.accent : bright ? HushTheme.text : card.lasts ? HushTheme.muted : HushTheme.secondary
            if card.lasts {
                let (a, b) = (flip(max(card.p, -9)), flip(min(card.q, plot + 9))), d = card.dates[0].date
                let sure = d.period && !d.about || d.until - d.since <= 1
                var p = Path()
                p.move(to: CGPoint(x: a, y: 3))
                p.addLine(to: CGPoint(x: b, y: 3))
                g.stroke(p, with: .color(color), style: sure ? StrokeStyle(lineWidth: 3, lineCap: .round) : StrokeStyle(lineWidth: 3, dash: [5, 4]))
            } else {
                let x = max(4, min(plot - 4, flip(card.p)))
                g.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: 0, width: 7, height: 7)), with: .color(color))
            }
        }
        .frame(width: max(plot, 1), height: 7)
        .accessibilityHidden(true)
    }
}

/// The wheel and the trackpad over the drawing: SwiftUI has no gesture for them.
private struct WheelCatcher: NSViewRepresentable {
    /// Where the list and the details are in the window: they keep their own wheel.
    let over: [CGRect]
    /// How much closer two fingers ask to come, and where the pointer is, from the left.
    let pinched: (Double, Double) -> Void
    /// How far it went each way, and where the pointer is.
    let turned: (Double, Double, Double) -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ v: Catcher, context: Context) { (v.over, v.pinched, v.turned) = (over, pinched, turned) }

    final class Catcher: NSView {
        var over: [CGRect] = []
        var pinched: ((Double, Double) -> Void)?
        var turned: ((Double, Double, Double) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] e in
                guard let self, let window, e.window == window, window.attachedSheet == nil, let page = window.contentView else { return e }
                let p = convert(e.locationInWindow, from: nil)
                guard bounds.contains(p), bounds.width > 0 else { return e }
                // the list, the sidebar and its panels are over the drawing
                let there = CGPoint(x: e.locationInWindow.x, y: page.bounds.height - e.locationInWindow.y)
                if SidebarPlace.panelOpen || SidebarPlace.frame.contains(there) || over.contains(where: { $0.contains(there) }) { return e }
                if e.type == .magnify {
                    pinched?(e.magnification, p.x)
                    return nil
                }
                let k: Double = e.hasPreciseScrollingDeltas ? 1 : 12
                turned?(e.scrollingDeltaX * k, e.scrollingDeltaY * k, p.x)
                return nil
            }
        }
    }
}
