import SwiftUI

/// A free detail of an item, as the core stores it: a name and its value.
struct Field: Codable, Hashable {
    var name: String
    var value: String
}

/// A known detail name: stored in French (like entity types) so every member's Hush shows it in its
/// own language; a name typed by hand stays as written.
struct FieldKind: Identifiable, Hashable {
    let key: String
    let symbol: String
    let label: String
    var id: String { key }
}

enum FieldCatalog {
    /// These three are not stored as free details: they fill the item's source, link and tags.
    static let source = "Source"
    static let link = "Lien"
    static let tags = "Étiquettes"

    static let all: [FieldKind] = [
        FieldKind(key: source, symbol: "quote.bubble", label: tr("Source")),
        FieldKind(key: link, symbol: "link", label: tr("Lien")),
        FieldKind(key: tags, symbol: "tag", label: tr("Étiquettes")),
        FieldKind(key: "Plateformes", symbol: "square.stack.3d.up", label: tr("Plateformes")),
        FieldKind(key: "Lien du profil", symbol: "person.crop.square", label: tr("Lien du profil")),
        FieldKind(key: "Comptes trouvés", symbol: "person.2", label: tr("Comptes trouvés")),
        FieldKind(key: "Nom complet", symbol: "person", label: tr("Nom complet")),
        FieldKind(key: "Pseudo", symbol: "at", label: tr("Pseudo")),
        FieldKind(key: "E-mail", symbol: "envelope", label: tr("E-mail")),
        FieldKind(key: "Téléphone", symbol: "phone", label: tr("Téléphone")),
        FieldKind(key: "Date de naissance", symbol: "gift", label: tr("Date de naissance")),
        FieldKind(key: "Âge", symbol: "number", label: tr("Âge")),
        FieldKind(key: "Nationalité", symbol: "flag", label: tr("Nationalité")),
        FieldKind(key: "Langue", symbol: "character.bubble", label: tr("Langue")),
        FieldKind(key: "Adresse", symbol: "house", label: tr("Adresse")),
        FieldKind(key: "Ville", symbol: "building.2", label: tr("Ville")),
        FieldKind(key: "Pays", symbol: "globe.europe.africa", label: tr("Pays")),
        FieldKind(key: "Fuseau horaire", symbol: "clock", label: tr("Fuseau horaire")),
        FieldKind(key: "Employeur", symbol: "briefcase", label: tr("Employeur")),
        FieldKind(key: "Fonction", symbol: "person.text.rectangle", label: tr("Fonction")),
        FieldKind(key: "École", symbol: "graduationcap", label: tr("École")),
        FieldKind(key: "Fuites de données", symbol: "exclamationmark.shield", label: tr("Fuites de données")),
        FieldKind(key: "Cible", symbol: "scope", label: tr("Cible")),
        FieldKind(key: "Telegram", symbol: "paperplane", label: "Telegram"),
        FieldKind(key: "Signal", symbol: "bubble.left.and.bubble.right", label: "Signal"),
        FieldKind(key: "WhatsApp", symbol: "phone.bubble", label: "WhatsApp"),
        FieldKind(key: "Discord", symbol: "at", label: "Discord"),
        FieldKind(key: "X (Twitter)", symbol: "at", label: "X (Twitter)"),
        FieldKind(key: "Instagram", symbol: "at", label: "Instagram"),
        FieldKind(key: "Facebook", symbol: "at", label: "Facebook"),
        FieldKind(key: "TikTok", symbol: "at", label: "TikTok"),
        FieldKind(key: "Snapchat", symbol: "at", label: "Snapchat"),
        FieldKind(key: "LinkedIn", symbol: "at", label: "LinkedIn"),
        FieldKind(key: "GitHub", symbol: "at", label: "GitHub"),
        FieldKind(key: "Reddit", symbol: "at", label: "Reddit"),
        FieldKind(key: "YouTube", symbol: "at", label: "YouTube"),
        FieldKind(key: "Mastodon", symbol: "at", label: "Mastodon"),
        FieldKind(key: "Registrar", symbol: "building.columns", label: tr("Registrar")),
        FieldKind(key: "Hébergeur", symbol: "server.rack", label: tr("Hébergeur")),
        FieldKind(key: "Serveurs DNS", symbol: "point.3.connected.trianglepath.dotted", label: tr("Serveurs DNS")),
        FieldKind(key: "Date de création", symbol: "calendar", label: tr("Date de création")),
        FieldKind(key: "Date d'expiration", symbol: "calendar.badge.clock", label: tr("Date d'expiration")),
        FieldKind(key: "Adresse IP", symbol: "network", label: tr("Adresse IP")),
        FieldKind(key: "ASN", symbol: "point.3.filled.connected.trianglepath.dotted", label: "ASN"),
        FieldKind(key: "Opérateur", symbol: "antenna.radiowaves.left.and.right", label: tr("Opérateur")),
        FieldKind(key: "Numéro d'entreprise", symbol: "doc.text", label: tr("Numéro d'entreprise")),
        FieldKind(key: "Plaque", symbol: "car", label: tr("Plaque")),
        FieldKind(key: "Marque", symbol: "tag.circle", label: tr("Marque")),
        FieldKind(key: "Modèle", symbol: "shippingbox", label: tr("Modèle")),
        FieldKind(key: "Réseau", symbol: "bitcoinsign.circle", label: tr("Réseau")),
        FieldKind(key: "Solde", symbol: "chart.bar", label: tr("Solde")),
    ]

