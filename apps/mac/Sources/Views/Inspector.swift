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
                    Inspector(item: item)
                } else {
                    gone
                }
            case .link:
                if let l = store.selectedLink {
                    LinkInspector(link: l)
                } else {
                    gone
                }
            }
        }
        .frame(width: 540, height: target == .link ? 400 : 640)
        .background(Color.black)
    }

    private var gone: some View {
        VStack(spacing: 12) {
            Text("Cet élément n'existe plus.").font(.system(size: 13)).foregroundColor(HushTheme.secondary)
            Button("Fermer") { dismiss() }.buttonStyle(HushButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// An item in the modal: see it, edit it, personalise it, delete it; its links and its own history.
struct Inspector: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let item: Item
    @State private var deleted = false

    @State private var title = ""
    @State private var text = ""
    @State private var source = ""
    @State private var url = ""
    @State private var tags = ""
    @State private var drafts: [DetailDraft] = []
    @FocusState private var detailFocus: DetailFocus?
    @State private var showHistory = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    if item.kind == .entity {
                        Menu {
                            ForEach(EntityTypes.all, id: \.self) { t in
                                Button { store.update(item.uuid, ["entity_type": t]) } label: {
                                    Label(EntityTypes.label(t), systemImage: EntityTypes.symbol(t))
                                }
                            }
                        } label: {
                            Label(item.typeLabel, systemImage: item.symbol)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .font(.system(size: 11, weight: .semibold))
                        .tint(item.tint)
                        .help("Changer le type")
                    } else {
                        Label(item.typeLabel, systemImage: item.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(item.tint)
                    }
                    Spacer()
                    Button { store.update(item.uuid, ["starred": !(item.starred ?? false)]) } label: {
                        Image(systemName: item.starred == true ? "star.fill" : "star")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(item.starred == true ? Color(hex: "#F5B544") : HushTheme.muted)
                    }
                    .buttonStyle(.plain)
                    .help("Mettre en avant")
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundColor(HushTheme.muted)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Fermer (les changements sont enregistrés)")
                }

                TextField("Titre", text: $title, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(HushTheme.text)
                    .onSubmit(saveTitle)

                HStack(spacing: 7) {
                    ForEach(CardColor.allCases) { c in
                        let on = item.color == c.rawValue
                        Button { store.update(item.uuid, ["color": on ? "" : c.rawValue]) } label: {
                            Circle().fill(c.color)
                                .frame(width: 14, height: 14)
                                .overlay(Circle().strokeBorder(Color.white, lineWidth: on ? 2 : 0))
                                .padding(2)
                                .overlay(Circle().strokeBorder(on ? c.color : .clear, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help(c.label)
                    }
                    Spacer()
                }

                if let f = item.file {
                    HushCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.name).font(.system(size: 12, weight: .medium)).foregroundColor(HushTheme.text).lineLimit(1)
                                Text("\(f.size.humanSize) · \(f.mime)").font(.system(size: 10.5)).foregroundColor(HushTheme.muted)
                            }
                            Spacer()
                        }
                        Text(verbatim: "SHA-256 \(f.sha256.prefix(16))…")
                            .font(.system(size: 10, design: .monospaced)).foregroundColor(HushTheme.muted)
                            .textSelection(.enabled)
                            .help(f.sha256)
                        HStack(spacing: 6) {
                            Button("Ouvrir") { store.preview(item) }.buttonStyle(HushButtonStyle(primary: true))
                            Button("Exporter…") { store.export(item) }.buttonStyle(HushButtonStyle())
                        }
                    }
                }

                if item.kind == .link || !(item.url ?? "").isEmpty {
                    HushLabel(verbatim: item.kind == .link ? tr("Adresse") : tr("Lien"))
                    HStack(spacing: 6) {
                        HushField(placeholder: "https://…", text: $url)
                        Button { if let u = URL(string: url) { NSWorkspace.shared.open(u) } } label: {
                            Image(systemName: "arrow.up.forward.square")
                        }
                        .buttonStyle(HushButtonStyle())
                        .help("Ouvrir dans le navigateur")
                    }
                }

                if item.kind != .folder {
                    HushLabel("Notes")
                    TextEditor(text: $text)
                        .font(.system(size: 12.5))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 120)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.045)))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.07), lineWidth: 0.75))
                }

                HushLabel("Source")
                HushField(placeholder: "Où tu l'as trouvé", text: $source)

                HushLabel("Étiquettes")
                HushField(placeholder: "Séparés par des virgules", text: $tags)

                if item.kind != .folder {
                    HStack {
                        HushLabel("Détails")
                        Spacer()
                        Button {
                            let d = DetailDraft(name: "", value: "")
                            drafts.append(d)
                            DispatchQueue.main.async { detailFocus = .name(d.id) }
                        } label: {
                            Label("Ajouter un détail", systemImage: "plus").font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(HushTheme.accent)
                    }
                    ForEach(drafts) { d in
                        let id = d.id
                        DetailRow(draft: draftBinding(d.id), focus: $detailFocus,
                                  used: Set(drafts.filter { $0.id != id }.map { FieldCatalog.stored($0.name) })
                                      .union([FieldCatalog.source, FieldCatalog.link, FieldCatalog.tags])) {
                            detailFocus = nil
                            drafts.removeAll { $0.id == id }
                        }
                    }
                    .zIndex(1)
                }

                if dirty {
                    Button("Enregistrer", action: save)
                        .buttonStyle(HushButtonStyle(primary: true))
                        .keyboardShortcut("s")
                }

                let links = (store.current?.tree.links ?? []).filter { $0.from == item.uuid || $0.to == item.uuid }
                HStack {
                    HushLabel("Liens")
                    Spacer()
                    Menu {
                        ForEach(store.items.filter { $0.uuid != item.uuid && $0.kind != .folder }) { o in
                            Button(o.title) { store.link(item.uuid, o.uuid, label: "") }
                        }
                    } label: {
                        Label("Relier à", systemImage: "plus")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .font(.system(size: 11, weight: .medium))
                }
                if !links.isEmpty {
                    ForEach(links, id: \.self) { l in
                        let out = l.from == item.uuid
                        let other = store.item(out ? l.to : l.from)
                        Button { store.openLink(l) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: out ? "arrow.right" : "arrow.left").font(.system(size: 9.5, weight: .bold)).foregroundColor(HushTheme.muted)
                                if !l.label.isEmpty {
                                    Text(l.label).font(.system(size: 11)).foregroundColor(HushTheme.secondary)
                                }
                                Text(other?.title ?? "?").font(.system(size: 11.5, weight: .medium)).foregroundColor(HushTheme.text).lineLimit(1)
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                HushLabel("Ajouté")
                Text("\(item.created.formatted(date: .long, time: .shortened)) par \(item.addedBy)")
                    .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)

                Button(showHistory ? "Masquer son historique" : "Voir son historique") { showHistory.toggle() }
                    .buttonStyle(HushButtonStyle())
                if showHistory {
                    ForEach(Array(store.itemHistory(item.uuid).enumerated()), id: \.offset) { _, entry in
                        let (v, state) = entry
                        HStack(alignment: .top, spacing: 8) {
                            Text(v.short.prefix(7)).font(.system(size: 10, design: .monospaced)).foregroundColor(HushTheme.muted)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(state.map { "« \($0.title) »" } ?? tr("supprimé")).font(.system(size: 11)).foregroundColor(HushTheme.body)
                                Text("\(v.date.formatted(date: .abbreviated, time: .shortened)) · \(v.author)")
                                    .font(.system(size: 10)).foregroundColor(HushTheme.muted)
                            }
                        }
                    }
                }

                Divider().overlay(HushTheme.line).padding(.vertical, 4)
                HStack {
                    Button("Mettre à la corbeille", role: .destructive) {
                        deleted = true
                        store.delete(item.uuid)
                        dismiss()
                    }
                    .buttonStyle(HushButtonStyle(danger: true))
                    Spacer()
                    Button("Fermer") { dismiss() }.buttonStyle(HushButtonStyle(primary: true))
                }
            }
            .padding(20)
        }
        .onAppear(perform: load)
        .onChange(of: item) { _, _ in load() }
        // closing the modal keeps what was typed
        .onDisappear { if !deleted && dirty { save() } }
    }

    /// A line found by its id, not its place: removing a line never leaves a box reading a gone index.
    private func draftBinding(_ id: UUID) -> Binding<DetailDraft> {
        Binding(
            get: { drafts.first { $0.id == id } ?? DetailDraft(name: "", value: "") },
            set: { v in if let i = drafts.firstIndex(where: { $0.id == id }) { drafts[i] = v } }
        )
    }

    private func load() {
        title = item.title
        text = item.text ?? ""
        source = item.source ?? ""
        url = item.url ?? ""
        tags = (item.tags ?? []).joined(separator: ", ")
        drafts = (item.fields ?? []).map { DetailDraft(name: FieldCatalog.label($0.name), value: $0.value) }
        showHistory = false
    }

    private var dirty: Bool {
        text != (item.text ?? "") || source != (item.source ?? "") || title != item.title || url != (item.url ?? "")
            || tagList != (item.tags ?? [])
            || fieldList != (item.fields ?? [])
    }

    /// The details as they would be saved; source, link and tags typed here go to their own boxes.
    private var fieldList: [Field] { DetailValues(drafts).fields }

    private var tagList: [String] {
        tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private func saveTitle() {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty && t != item.title { store.update(item.uuid, ["title": t]) }
    }

    private func save() {
        var f: [String: Any?] = [:]
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty && t != item.title { f["title"] = t }
        if text != (item.text ?? "") { f["text"] = text }
        if source != (item.source ?? "") { f["source"] = source }
        if url != (item.url ?? "") { f["url"] = url }
        if tagList != (item.tags ?? []) { f["tags"] = tagList }
        if fieldList != (item.fields ?? []) { f["fields"] = DetailValues(drafts).asArgs }
        if !f.isEmpty { store.update(item.uuid, f) }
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
                Image(systemName: item?.symbol ?? "questionmark")
                    .font(.system(size: 11, weight: .semibold)).foregroundColor(item?.tint ?? HushTheme.muted)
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
