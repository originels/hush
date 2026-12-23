import SwiftUI

/// The window to add an entity: one required box at the top, the type as a grid of
/// buttons, optional details that only appear once picked, a description, then Cancel / Add.
struct AddEntitySheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    /// Where its card goes on the graph; a free place otherwise.
    var at: CGPoint? = nil

    @State private var value = ""
    @State private var text = ""
    @State private var entityType = "autre"
    @State private var drafts: [DetailDraft] = []
    /// The menu « Plus de types », and the family it shows.
    @State private var moreOpen = false
    /// The most the middle part can take in the window.
    @State private var room = max(320, ((NSApp.mainWindow ?? NSApp.keyWindow)?.frame.height ?? 760) - 190)
    @State private var openGroup: String?
    @FocusState private var focused: Bool
    @FocusState private var detailFocus: DetailFocus?

    /// Shown as buttons; the rest sits under « Plus de types ».
    static let mainTypes = ["e-mail", "téléphone", "pseudo", "personne", "ip", "domaine", "autre"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            line
            // with many details the middle scrolls: the title and the buttons stay in the window
            ScrollViewReader { proxy in
                UpTo(height: room) { ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        mainField
                        typeGrid
                        detailsSection.zIndex(1)
                        descriptionSection
                    }
                    .padding(.horizontal, 26)
                    .padding(.vertical, 22)
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize) }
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
                    TypeMenu(button: geo[anchor], size: geo.size, current: entityType, group: $openGroup,
                             pick: choose) { moreOpen = false }
                }
            }
        }
        .onAppear {
            focused = true
            if drafts.isEmpty { drafts = [DetailDraft(name: "", value: "")] }
        }
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Nouvelle entité").font(.system(size: 16, weight: .bold)).foregroundColor(HushTheme.text)
                Text("Seule la première case est obligatoire. Tu pourras tout changer ensuite.")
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

    private var line: some View {
        Rectangle().fill(Color.white.opacity(0.10)).frame(height: 0.75)
    }

    private var mainField: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Qu'est-ce que tu ajoutes ?").font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
            TextField((EntityTypes.kind(entityType) ?? EntityTypes.other).example, text: $value)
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
            openGroup = picked ? EntityTypes.groups.first { $0.kinds.contains { $0.key == entityType } }?.id : nil
            moreOpen.toggle()
        } label: {
            HStack(spacing: 7) {
                if picked {
                    Image(systemName: EntityTypes.symbol(entityType)).font(.system(size: 12.5))
                        .foregroundColor(HushTheme.accent)
                }
                Text(picked ? EntityTypes.label(entityType) : tr("Plus de types"))
                    .font(.system(size: 12.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 2)
                Image(systemName: moreOpen ? "chevron.up" : "chevron.down").font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(picked ? HushTheme.accent : HushTheme.text)
            }
            .foregroundColor(HushTheme.text)
            .padding(.horizontal, 11)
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

    /// The chips still to offer: the type's own details and the common ones, minus those already open.
    private var chips: [String] {
        let open = Set(drafts.map { FieldCatalog.stored($0.name) })
        return FieldCatalog.suggestions(type: entityType).filter { !open.contains($0) }
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Détails (facultatif)").font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
                Text("Choisis ce que tu sais. Ce qui reste vide est ignoré.")
                    .font(.system(size: 12)).foregroundColor(HushTheme.secondary)
            }
            ForEach(drafts) { d in
                let id = d.id
                DetailRow(draft: draftBinding(d.id), focus: $detailFocus,
                          used: Set(drafts.filter { $0.id != id }.map { FieldCatalog.stored($0.name) })) {
                    detailFocus = nil
                    withAnimation(.easeOut(duration: 0.15)) { drafts.removeAll { $0.id == id } }
                }
            }
            WrapLayout(spacing: 8) {
                ForEach(chips, id: \.self) { key in
                    chip(FieldCatalog.label(key), accent: false) { open(key) }
                }
                chip(tr("Autre champ…"), accent: true) { open("") }
            }
        }
    }

    private func chip(_ label: String, accent: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 10.5, weight: .semibold))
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
        var d = DetailDraft(name: key.isEmpty ? "" : FieldCatalog.label(key), value: "")
        // the blank line is used first
        if let i = drafts.firstIndex(where: { clean($0.name).isEmpty && clean($0.value).isEmpty }) {
            drafts[i].name = d.name
            d = drafts[i]
        } else {
            withAnimation(.easeOut(duration: 0.15)) { drafts.append(d) }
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
            Spacer()
            Button { dismiss() } label: {
                Text("Annuler").font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text)
                    .padding(.horizontal, 16).frame(height: 34)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: add) {
                Text("Ajouter l'entité").font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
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

    /// A line found by its id, not its place: removing a line never leaves a box reading a gone index.
    private func draftBinding(_ id: UUID) -> Binding<DetailDraft> {
        Binding(
            get: { drafts.first { $0.id == id } ?? DetailDraft(name: "", value: "") },
            set: { v in if let i = drafts.firstIndex(where: { $0.id == id }) { drafts[i] = v } }
        )
    }

    private func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var valid: Bool {
        !clean(value).isEmpty
    }

    // MARK: Add

    private func add() {
        guard valid else { return }
        let d = DetailValues(drafts)
        let body = clean(text).isEmpty ? nil : text
        store.addItem(kind: .entity, title: clean(value), text: body, url: d.url, entityType: entityType,
                      source: d.source, tags: d.tags, fields: d.asArgs, at: at)
        dismiss()
    }
}

