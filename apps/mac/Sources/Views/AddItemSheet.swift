import SwiftUI

/// The window to add a note, a link or an entity: one required box at the top, the type as a grid of
/// buttons, optional details that only appear once picked, a description, then Cancel / Add.
struct AddItemSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let kind: ItemKind

    @State private var value = ""
    @State private var title = ""
    @State private var text = ""
    @State private var entityType = "personne"
    @State private var url = ""
    @State private var drafts: [DetailDraft] = []
    @FocusState private var focused: Bool
    @FocusState private var detailFocus: DetailFocus?

    /// Shown as buttons; the rest sits under « Plus de types ».
    static let mainTypes = ["personne", "pseudo", "e-mail", "téléphone", "domaine", "ip", "autre"]
    static let moreTypes = EntityTypes.all.filter { !mainTypes.contains($0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            line
            VStack(alignment: .leading, spacing: 22) {
                mainField
                if kind == .entity { typeGrid }
                detailsSection.zIndex(1)
                descriptionSection
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 22)
            line
            footer
        }
        .frame(width: 580)
        .background(Color.black)
        .onAppear { focused = true }
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                Text(heading).font(.system(size: 16, weight: .bold)).foregroundColor(HushTheme.text)
                Text("Seule la première case est obligatoire. Tu pourras tout changer ensuite.")
                    .font(.system(size: 12.5)).foregroundColor(HushTheme.secondary)
            }
            Spacer(minLength: 12)
            Button { dismiss() } label: {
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
            Text(question).font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
            TextField(placeholder, text: kind == .link ? $url : $value)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundColor(HushTheme.text)
                .focused($focused)
                .padding(.horizontal, 13)
                .frame(height: 40)
                .background(box)
            if kind == .link {
                TextField(tr("Titre (facultatif)"), text: $title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundColor(HushTheme.text)
                    .padding(.horizontal, 13)
                    .frame(height: 34)
                    .background(box)
            }
        }
    }

    private var typeGrid: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Type").font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(Self.mainTypes, id: \.self) { t in
                    Button { entityType = t } label: {
                        typeLabel(EntityTypes.symbol(t), EntityTypes.label(t), selected: entityType == t)
                    }
                    .buttonStyle(.plain)
                }
                Menu {
                    ForEach(Self.moreTypes, id: \.self) { t in
                        Button { entityType = t } label: {
                            Label(EntityTypes.label(t), systemImage: EntityTypes.symbol(t))
                        }
                    }
                } label: {
                    let picked = Self.moreTypes.contains(entityType)
                    HStack(spacing: 7) {
                        if picked {
                            Image(systemName: EntityTypes.symbol(entityType)).font(.system(size: 12.5))
                                .foregroundColor(HushTheme.accent)
                        }
                        Text(picked ? EntityTypes.label(entityType) : tr("Plus de types"))
                            .font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 2)
                        Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .semibold))
                    }
                    .foregroundColor(HushTheme.text)
                    .padding(.horizontal, 11)
                    .frame(height: 36)
                    .background(chip(selected: picked))
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
            }
        }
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
        return FieldCatalog.suggestions(kind: kind, type: entityType).filter { !open.contains($0) }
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
        let d = DetailDraft(name: key.isEmpty ? "" : FieldCatalog.label(key), value: "")
        withAnimation(.easeOut(duration: 0.15)) { drafts.append(d) }
        DispatchQueue.main.async { detailFocus = key.isEmpty ? .name(d.id) : .value(d.id) }
    }

    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(kind == .text ? tr("Texte") : tr("Description (facultative)"))
                .font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text)
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(kind == .text ? tr("Écris ta note…") : tr("Une courte note, par exemple comment tu le sais"))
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
            .frame(height: kind == .text ? 150 : 72)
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
                Text(addLabel).font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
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

    // MARK: Words

    private var heading: String {
        switch kind {
        case .entity: tr("Nouvelle entité")
        case .link: tr("Nouveau lien")
        default: tr("Nouvelle note")
        }
    }

    private var question: String {
        switch kind {
        case .entity: tr("Qu'est-ce que tu ajoutes ?")
        case .link: tr("Adresse du lien")
        default: tr("Titre de la note")
        }
    }

    private var placeholder: String {
        switch kind {
        case .entity: tr("Un nom, un pseudo, un domaine, une adresse…")
        case .link: "https://…"
        default: tr("Titre")
        }
    }

    private var addLabel: String {
        switch kind {
        case .entity: tr("Ajouter l'entité")
        case .link: tr("Ajouter le lien")
        default: tr("Ajouter la note")
        }
    }

    private func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var valid: Bool {
        !clean(kind == .link ? url : value).isEmpty
    }

    // MARK: Add

    private func add() {
        guard valid else { return }
        let d = DetailValues(drafts)
        let body = clean(text).isEmpty ? nil : text
        switch kind {
        case .entity:
            store.addItem(kind: .entity, title: clean(value), text: body, url: d.url, entityType: entityType,
                          source: d.source, tags: d.tags, fields: d.asArgs)
        case .link:
            let u = clean(url)
            let t = clean(title).isEmpty ? (URL(string: u)?.host ?? u) : clean(title)
            store.addItem(kind: .link, title: t, text: body, url: u, source: d.source, tags: d.tags, fields: d.asArgs)
        default:
            store.addItem(kind: .text, title: clean(value), text: body, url: d.url, source: d.source,
                          tags: d.tags, fields: d.asArgs)
        }
        dismiss()
    }
}
