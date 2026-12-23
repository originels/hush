import AppKit
import SwiftUI

/// The modal opened by a double-click: an item or an arrow.
struct OpenedSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let target: Opened

    var body: some View {
        Group {
            switch target {
            case .item(let u):
                if let item = store.item(u) {
                    CardSheet(editing: item)
                } else {
                    gone
                }
            case .link:
                if let l = store.selectedLink {
                    LinkInspector(link: l).frame(width: 540, height: 400)
                } else {
                    gone
                }
            }
        }
        .background(Color.black)
    }

    private var gone: some View {
        VStack(spacing: 12) {
            Text("Cet élément n'existe plus.").font(.system(size: 13)).foregroundColor(HushTheme.secondary)
            Button("Fermer") { dismiss() }.buttonStyle(HushButtonStyle())
        }
        .frame(width: 540, height: 200)
    }
}

/// The selected arrow: what it says, its direction, its removal.
struct LinkInspector: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let link: GraphLink
    @State private var label = ""
    @FocusState private var focus: Bool

    var body: some View {
        let from = store.item(link.from), to = store.item(link.to)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Flèche", systemImage: "arrow.right").font(.system(size: 11, weight: .semibold)).foregroundColor(HushTheme.secondary)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundColor(HushTheme.muted)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                }

                VStack(spacing: 6) {
                    end(from)
                    HStack(spacing: 6) {
                        Rectangle().fill(Color.white.opacity(0.15)).frame(width: 1, height: 14)
                        Text(link.label.isEmpty ? tr("sans libellé") : link.label)
                            .font(.system(size: 11, weight: .medium)).foregroundColor(HushTheme.secondary)
                        Image(systemName: "arrow.down").font(.system(size: 9, weight: .bold)).foregroundColor(HushTheme.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 18)
                    end(to)
                }

                HushLabel("Ce que la flèche veut dire")
                HushField(placeholder: "résout vers, possède, a écrit…", text: $label)
                    .focused($focus)
                    .onSubmit { store.relabel(link, label) }
                FlowChips(items: LinkPresets.all, selected: label) { p in
                    label = p
                    store.relabel(link, p)
                }
                if label != link.label {
                    Button("Enregistrer") { store.relabel(link, label) }
                        .buttonStyle(HushButtonStyle(primary: true))
                }

                HStack(spacing: 6) {
                    Button { store.reverse(link) } label: { Label("Inverser", systemImage: "arrow.left.arrow.right") }
                        .buttonStyle(HushButtonStyle())
                    Spacer()
                    Button("Supprimer", role: .destructive) {
                        store.removeLink(link)
                        dismiss()
                    }
                    .buttonStyle(HushButtonStyle(danger: true))
                    Button("Fermer") {
                        if label != link.label { store.relabel(link, label) }
                        dismiss()
                    }
                    .buttonStyle(HushButtonStyle(primary: true))
                }
            }
            .padding(20)
        }
        .onAppear {
            label = link.label
            if link.label.isEmpty { focus = true }
        }
        .onChange(of: link) { _, l in label = l.label }
    }

    private func end(_ item: Item?) -> some View {
        Button { if let u = item?.uuid { store.openItem(u) } } label: {
            HStack(spacing: 8) {
                Glyph(item?.symbol ?? "questionmark", size: 11, weight: .semibold)
                   .foregroundColor(item?.tint ?? HushTheme.muted)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill((item?.tint ?? HushTheme.muted).opacity(0.15)))
                Text(item?.title ?? "?").font(.system(size: 12.5, weight: .semibold)).foregroundColor(HushTheme.text).lineLimit(1)
                Spacer()
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.035)))
        }
        .buttonStyle(.plain)
    }
}

/// Small tappable suggestions that wrap onto several lines.
struct FlowChips: View {
    let items: [String]
    let selected: String
    let pick: (String) -> Void

    var body: some View {
        FlowLayout(spacing: 5) {
            ForEach(items, id: \.self) { p in
                Button { pick(p) } label: {
                    Text(p)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(p == selected ? HushTheme.onPrimary : HushTheme.body)
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(Capsule().fill(p == selected ? HushTheme.text : Color.white.opacity(0.05)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(p == selected ? 0 : 0.08), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 260
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > width && x > 0 { x = 0; y += row + spacing; row = 0 }
            x += s.width + spacing
            row = max(row, s.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX && x > bounds.minX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            row = max(row, s.height)
        }
    }
}