    private static let byKey: [String: FieldKind] = Dictionary(uniqueKeysWithValues: all.map { ($0.key.lowercased(), $0) })

    /// The known kind for a stored name, or one typed in any language.
    static func kind(_ name: String) -> FieldKind? {
        let n = name.trimmingCharacters(in: .whitespaces)
        if let k = byKey[n.lowercased()] { return k }
        return all.first { $0.label.compare(n, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    static func label(_ name: String) -> String { kind(name)?.label ?? name }
    static func symbol(_ name: String) -> String { kind(name)?.symbol ?? "text.alignleft" }
    /// What is written in the file: the French name for a known one, as typed otherwise.
    static func stored(_ name: String) -> String {
        kind(name)?.key ?? name.trimmingCharacters(in: .whitespaces)
    }

    /// The chips offered for a type of entity, or for a note or a link.
    static func suggestions(kind: ItemKind, type: String?) -> [String] {
        let common = kind == .link ? [source, tags] : [source, link, tags]
        guard kind == .entity else { return common }
        let byType: [String] = switch type?.lowercased() {
        case "personne": ["Date de naissance", "Nationalité", "Ville", "Employeur"]
        case "pseudo": ["Plateformes", "Lien du profil", "Comptes trouvés", "E-mail"]
        case "e-mail", "email": ["Fuites de données", "Plateformes", "Nom complet"]
        case "téléphone", "phone": ["Opérateur", "Pays", "Telegram", "WhatsApp"]
        case "domaine", "domain": ["Registrar", "Hébergeur", "Date de création", "Serveurs DNS"]
        case "ip": ["Pays", "Opérateur", "ASN", "Hébergeur"]
        case "organisation": ["Pays", "Ville", "Numéro d'entreprise"]
        case "lieu", "place": ["Adresse", "Ville", "Pays"]
        case "compte": ["Plateformes", "Lien du profil", "Date de création"]
        case "véhicule": ["Plaque", "Marque", "Modèle"]
        case "crypto": ["Réseau", "Solde", "Date de création"]
        default: []
        }
        return byType + common
    }

    /// The known names matching what is typed: those starting with it first.
    static func matches(_ query: String, excluding: Set<String> = []) -> [FieldKind] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let pool = all.filter { !excluding.contains($0.key) }
        guard !q.isEmpty else { return pool }
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let starts = pool.filter { $0.label.range(of: q, options: opts.union(.anchored)) != nil }
        let inside = pool.filter { !starts.contains($0) && $0.label.range(of: q, options: opts) != nil }
        return starts + inside
    }
}

/// A detail being written: its name and its value, before it is saved.
struct DetailDraft: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var value: String
}

enum DetailFocus: Hashable {
    case name(UUID), value(UUID)
}

/// One line « name | value | ✕ ». While the name is being typed, a list of known names follows it:
/// ↑↓ to move, Enter to pick, and the value is next.
struct DetailRow: View {
    @Binding var draft: DetailDraft
    var focus: FocusState<DetailFocus?>.Binding
    var used: Set<String> = []
    var onRemove: () -> Void

    @State private var highlighted = 0
    @State private var picked = false

    private var nameFocused: Bool { focus.wrappedValue == .name(draft.id) }

    private var suggestions: [FieldKind] {
        let list = FieldCatalog.matches(draft.name, excluding: used)
        // nothing to suggest once the name is exactly a known one
        if let only = list.first, list.count == 1, only.label.compare(draft.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
            return []
        }
        return list
    }

