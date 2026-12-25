import AppKit
import SwiftUI

/// What the pointer does on the graph, chosen in the bar at the top.
enum GraphTool: String, CaseIterable {
    case select, hand, arrow, pen, text, sticky, frame
    /// These three are in the + menu.
    case box, oval, marker

    static let bar: [GraphTool] = [.select, .hand, .arrow, .pen, .text, .sticky, .frame]
    static let more: [GraphTool] = [.box, .oval, .marker]

    /// The mark drawn by dragging from one corner to the other.
    var area: GraphMark.Kind? {
        switch self {
        case .frame: .area
        case .box: .box
        case .oval: .oval
        default: nil
        }
    }

    var title: String {
        switch self {
        case .select: tr("Sélectionner")
        case .hand: tr("Déplacer la vue")
        case .arrow: tr("Relier deux cartes")
        case .pen: tr("Dessiner")
        case .text: tr("Écrire un texte")
        case .sticky: tr("Poser un pense-bête")
        case .frame: tr("Tracer un cadre")
        case .box: tr("Rectangle")
        case .oval: tr("Ellipse")
        case .marker: tr("Surligneur")
        }
    }

    var key: Character {
        switch self {
        case .select: "v"
        case .hand: "h"
        case .arrow: "a"
        case .pen: "p"
        case .text: "t"
        case .sticky: "n"
        case .frame: "f"
        case .box: "r"
        case .oval: "o"
        case .marker: "s"
        }
    }

    var pointer: PointerStyle {
        switch self {
        case .select: .default
        case .hand: .grabIdle
        case .text: .horizontalText
        default: .rectSelection
        }
    }
}

/// What a card is on the graph; the item itself is untouched.
struct CardFlags: Codable, Hashable {
    var hidden: Bool?
    var locked: Bool?
    /// Shown on the graph although it is in a folder.
    var shown: Bool?
    /// Its picture is blurred until someone asks to see it. Only for the eyes: the file is not protected further.
    var spoiler: Bool?
    /// A file added on the page of files, that nobody put on the graph yet. `hidden` goes with it: that is what
    /// the versions before this one look at.
    var aside: Bool?

    /// Back on the graph, whatever kept it away.
    mutating func bring(inFolder: Bool) {
        hidden = nil
        aside = nil
        if inFolder { shown = true }
    }
}

/// How one value looks on its card. Only for the graph: the detail itself is untouched.
struct ValueFace: Codable, Hashable {
    /// A name for this card only.
    var name: String?
    var color: String?
    /// badge, large, code or bar; plain text otherwise.
    var style: String?
    var key: Bool?
    var masked: Bool?
    var hidden: Bool?

    static let colors: [(name: String, color: Color)] = [
        ("amber", Color(hex: "#E2B53E")), ("green", Color(hex: "#5BC469")), ("blue", Color(hex: "#4C84F0")),
        ("pink", Color(hex: "#DB5599")), ("red", Color(hex: "#DE524C")),
    ]

    var tint: Color? { Self.colors.first { $0.name == color }?.color }
}

