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
        FieldKind(key: "Discord", symbol: "gamecontroller", label: "Discord"),
        FieldKind(key: "X (Twitter)", symbol: "bird", label: "X (Twitter)"),
        FieldKind(key: "Instagram", symbol: "camera", label: "Instagram"),
        FieldKind(key: "Facebook", symbol: "person.2", label: "Facebook"),
        FieldKind(key: "TikTok", symbol: "music.note", label: "TikTok"),
        FieldKind(key: "Snapchat", symbol: "bolt.horizontal", label: "Snapchat"),
        FieldKind(key: "LinkedIn", symbol: "briefcase", label: "LinkedIn"),
        FieldKind(key: "GitHub", symbol: "chevron.left.forwardslash.chevron.right", label: "GitHub"),
        FieldKind(key: "Reddit", symbol: "bubble.left", label: "Reddit"),
        FieldKind(key: "YouTube", symbol: "play.rectangle", label: "YouTube"),
        FieldKind(key: "Mastodon", symbol: "megaphone", label: "Mastodon"),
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
        FieldKind(key: "Prénom", symbol: "person", label: tr("Prénom")),
        FieldKind(key: "Nom de famille", symbol: "person", label: tr("Nom de famille")),
        FieldKind(key: "Fournisseur", symbol: "envelope.badge", label: tr("Fournisseur")),
        FieldKind(key: "Délivrable", symbol: "checkmark.circle", label: tr("Délivrable")),
        FieldKind(key: "Jetable", symbol: "trash", label: tr("Jetable")),
        FieldKind(key: "Inscrit sur", symbol: "list.bullet", label: tr("Inscrit sur")),
        FieldKind(key: "Type de ligne", symbol: "phone.connection", label: tr("Type de ligne")),
        FieldKind(key: "Valide", symbol: "checkmark.seal", label: tr("Valide")),
        FieldKind(key: "FAI", symbol: "antenna.radiowaves.left.and.right", label: tr("FAI")),
        FieldKind(key: "Organisation", symbol: "building.2", label: tr("Organisation")),
        FieldKind(key: "Proxy", symbol: "arrow.triangle.branch", label: "Proxy"),
        FieldKind(key: "Enregistrements MX", symbol: "envelope.open", label: tr("Enregistrements MX")),
        FieldKind(key: "Nom d'hôte", symbol: "server.rack", label: tr("Nom d'hôte")),
        FieldKind(key: "Ports ouverts", symbol: "door.left.hand.open", label: tr("Ports ouverts")),
        FieldKind(key: "Système", symbol: "desktopcomputer", label: tr("Système")),
        FieldKind(key: "Transactions", symbol: "arrow.left.arrow.right", label: tr("Transactions")),
        FieldKind(key: "Attribution", symbol: "person.crop.circle.badge.questionmark", label: tr("Attribution")),
        FieldKind(key: "Première apparition", symbol: "clock.arrow.circlepath", label: tr("Première apparition")),
        FieldKind(key: "Dernière apparition", symbol: "clock.badge.checkmark", label: tr("Dernière apparition")),
        FieldKind(key: "Empreinte (hash)", symbol: "number", label: tr("Empreinte (hash)")),
        FieldKind(key: "Mot de passe", symbol: "lock", label: tr("Mot de passe")),
        FieldKind(key: "Algorithme", symbol: "function", label: tr("Algorithme")),
        FieldKind(key: "Identifiant", symbol: "number.square", label: tr("Identifiant")),
        FieldKind(key: "Nom affiché", symbol: "textformat", label: tr("Nom affiché")),
        FieldKind(key: "Biographie", symbol: "text.quote", label: tr("Biographie")),
        FieldKind(key: "Abonnés", symbol: "person.3", label: tr("Abonnés")),
        FieldKind(key: "Code postal", symbol: "mappin", label: tr("Code postal")),
        FieldKind(key: "Coordonnées", symbol: "location", label: tr("Coordonnées")),
        FieldKind(key: "Dirigeant", symbol: "person.badge.key", label: tr("Dirigeant")),
        FieldKind(key: "Site web", symbol: "safari", label: tr("Site web")),
        FieldKind(key: "Banque", symbol: "building.columns", label: tr("Banque")),
        FieldKind(key: "Titulaire", symbol: "person.text.rectangle", label: tr("Titulaire")),
        FieldKind(key: "BIC", symbol: "number", label: "BIC"),
        FieldKind(key: "Type de carte", symbol: "creditcard", label: tr("Type de carte")),
        FieldKind(key: "Année", symbol: "calendar", label: tr("Année")),
        FieldKind(key: "Couleur", symbol: "paintpalette", label: tr("Couleur")),
        FieldKind(key: "Propriétaire", symbol: "key", label: tr("Propriétaire")),
        FieldKind(key: "Numéro de châssis", symbol: "barcode", label: tr("Numéro de châssis")),
        FieldKind(key: "Numéro du document", symbol: "doc.text", label: tr("Numéro du document")),
        FieldKind(key: "Délivré le", symbol: "calendar", label: tr("Délivré le")),
        FieldKind(key: "Gravité", symbol: "exclamationmark.triangle", label: tr("Gravité")),
        FieldKind(key: "Produit touché", symbol: "shippingbox", label: tr("Produit touché")),
        FieldKind(key: "Date", symbol: "calendar", label: tr("Date")),
        FieldKind(key: "Nombre de lignes", symbol: "number", label: tr("Nombre de lignes")),
        FieldKind(key: "Données exposées", symbol: "eye", label: tr("Données exposées")),
        FieldKind(key: "Auteur", symbol: "pencil", label: tr("Auteur")),
        FieldKind(key: "Modifié le", symbol: "calendar.badge.clock", label: tr("Modifié le")),
    ]

    private static let byKey: [String: FieldKind] = Dictionary(uniqueKeysWithValues: all.map { ($0.key.lowercased(), $0) })

    /// The known kind for a stored name, or one typed in any language.
    static func kind(_ name: String) -> FieldKind? {
        let n = name.trimmingCharacters(in: .whitespaces)
        if let k = byKey[n.lowercased()] { return k }
        return all.first { $0.label.compare(n, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    static func label(_ name: String) -> String { kind(name)?.label ?? name }

    /// The icon of a detail: its own for a known name, else what a word of the name says, else what the value looks like.
    static func symbol(_ name: String, value: String = "") -> String {
        if let k = kind(name) { return k.symbol }
        let plain = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let words = Set(plain.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        if let hit = hints.first(where: { h in h.words.contains { words.contains($0) } }) { return hit.symbol }
        return symbol(ofValue: value) ?? "text.alignleft"
    }

    /// Words of a name typed by hand, in French and in English, without accents.
    private static let hints: [(words: [String], symbol: String)] = [
        (["mail", "email", "courriel", "gmail"], "envelope"),
        (["telephone", "phone", "tel", "mobile", "portable", "numero"], "phone"),
        (["password", "passe", "mdp", "pin"], "lock"),
        (["pseudo", "username", "login", "handle"], "at"),
        (["ip", "ipv4", "ipv6", "dns", "reseau", "network", "wifi", "mac"], "network"),
        (["url", "lien", "link", "profil", "profile"], "link"),
        (["site", "web", "domaine", "domain"], "globe"),
        (["naissance", "birth", "birthday", "anniversaire"], "gift"),
        (["date", "jour", "day", "mois", "annee", "year", "vu", "seen"], "calendar"),
        (["heure", "hour", "time", "duree"], "clock"),
        (["adresse", "address", "rue", "street", "maison", "domicile"], "house"),
        (["ville", "city", "lieu", "place", "location", "position", "gps"], "mappin.and.ellipse"),
        (["pays", "country", "region"], "globe.europe.africa"),
        (["nom", "name", "prenom", "surnom", "alias"], "person"),
        (["ami", "amis", "friend", "friends", "famille", "family", "frere", "soeur", "mere", "pere"], "person.2"),
        (["travail", "job", "metier", "entreprise", "company", "work"], "briefcase"),
        (["ecole", "school", "etudes", "universite"], "graduationcap"),
        (["argent", "money", "prix", "price", "montant", "amount", "salaire", "euros"], "banknote"),
        (["banque", "bank", "iban", "carte", "card"], "creditcard"),
        (["voiture", "car", "vehicule", "vehicle", "moto"], "car"),
        (["jeu", "jeux", "game", "xbox", "playstation", "psn", "steam", "gamertag"], "gamecontroller"),
        (["photo", "image", "avatar", "picture"], "photo"),
        (["video", "chaine", "channel"], "play.rectangle"),
        (["fichier", "file", "document", "pdf"], "doc"),
        (["appareil", "device", "ordinateur", "computer", "pc", "os"], "desktopcomputer"),
        (["taille", "height", "poids", "weight", "size", "longueur", "length", "largeur", "width", "hauteur"], "ruler"),
        (["couleur", "color", "colour", "yeux", "cheveux"], "paintpalette"),
        (["type", "categorie", "category"], "smallcircle.filled.circle"),
        (["statut", "status", "etat"], "circle.lefthalf.filled"),
        (["note", "remarque", "commentaire", "description", "bio"], "text.quote"),
        (["id", "identifiant", "uid", "code"], "number.square"),
    ]

    private static let shapes: [(pattern: String, symbol: String)] = [
        ("^[a-z][a-z0-9+.-]*://\\S+$", "link"),
        ("^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$", "envelope"),
        ("^@\\S+$", "at"),
        ("^\\d{1,3}(\\.\\d{1,3}){3}(:\\d+)?$", "network"),
        ("^(\\d{4}[-/.]\\d{1,2}[-/.]\\d{1,2}|\\d{1,2}[-/.]\\d{1,2}[-/.]\\d{2,4})$", "calendar"),
        ("^(0x[0-9a-f]{40}|bc1[0-9a-z]{20,})$", "wallet.pass"),
        ("^\\+\\d[\\d ().-]{6,}$|^0\\d([ .-]?\\d{2}){4}$", "phone"),
        ("^([a-z0-9-]+\\.)+[a-z]{2,}$", "globe"),
        ("^[0-9a-f]{32,}$", "number"),
        ("^-?[\\d .,]*\\d[\\d .,]*$", "number"),
    ]

    private static func symbol(ofValue value: String) -> String? {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        // long texts are not worth a look
        guard !v.isEmpty, v.count < 300 else { return nil }
        return shapes.first { v.range(of: $0.pattern, options: [.regularExpression, .caseInsensitive]) != nil }?.symbol
    }
    /// What is written in the file: the French name for a known one, as typed otherwise.
    static func stored(_ name: String) -> String {
        kind(name)?.key ?? name.trimmingCharacters(in: .whitespaces)
    }

    /// The chips offered for a type of entity: its own details; source, link and tags stay under « Autre champ… ».
    static func suggestions(type: String) -> [String] {
        switch EntityTypes.kind(type).map({ $0.key }) {
        case "e-mail": ["Fournisseur", "Délivrable", "Jetable", "Inscrit sur", "Fuites de données", source]
        case "téléphone": ["Opérateur", "Type de ligne", "Pays", "Valide", "Inscrit sur", "Fuites de données"]
        case "pseudo": ["Comptes trouvés", "Plateformes", "Lien du profil", "E-mail", "Fuites de données", "Téléphone"]
        case "personne": ["Prénom", "Nom de famille", "Date de naissance", "Âge", "Adresse", "Téléphone"]
        case "pièce d'identité": ["Nom complet", "Date de naissance", "Nationalité", "Pays", "Délivré le", "Date d'expiration"]
        case "ip": ["FAI", "Organisation", "ASN", "Pays", "Ville", "Proxy"]
        case "domaine": ["Registrar", "Date de création", "Date d'expiration", "Serveurs DNS", "Adresse IP", "Enregistrements MX"]
        case "crypto": ["Réseau", "Solde", "Transactions", "Attribution", "Première apparition", "Dernière apparition"]
        case "nom d'hôte": ["Adresse IP", "Hébergeur", "Ports ouverts", "Système", "Première apparition", "Dernière apparition"]
        case "service exposé": ["Adresse IP", "Ports ouverts", "Système", "Hébergeur", "Pays", "Dernière apparition"]
        case "compte", "Discord", "Telegram", "Instagram", "X (Twitter)", "TikTok", "Snapchat", "Facebook", "GitHub":
            ["Identifiant", "Nom affiché", "Lien du profil", "Abonnés", "Biographie", "Date de création"]
        case "lieu": ["Adresse", "Ville", "Code postal", "Pays", "Coordonnées"]
        case "organisation": ["Numéro d'entreprise", "Dirigeant", "Adresse", "Pays", "Site web", "Date de création"]
        case "compte bancaire": ["Titulaire", "Banque", "BIC", "Pays"]
        case "carte bancaire": ["Banque", "Type de carte", "Réseau", "Pays"]
        case "véhicule": ["Plaque", "Marque", "Modèle", "Année", "Couleur", "Propriétaire"]
        case "plaque": ["Pays", "Marque", "Modèle", "Couleur", "Propriétaire", "Numéro de châssis"]
        case "numéro de châssis": ["Marque", "Modèle", "Année", "Plaque", "Pays", "Propriétaire"]
        case "faille": ["Gravité", "Produit touché", "Date", source, link]
        case "empreinte": ["Algorithme", "Mot de passe", "E-mail", "Pseudo", "Fuites de données", source]
        case "mot de passe": ["Empreinte (hash)", "E-mail", "Pseudo", "Fuites de données", source, "Téléphone"]
        case "fuite de données": ["Date", "Site web", "Nombre de lignes", "Données exposées", source]
        case "document en ligne": ["Auteur", "Date de création", "Modifié le", link]
        default: ["E-mail", "Pseudo", "Téléphone", "Nom complet", "Adresse", "Pays"]
        }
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
                if !draft.name.trimmingCharacters(in: .whitespaces).isEmpty {
                    Image(systemName: FieldCatalog.symbol(draft.name, value: draft.value)).font(.system(size: 11.5))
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