    private var showList: Bool { nameFocused && !picked && !suggestions.isEmpty }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                if FieldCatalog.kind(draft.name) != nil {
                    Image(systemName: FieldCatalog.symbol(draft.name)).font(.system(size: 11.5))
                        .foregroundColor(HushTheme.secondary).frame(width: 14)
                }
                TextField(tr("Nom du champ"), text: $draft.name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(HushTheme.text)
                    .focused(focus, equals: .name(draft.id))
                    .onChange(of: draft.name) { picked = false; highlighted = 0 }
                    .onKeyPress(.downArrow) { move(1) }
                    .onKeyPress(.upArrow) { move(-1) }
                    .onKeyPress(.return) {
                        guard showList else { return .ignored }
                        pick(suggestions[min(highlighted, suggestions.count - 1)])
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        guard showList else { return .ignored }
                        picked = true
                        return .handled
                    }
            }
            .padding(.horizontal, 12)
            .frame(width: 200, height: 36)
            .background(box(active: nameFocused))
            TextField(tr("Valeur"), text: $draft.value)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(HushTheme.text)
                .focused(focus, equals: .value(draft.id))
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(box(active: focus.wrappedValue == .value(draft.id)))
            Button(action: onRemove) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundColor(HushTheme.secondary)
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tr("Retirer"))
        }
        .overlay(alignment: .topLeading) {
            if showList { list.offset(y: 42) }
        }
        .zIndex(showList ? 10 : 0)
    }

    private var list: some View {
        let items = suggestions
        return VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, k in
                            Button { pick(k) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: k.symbol).font(.system(size: 11.5))
                                        .foregroundColor(i == highlighted ? HushTheme.accent : HushTheme.secondary)
                                        .frame(width: 24, height: 24)
                                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(i == highlighted ? HushTheme.accent.opacity(0.6) : Color.white.opacity(0.14), lineWidth: 1))
                                    Text(verbatim: k.label).font(.system(size: 13)).foregroundColor(HushTheme.text)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8)
                                .frame(height: 34)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(i == highlighted ? HushTheme.accent.opacity(0.14) : Color.clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(i)
                            .onHover { if $0 { highlighted = i } }
                        }
                    }
                    .padding(6)
                }
                .scrollIndicators(.never)
                .frame(height: min(CGFloat(items.count) * 36 + 12, 200))
                .onChange(of: highlighted) { proxy.scrollTo(highlighted) }
            }
            Rectangle().fill(Color.white.opacity(0.10)).frame(height: 0.75)
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down").font(.system(size: 10))
                Text("naviguer · Entrée pour choisir").font(.system(size: 11))
            }
            .foregroundColor(HushTheme.muted)
            .padding(.horizontal, 12)
            .frame(height: 30)
        }
        .frame(width: 260)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(hex: "#0B0C0F")))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
        .shadow(color: .black.opacity(0.6), radius: 18, y: 8)
    }

    private func move(_ d: Int) -> KeyPress.Result {
        guard showList else { return .ignored }
        highlighted = (highlighted + d + suggestions.count) % suggestions.count
        return .handled
    }

    private func pick(_ k: FieldKind) {
        draft.name = k.label
        picked = true
        let id = draft.id
        DispatchQueue.main.async { focus.wrappedValue = .value(id) }
    }

    private func box(active: Bool) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.white.opacity(0.03))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(active ? HushTheme.accent.opacity(0.85) : Color.white.opacity(0.16), lineWidth: active ? 1.5 : 1))
    }
}

/// What a list of drafts becomes: the item's source, link and tags, and its free details.
struct DetailValues {
    var source: String?
    var url: String?
    var tags: [String] = []
    var fields: [Field] = []

    init(_ drafts: [DetailDraft]) {
        for d in drafts {
            let value = d.value.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = d.name.trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, !name.isEmpty else { continue }
            switch FieldCatalog.stored(name) {
            case FieldCatalog.source: source = value
            case FieldCatalog.link: url = value
            case FieldCatalog.tags:
                tags += value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            case let key:
                if let i = fields.firstIndex(where: { $0.name.caseInsensitiveCompare(key) == .orderedSame }) {
                    fields[i].value = value
                } else {
                    fields.append(Field(name: key, value: value))
                }
            }
        }
    }

    var asArgs: [[String: String]] { fields.map { ["name": $0.name, "value": $0.value] } }
}

/// Chips laid out on lines, wrapping when the line is full.
struct WrapLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let s = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(s))
                x += s.width + spacing
            }
        }
    }

    private struct Row { var items: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for (i, v) in subviews.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            let next = row.items.isEmpty ? s.width : row.width + spacing + s.width
            if !row.items.isEmpty && next > width {
                rows.append(row)
                row = Row(y: row.y + row.height + spacing)
            }
            row.width = row.items.isEmpty ? s.width : row.width + spacing + s.width
            row.height = max(row.height, s.height)
            row.items.append(i)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}