/// Its content at its own height, up to a limit.
private struct UpTo: Layout {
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

/// The types by family, under the button « Plus de types »: a family opens its types on the left.
private struct TypeMenu: View {
    let button: CGRect
    let size: CGSize
    let current: String
    @Binding var group: String?
    let pick: (String) -> Void
    let close: () -> Void

    @State private var hovered: String?

    private let width: CGFloat = 232
    private let row: CGFloat = 33
    private let kindRow: CGFloat = 47
    private let margin: CGFloat = 12

    private var origin: CGPoint {
        let h = CGFloat(EntityTypes.groups.count + 1) * row + 23
        return CGPoint(x: button.maxX - width, y: max(margin, min(button.maxY + 6, size.height - h - margin)))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture(perform: close)
            families.offset(x: origin.x, y: origin.y)
            if let i = EntityTypes.groups.firstIndex(where: { $0.id == group }) {
                let h = CGFloat(EntityTypes.groups[i].kinds.count) * kindRow + 12
                let y = origin.y + row + 17 + CGFloat(i) * row
                kinds(EntityTypes.groups[i])
                    .frame(width: origin.x - 6 - margin)
                    .offset(x: margin, y: max(margin, min(y - 6, size.height - h - margin)))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private var families: some View {
        VStack(spacing: 0) {
            line("autre", "doc", tr("Personnalisé / autre"), arrow: false) { pick(EntityTypes.other.key) }
                .padding(.horizontal, 6).padding(.vertical, 5)
            Rectangle().fill(Color.white.opacity(0.10)).frame(height: 1)
            VStack(spacing: 0) {
                ForEach(EntityTypes.groups) { g in
                    line(g.id, g.symbol, g.label, arrow: true) { group = g.id }
                }
            }
            .padding(6)
        }
        .frame(width: width)
        .background(panel)
    }

    private func line(_ id: String, _ symbol: String, _ label: String, arrow: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol).font(.system(size: 13)).frame(width: 18)
                Text(verbatim: label).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if arrow { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)) }
            }
            .foregroundColor(HushTheme.text)
            .padding(.horizontal, 9)
            .frame(height: row)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(HushTheme.accent.opacity(group == id || hovered == id ? 0.16 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hovered = id
                // a short wait: crossing a line on the way to the types does not change the family
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    if hovered == id { group = arrow ? id : nil }
                }
            } else if hovered == id {
                hovered = nil
            }
        }
    }

    private func kinds(_ g: EntityGroup) -> some View {
        VStack(spacing: 0) {
            ForEach(g.kinds) { k in
                Button { pick(k.key) } label: {
                    HStack(spacing: 11) {
                        Image(systemName: k.symbol.replacingOccurrences(of: ".fill", with: "")).font(.system(size: 13)).frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: EntityTypes.label(k.key)).font(.system(size: 13, weight: .medium))
                            Text(verbatim: k.hint).font(.system(size: 11)).foregroundColor(HushTheme.secondary)
                                .minimumScaleFactor(0.8)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 4)
                        if k.key == current {
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundColor(HushTheme.accent)
                        }
                    }
                    .foregroundColor(HushTheme.text)
                    .padding(.horizontal, 9)
                    .frame(height: kindRow)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(HushTheme.accent.opacity(hovered == "kind:" + k.key ? 0.16 : 0)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { hovered = "kind:" + k.key } else if hovered == "kind:" + k.key { hovered = nil }
                }
            }
        }
        .padding(6)
        .background(panel)
    }

    private var panel: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(hex: "#0B0C0F"))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
            .shadow(color: .black.opacity(0.6), radius: 18, y: 8)
    }
}