/// Something drawn on the graph beside the cards. Kept in the investigation's `board`, one entry each.
struct GraphMark: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case ink, marker, label, sticky, area, box, oval
        /// From older versions, not drawn any more: an image laid on the graph. It is now the card of `item`, at the same place.
        case picture
        /// Not drawn: the size given by hand to the card of `item`.
        case size
        /// Not drawn: how the values on the card of `item` are shown.
        case faces
        /// Not drawn: what `item`'s card is on the graph (hidden, locked…).
        case flags
        /// Not drawn: `item` is the report.
        case report
    }

    var id = UUID().uuidString.lowercased()
    var type: Kind
    var x: Double
    var y: Double
    var w: Double
    var h: Double
    /// A stroke's points, from the mark's top left corner.
    var points: [[Double]]?
    var text: String?
    var color: String?
    /// The item a setting is about.
    var item: UUID?
    var faces: [String: ValueFace]?
    var flags: CardFlags?
    /// When it was drawn: the newest is on top.
    var z = Date().timeIntervalSinceReferenceDate

    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }

    var tint: Color {
        if let c = color.flatMap(CardColor.init(rawValue:)) { return c.color }
        switch type {
        case .ink, .label, .box, .oval, .picture, .size, .faces, .flags, .report: return HushTheme.body
        case .sticky, .marker: return CardColor.amber.color
        case .area: return CardColor.grey.color
        }
    }

    static let fontSize: CGFloat = 16
    static let inkStyle = StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
    static let markerStyle = StrokeStyle(lineWidth: 18, lineCap: .round, lineJoin: .round)

    /// Something to see on the graph, not a card's settings.
    var isDrawn: Bool { ![.picture, .size, .faces, .flags, .report].contains(type) }
    var isStroke: Bool { type == .ink || type == .marker }
    /// Frames and shapes are drawn under the cards.
    var isBehind: Bool { type == .area || type == .box || type == .oval }
    var hasText: Bool { !isStroke }
    var resizes: Bool { !isStroke && type != .label }

    static func scaled(_ s: StrokeStyle, _ zoom: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: s.lineWidth * zoom, lineCap: .round, lineJoin: .round)
    }

    /// A text is as large as what it says.
    mutating func fitText() {
        guard type == .label else { return }
        let s = (text?.isEmpty == false ? text! : " ") as NSString
        let b = s.boundingRect(with: CGSize(width: 2000, height: 2000), options: [.usesLineFragmentOrigin],
                               attributes: [.font: NSFont.systemFont(ofSize: Self.fontSize, weight: .medium)])
        w = max(24, b.width.rounded(.up) + 6)
        h = max(22, b.height.rounded(.up) + 4)
    }

    /// The size given to the card of an item.
    static func size(of item: UUID, _ s: CGSize) -> GraphMark {
        GraphMark(id: "size-\(item.uuidString.lowercased())", type: .size, x: 0, y: 0, w: s.width, h: s.height, item: item)
    }

    static func flags(of item: UUID, _ f: CardFlags) -> GraphMark {
        GraphMark(id: "flags-\(item.uuidString.lowercased())", type: .flags, x: 0, y: 0, w: 0, h: 0, item: item, flags: f)
    }

    /// A stroke from the points the pointer went through.
    static func ink(_ pts: [CGPoint], _ type: Kind) -> GraphMark {
        let xs = pts.map(\.x), ys = pts.map(\.y)
        let x = xs.min() ?? 0, y = ys.min() ?? 0
        func r(_ v: CGFloat) -> Double { (v * 10).rounded() / 10 }
        return GraphMark(type: type, x: r(x), y: r(y), w: max(1, r((xs.max() ?? x) - x)), h: max(1, r((ys.max() ?? y) - y)),
                         points: pts.map { [r($0.x - x), r($0.y - y)] })
    }

    /// A smooth line through points.
    static func path(_ pts: [CGPoint]) -> Path {
        var p = Path()
        guard let first = pts.first else { return p }
        p.move(to: first)
        if pts.count < 3 {
            p.addLine(to: pts.last!.x == first.x && pts.last!.y == first.y ? CGPoint(x: first.x + 0.1, y: first.y) : pts.last!)
            return p
        }
        for i in 1..<(pts.count - 1) {
            p.addQuadCurve(to: CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2), control: pts[i])
        }
        p.addLine(to: pts.last!)
        return p
    }

    func inkPath(_ zoom: CGFloat) -> Path {
        Self.path((points ?? []).filter { $0.count == 2 }.map { CGPoint(x: $0[0] * zoom, y: $0[1] * zoom) })
    }
}

/// An entry of the board this version does not know is skipped, not an error.
extension GraphMark {
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decode(Kind.self, forKey: .type)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        w = try c.decode(Double.self, forKey: .w)
        h = try c.decode(Double.self, forKey: .h)
        points = try c.decodeIfPresent([[Double]].self, forKey: .points)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        color = try c.decodeIfPresent(String.self, forKey: .color)
        item = try c.decodeIfPresent(UUID.self, forKey: .item)
        faces = try c.decodeIfPresent([String: ValueFace].self, forKey: .faces)
        flags = try c.decodeIfPresent(CardFlags.self, forKey: .flags)
        // the first versions for Windows and Linux left it out of a card's settings
        z = try c.decodeIfPresent(Double.self, forKey: .z) ?? 0
    }
}

struct LenientMark: Decodable {
    let mark: GraphMark?
    init(from d: Decoder) throws { mark = try? GraphMark(from: d) }
}

/// Where a mark takes the pointer: on the stroke, on a frame's edge and name, anywhere on the others.
private struct MarkShape: Shape {
    let mark: GraphMark
    let zoom: CGFloat

    func path(in r: CGRect) -> Path {
        switch mark.type {
        case .ink:
            return mark.inkPath(zoom).strokedPath(StrokeStyle(lineWidth: 12, lineCap: .round))
        case .marker:
            return mark.inkPath(zoom).strokedPath(GraphMark.scaled(GraphMark.markerStyle, zoom))
        case .oval:
            return Path(ellipseIn: r)
        case .area:
            var p = Path(r).strokedPath(StrokeStyle(lineWidth: 10))
            p.addRect(CGRect(x: 0, y: 0, width: min(r.width, 180), height: 28))
            return p
        case .label, .sticky, .box, .picture, .size, .faces, .flags, .report:
            return Path(r)
        }
    }
}

struct MarkView: View {
    let mark: GraphMark
    let zoom: CGFloat
    let selected: Bool
    /// The text being written, when this mark is the one being edited.
    let editing: Binding<String>?
    let commit: () -> Void
    /// Return or escape: the keyboard goes back to the graph.
    let done: () -> Void
    @FocusState private var focus: Bool

    var body: some View {
        content
            .contentShape(MarkShape(mark: mark, zoom: zoom))
    }

    @ViewBuilder
    private var content: some View {
        switch mark.type {
        case .ink:
            mark.inkPath(zoom)
                .stroke(mark.tint, style: GraphMark.scaled(GraphMark.inkStyle, zoom))
                .shadow(color: selected ? HushTheme.accent : .clear, radius: 4)
        case .marker:
            mark.inkPath(zoom)
                .stroke(mark.tint.opacity(0.38), style: GraphMark.scaled(GraphMark.markerStyle, zoom))
                .shadow(color: selected ? HushTheme.accent : .clear, radius: 4)
        case .box:
            shape(RoundedRectangle(cornerRadius: HushTheme.corner * zoom, style: .continuous))
        case .oval:
            shape(Ellipse())
        case .picture, .size, .faces, .flags, .report:
            EmptyView()
        case .label:
            words(size: GraphMark.fontSize, weight: .medium, color: mark.tint)
                .fixedSize()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(selected ? HushTheme.accent : .clear, lineWidth: 1).padding(-4))
        case .sticky:
            words(size: 13, weight: .regular, color: HushTheme.text)
                .padding(12 * zoom)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: HushTheme.corner * zoom, style: .continuous).fill(Color(hex: "#0D0E12")))
                .background(RoundedRectangle(cornerRadius: HushTheme.corner * zoom, style: .continuous).fill(.black))
                .overlay(RoundedRectangle(cornerRadius: HushTheme.corner * zoom, style: .continuous).fill(mark.tint.opacity(0.14)).allowsHitTesting(false))
                .overlay(RoundedRectangle(cornerRadius: HushTheme.corner * zoom, style: .continuous)
                    .strokeBorder(mark.tint.opacity(selected ? 1 : 0.45), lineWidth: selected ? 1.5 : 1))
                .clipped()
        case .area:
            words(size: 12, weight: .semibold, color: mark.tint, prompt: tr("Cadre"))
                .lineLimit(1)
                .padding(.horizontal, 10 * zoom).padding(.vertical, 7 * zoom)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: HushTheme.corner * zoom, style: .continuous).fill(mark.tint.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: HushTheme.corner * zoom, style: .continuous)
                    .strokeBorder(selected ? HushTheme.accent : mark.tint.opacity(0.5), lineWidth: selected ? 1.5 : 1))
        }
    }

    private func shape<S: InsettableShape>(_ s: S) -> some View {
        words(size: 14, weight: .medium, color: mark.tint)
            .multilineTextAlignment(.center)
            .padding(10 * zoom)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(s.fill(mark.tint.opacity(0.05)))
            .overlay(s.strokeBorder(selected ? HushTheme.accent : mark.tint.opacity(0.8), lineWidth: 1.8 * max(zoom, 0.5)))
    }

    @ViewBuilder
    private func words(size: CGFloat, weight: Font.Weight, color: Color, prompt: String = "") -> some View {
        if let editing {
            TextField(prompt, text: editing, axis: mark.type == .area ? .horizontal : .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: size * zoom, weight: weight))
                .foregroundColor(color)
                .frame(minWidth: 60 * zoom)
                .focused($focus)
                .onSubmit(done)
                .onExitCommand(perform: done)
                .onAppear { DispatchQueue.main.async { focus = true } }
                .onChange(of: focus) { old, now in if old && !now { commit() } }
        } else {
            Text(verbatim: mark.text?.isEmpty == false ? mark.text! : prompt)
                .font(.system(size: size * zoom, weight: weight))
                .foregroundColor(color)
        }
    }
}

/// The bar at the top of the graph: the tools, then + and its menu.
struct GraphToolbar: View {
    @Binding var tool: GraphTool
    @Binding var open: Bool
    let addEntity: () -> Void
    let attach: () -> Void

    var body: some View {
        bar.overlay(alignment: .topTrailing) {
            if open { menu.offset(y: 54) }
        }
    }

    private var menu: some View {
        VStack(alignment: .leading, spacing: 2) {
            GraphMenuRow(title: tr("Nœud personnalisé"), symbol: "", key: "") { open = false; addEntity() }
            GraphMenuRow(title: tr("Pièce jointe"), symbol: "paperclip", key: "") { open = false; attach() }
            ForEach(GraphTool.more, id: \.self) { t in
                GraphMenuRow(title: t.title, symbol: t == .box ? "square" : (t == .oval ? "circle" : "highlighter"), key: String(t.key).uppercased()) {
                    open = false
                    tool = t
                }
            }
        }
        .padding(6)
        .frame(width: 230)
        .floatingPanel()
        .shadow(color: .black.opacity(0.6), radius: 14, y: 6)
    }

    private var bar: some View {
        HStack(spacing: 4) {
            ForEach(GraphTool.bar, id: \.self) { t in
                GraphToolButton(on: tool == t, help: "\(t.title) — \(String(t.key).uppercased())", action: { open = false; tool = t }) { icon(t) }
            }
            Rectangle().fill(Color.white.opacity(0.14)).frame(width: 1, height: 20).padding(.horizontal, 5)
            GraphToolButton(on: open || GraphTool.more.contains(tool), help: tr("Ajouter au graphe"), action: { open.toggle() }) { Image(systemName: "plus") }
        }
        .padding(5)
        .floating(Capsule())
        .shadow(color: .black.opacity(0.6), radius: 12, y: 5)
    }

    @ViewBuilder
    private func icon(_ t: GraphTool) -> some View {
        switch t {
        case .select: Image(systemName: "cursorarrow")
        case .hand: Image(systemName: "hand.raised")
        case .arrow: Image(systemName: "arrow.up.right")
        case .pen: Image(systemName: "pencil.line")
        case .text: Text(verbatim: "T").font(.system(size: 18, weight: .medium, design: .serif))
        case .sticky: NoteIcon().stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)).frame(width: 15, height: 15)
        case .frame: FrameIcon().stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round)).frame(width: 15, height: 15)
        case .box, .oval, .marker: EmptyView()
        }
    }
}

/// Two upright and two level lines crossing: a frame.
private struct FrameIcon: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for k in [0.24, 0.76] {
            p.move(to: CGPoint(x: r.minX + r.width * k, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + r.width * k, y: r.maxY))
            p.move(to: CGPoint(x: r.minX, y: r.minY + r.height * k)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * k))
        }
        return p
    }
}

/// A sheet with its bottom right corner folded.
private struct NoteIcon: Shape {
    func path(in r: CGRect) -> Path {
        let f = r.width * 0.4, c: CGFloat = 2.5
        var p = Path()
        p.move(to: CGPoint(x: r.maxX, y: r.maxY - f))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.minY), radius: c)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.maxY), radius: c)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.maxX, y: r.maxY), radius: c)
        p.addLine(to: CGPoint(x: r.maxX - f, y: r.maxY))
        p.closeSubpath()
        p.move(to: CGPoint(x: r.maxX - f, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - f, y: r.maxY - f))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - f))
        return p
    }
}

private struct GraphMenuRow: View {
    let title: String
    let symbol: String
    let key: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                if symbol.isEmpty {
                    NodesIcon().stroke(style: StrokeStyle(lineWidth: 1.4, lineCap: .round)).frame(width: 15, height: 15).frame(width: 20)
                } else {
                    Image(systemName: symbol).font(.system(size: 14)).frame(width: 20)
                }
                Text(verbatim: title).font(.system(size: 13, weight: .medium))
                Spacer(minLength: 8)
                Text(verbatim: key).font(.system(size: 11)).foregroundColor(HushTheme.muted)
            }
            .foregroundColor(HushTheme.text)
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(hover ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private struct GraphToolButton<Icon: View>: View {
    let on: Bool
    let help: String
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            icon()
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(on ? HushTheme.onPrimary : HushTheme.body)
                .frame(width: 36, height: 36)
                .background(Circle()
                    .fill(on ? HushTheme.accent : Color.white.opacity(hover ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}
