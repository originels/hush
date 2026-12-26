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

    static var all: [FieldKind] { allIn.value }
    private static let allIn = PerLanguage<[FieldKind]> { [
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
        FieldKind(key: "Surnom", symbol: "person.bubble", label: tr("Surnom")),
        FieldKind(key: "Nom de naissance", symbol: "person.text.rectangle", label: tr("Nom de naissance")),
        FieldKind(key: "Lieu de naissance", symbol: "mappin.and.ellipse", label: tr("Lieu de naissance")),
        FieldKind(key: "Date de décès", symbol: "calendar.badge.minus", label: tr("Date de décès")),
        FieldKind(key: "Genre", symbol: "person.crop.circle", label: tr("Genre")),
        FieldKind(key: "Situation familiale", symbol: "figure.2", label: tr("Situation familiale")),
        FieldKind(key: "Conjoint", symbol: "heart", label: tr("Conjoint")),
        FieldKind(key: "Enfants", symbol: "figure.and.child.holdinghands", label: tr("Enfants")),
        FieldKind(key: "Parents", symbol: "figure.2.and.child.holdinghands", label: tr("Parents")),
        FieldKind(key: "Taille", symbol: "ruler", label: tr("Taille")),
        FieldKind(key: "Poids", symbol: "scalemass", label: tr("Poids")),
        FieldKind(key: "Couleur des yeux", symbol: "eye.circle", label: tr("Couleur des yeux")),
        FieldKind(key: "Couleur des cheveux", symbol: "comb", label: tr("Couleur des cheveux")),
        FieldKind(key: "Signe distinctif", symbol: "sparkle.magnifyingglass", label: tr("Signe distinctif")),
        FieldKind(key: "Diplôme", symbol: "scroll", label: tr("Diplôme")),
        FieldKind(key: "E-mail secondaire", symbol: "envelope", label: tr("E-mail secondaire")),
        FieldKind(key: "Téléphone fixe", symbol: "phone", label: tr("Téléphone fixe")),
        FieldKind(key: "Boîte postale", symbol: "tray", label: tr("Boîte postale")),
        FieldKind(key: "Contact", symbol: "person.crop.circle.badge.plus", label: tr("Contact")),
        FieldKind(key: "Clé PGP", symbol: "key.horizontal", label: tr("Clé PGP")),
        FieldKind(key: "Photo de profil", symbol: "person.crop.square", label: tr("Photo de profil")),
        FieldKind(key: "Abonnements", symbol: "person.badge.plus", label: tr("Abonnements")),
        FieldKind(key: "Publications", symbol: "square.grid.2x2", label: tr("Publications")),
        FieldKind(key: "Compte vérifié", symbol: "checkmark.seal", label: tr("Compte vérifié")),
        FieldKind(key: "Compte privé", symbol: "lock.circle", label: tr("Compte privé")),
        FieldKind(key: "Dernière connexion", symbol: "clock.arrow.2.circlepath", label: tr("Dernière connexion")),
        FieldKind(key: "IPv6", symbol: "network", label: "IPv6"),
        FieldKind(key: "Adresse MAC", symbol: "barcode.viewfinder", label: tr("Adresse MAC")),
        FieldKind(key: "Nom du Wi-Fi", symbol: "wifi", label: tr("Nom du Wi-Fi")),
        FieldKind(key: "DNS inverse", symbol: "arrow.uturn.left.circle", label: tr("DNS inverse")),
        FieldKind(key: "Sous-domaines", symbol: "list.bullet.indent", label: tr("Sous-domaines")),
        FieldKind(key: "Certificat SSL", symbol: "lock.shield", label: tr("Certificat SSL")),
        FieldKind(key: "Adresse onion", symbol: "logo:torbrowser", label: tr("Adresse onion")),
        FieldKind(key: "Serveur web", symbol: "externaldrive.connected.to.line.below", label: tr("Serveur web")),
        FieldKind(key: "Technologies", symbol: "hammer", label: tr("Technologies")),
        FieldKind(key: "Version", symbol: "tag", label: tr("Version")),
        FieldKind(key: "Protocole", symbol: "arrow.left.and.right", label: tr("Protocole")),
        FieldKind(key: "User-Agent", symbol: "macwindow", label: "User-Agent"),
        FieldKind(key: "Bannière", symbol: "text.justify.left", label: tr("Bannière")),
        FieldKind(key: "Réputation", symbol: "gauge.with.dots.needle.50percent", label: tr("Réputation")),
        FieldKind(key: "Appareil", symbol: "iphone", label: tr("Appareil")),
        FieldKind(key: "Navigateur", symbol: "safari", label: tr("Navigateur")),
        FieldKind(key: "Numéro de série", symbol: "barcode", label: tr("Numéro de série")),
        FieldKind(key: "IMEI", symbol: "iphone.gen3", label: "IMEI"),
        FieldKind(key: "Carte SIM", symbol: "simcard", label: tr("Carte SIM")),
        FieldKind(key: "IMSI", symbol: "simcard", label: "IMSI"),
        FieldKind(key: "Nom du fichier", symbol: "doc", label: tr("Nom du fichier")),
        FieldKind(key: "Taille du fichier", symbol: "internaldrive", label: tr("Taille du fichier")),
        FieldKind(key: "Type de fichier", symbol: "doc.badge.gearshape", label: tr("Type de fichier")),
        FieldKind(key: "Métadonnées", symbol: "info.circle", label: tr("Métadonnées")),
        FieldKind(key: "Logiciel", symbol: "app", label: tr("Logiciel")),
        FieldKind(key: "MD5", symbol: "number", label: "MD5"),
        FieldKind(key: "SHA-1", symbol: "number", label: "SHA-1"),
        FieldKind(key: "SHA-256", symbol: "number", label: "SHA-256"),
        FieldKind(key: "SIREN", symbol: "building.columns.circle", label: "SIREN"),
        FieldKind(key: "SIRET", symbol: "building.columns.circle", label: "SIRET"),
        FieldKind(key: "Numéro de TVA", symbol: "percent", label: tr("Numéro de TVA")),
        FieldKind(key: "Forme juridique", symbol: "doc.plaintext", label: tr("Forme juridique")),
        FieldKind(key: "Secteur d'activité", symbol: "square.grid.3x3", label: tr("Secteur d'activité")),
        FieldKind(key: "Effectif", symbol: "person.3", label: tr("Effectif")),
        FieldKind(key: "Chiffre d'affaires", symbol: "chart.line.uptrend.xyaxis", label: tr("Chiffre d'affaires")),
        FieldKind(key: "Actionnaires", symbol: "chart.pie", label: tr("Actionnaires")),
        FieldKind(key: "IBAN", symbol: "creditcard", label: "IBAN"),
        FieldKind(key: "Numéro de compte", symbol: "number.square", label: tr("Numéro de compte")),
        FieldKind(key: "Adresse du portefeuille", symbol: "wallet.pass", label: tr("Adresse du portefeuille")),
        FieldKind(key: "Montant", symbol: "banknote", label: tr("Montant")),
        FieldKind(key: "Devise", symbol: "dollarsign.circle", label: tr("Devise")),
        FieldKind(key: "Prix", symbol: "eurosign.circle", label: tr("Prix")),
        FieldKind(key: "Vendeur", symbol: "bag", label: tr("Vendeur")),
        FieldKind(key: "Numéro de vol", symbol: "airplane", label: tr("Numéro de vol")),
        FieldKind(key: "Numéro MMSI", symbol: "ferry", label: tr("Numéro MMSI")),
        FieldKind(key: "Carburant", symbol: "fuelpump", label: tr("Carburant")),
        FieldKind(key: "Kilométrage", symbol: "speedometer", label: tr("Kilométrage")),
        FieldKind(key: "Région", symbol: "map", label: tr("Région")),
        FieldKind(key: "Commune", symbol: "house.and.flag", label: tr("Commune")),
        FieldKind(key: "Arrondissement", symbol: "building.2.crop.circle", label: tr("Arrondissement")),
        FieldKind(key: "Département", symbol: "map", label: tr("Département")),
        FieldKind(key: "Continent", symbol: "globe", label: tr("Continent")),
        FieldKind(key: "Transport", symbol: "arrow.triangle.swap", label: tr("Transport")),
        FieldKind(key: "Départ", symbol: "circle", label: tr("Départ")),
        FieldKind(key: "Arrivée", symbol: "circle.fill", label: tr("Arrivée")),
        FieldKind(key: "Étapes", symbol: "point.topleft.down.to.point.bottomright.curvepath", label: tr("Étapes")),
        FieldKind(key: "Heure de départ", symbol: "clock", label: tr("Heure de départ")),
        FieldKind(key: "Heure d'arrivée", symbol: "clock.badge.checkmark", label: tr("Heure d'arrivée")),
        FieldKind(key: "Aéroport de départ", symbol: "airplane.departure", label: tr("Aéroport de départ")),
        FieldKind(key: "Aéroport d'arrivée", symbol: "airplane.arrival", label: tr("Aéroport d'arrivée")),
        FieldKind(key: "Gare de départ", symbol: "tram", label: tr("Gare de départ")),
        FieldKind(key: "Gare d'arrivée", symbol: "tram", label: tr("Gare d'arrivée")),
        FieldKind(key: "Arrêt de départ", symbol: "bus", label: tr("Arrêt de départ")),
        FieldKind(key: "Arrêt d'arrivée", symbol: "bus", label: tr("Arrêt d'arrivée")),
        FieldKind(key: "Port de départ", symbol: "ferry", label: tr("Port de départ")),
        FieldKind(key: "Port d'arrivée", symbol: "ferry", label: tr("Port d'arrivée")),
        FieldKind(key: "Adresse de départ", symbol: "mappin", label: tr("Adresse de départ")),
        FieldKind(key: "Adresse d'arrivée", symbol: "mappin", label: tr("Adresse d'arrivée")),
        FieldKind(key: "Voyageur", symbol: "person", label: tr("Voyageur")),
        FieldKind(key: "Compagnie", symbol: "building.2", label: tr("Compagnie")),
        FieldKind(key: "Siège", symbol: "chair", label: tr("Siège")),
        FieldKind(key: "Réservation", symbol: "ticket", label: tr("Réservation")),
        FieldKind(key: "Numéro de train", symbol: "number", label: tr("Numéro de train")),
        FieldKind(key: "Voiture et place", symbol: "chair", label: tr("Voiture et place")),
        FieldKind(key: "Conducteur", symbol: "steeringwheel", label: tr("Conducteur")),
        FieldKind(key: "Péages", symbol: "creditcard", label: tr("Péages")),
        FieldKind(key: "Numéro de ligne", symbol: "number", label: tr("Numéro de ligne")),
        FieldKind(key: "Nom du bateau", symbol: "ferry", label: tr("Nom du bateau")),
        FieldKind(key: "Cabine", symbol: "bed.double", label: tr("Cabine")),
        FieldKind(key: "Quartier", symbol: "building", label: tr("Quartier")),
        FieldKind(key: "Altitude", symbol: "mountain.2", label: tr("Altitude")),
        FieldKind(key: "Lieu", symbol: "mappin.and.ellipse", label: tr("Lieu")),
        FieldKind(key: "Heure", symbol: "clock", label: tr("Heure")),
        FieldKind(key: "Trouvé le", symbol: "calendar.badge.checkmark", label: tr("Trouvé le")),
        FieldKind(key: "Statut", symbol: "circle.lefthalf.filled", label: tr("Statut")),
        FieldKind(key: "Confiance", symbol: "hand.thumbsup", label: tr("Confiance")),
        FieldKind(key: "Preuve", symbol: "checkmark.rectangle.stack", label: tr("Preuve")),
        FieldKind(key: "Motif", symbol: "questionmark.circle", label: tr("Motif")),
        FieldKind(key: "Rôle", symbol: "theatermasks", label: tr("Rôle")),
        FieldKind(key: "Numéro de dossier", symbol: "folder", label: tr("Numéro de dossier")),
        FieldKind(key: "Remarque", symbol: "text.bubble", label: tr("Remarque")),
    ] + brands }

    /// Networks and services: their names are the same everywhere, their logos are in Resources/logos.
    private static let brands = Brands.all.map { FieldKind(key: $0.name, symbol: Glyph.logo + $0.logo, label: $0.name) }

    private static let byKey = PerLanguage { Dictionary(uniqueKeysWithValues: all.map { ($0.key.lowercased(), $0) }) }

    /// The same detail written twice is kept as « Adresse IP » and « Adresse IP #2 »: each value has a name
    /// of its own in the file. This is the name without the number.
    static func base(_ name: String) -> String {
        guard let r = name.range(of: " #[0-9]+$", options: .regularExpression), r.lowerBound > name.startIndex else { return name }
        return String(name[..<r.lowerBound])
    }

    private static func same(_ a: String, _ b: String) -> Bool { base(a).caseInsensitiveCompare(base(b)) == .orderedSame }

    /// Which one of several it is, in the order of the card. None when it is the only one.
    static func number(_ name: String, among fields: [Field]) -> Int? {
        let twins = fields.filter { same($0.name, name) }
        return twins.count > 1 ? twins.firstIndex { $0.name == name }.map { $0 + 1 } : nil
    }

    /// The name on a card: « Adresse IP », or « Adresse IP #1 » when there is another.
    static func label(_ name: String, among fields: [Field]) -> String {
        if let n = number(name, among: fields) { return label(base(name)) + " #\(n)" }
        // left alone, a known detail loses its number; a name typed by hand stays as written
        return kind(name) == nil ? name : label(base(name))
    }

    /// The name to write for a detail: free among `used` (lower case), with a number if it has to.
    static func free(_ name: String, used: Set<String>) -> String {
        guard used.contains(name.lowercased()) else { return name }
        let b = base(name)
        var i = 2
        while used.contains("\(b) #\(i)".lowercased()) { i += 1 }
        return "\(b) #\(i)"
    }

    /// These fill one place of the item: never twice.
    static let single: Set = [source, link, tags]

    /// The known kind for a stored name, or one typed in any language.
    static func kind(_ name: String) -> FieldKind? {
        let n = base(name.trimmingCharacters(in: .whitespaces))
        if let k = byKey.value[n.lowercased()] { return k }
        return all.first { $0.label.compare(n, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    /// Out of its card, a second value keeps its number: « Adresse IP #2 ».
    static func label(_ name: String) -> String { kind(name).map { $0.label + name.dropFirst(base(name).count) } ?? name }

    /// The icon of a detail: its own for a known name, else what a word of the name says, else what the value looks like.
    /// The details that hold an address: « alexm.com » is a link there.
    private static let addresses: Set = [link, "Site web", "Lien du profil"]

    /// The page a detail leads to, when its value is a web address.
    static func web(_ f: Field) -> WebLink? {
        WebLink(f.value, expected: addresses.contains(base(f.name)), free: kind(f.name) == nil && f.value.contains(".") && !holdsName(f.name))
    }

    /// Whether a name typed by hand speaks of a person or an account: « alex.me » is a username there, not a site.
    private static func holdsName(_ name: String) -> Bool {
        let s = symbol(name)
        return s.hasPrefix(Glyph.logo) || ["at", "person", "person.2", "envelope", "lock"].contains(s)
    }

    /// A detail's name and icon: those of the name that was chosen, whatever address it holds.
    static func shown(_ name: String, value: String, among fields: [Field] = []) -> (label: String, symbol: String) {
        (label(name, among: fields), symbol(name, value: value))
    }

    /// The name given to an address written without one: the first free name for a link, else its site.
    static func name(for web: WebLink, used: Set<String>) -> String {
        let names = ["Site web", "Lien du profil", link, web.site]
        if let n = names.first(where: { !used.contains($0) }) { return n }
        var i = 2
        while used.contains("\(web.site) \(i)") { i += 1 }
        return "\(web.site) \(i)"
    }

    static func symbol(_ name: String, value: String = "") -> String {
        if let k = kind(name) { return k.symbol }
        let plain = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let list = plain.split { !$0.isLetter && !$0.isNumber }.map(String.init), words = Set(list)
        // « Discord ID », « compte Steam »: the logo of the service named
        if let b = brands.first(where: { $0.key.count > 3 && !everyday.contains($0.key) && (" " + list.joined(separator: " ") + " ").contains(" " + $0.key.lowercased() + " ") }) { return b.symbol }
        if let hit = hints.first(where: { h in h.words.contains { words.contains($0) } }) { return hit.symbol }
        return symbol(ofValue: value) ?? "text.alignleft"
    }

    /// Services whose name is also a common word: only the exact name brings their logo.
    private static let everyday: Set = ["Signal", "Session", "Element", "Matrix", "Wire", "LINE", "Medium", "Kick", "Wise", "Threads", "Zoom", "Stripe", "Notion", "Ghost", "Dash", "Glitch",
                                        "Minds", "Genius", "Tidal", "Plex", "Revolt", "Caffeine", "Indeed", "Malt", "Academia", "Freelancer"]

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
        // a card for a network or a service is an account there
        let kind = EntityTypes.kind(type)?.key
        return switch Brands.wallets.contains(kind ?? "") ? "crypto" : EntityTypes.symbol(type).hasPrefix(Glyph.logo) ? "compte" : kind {
        case "e-mail": ["Fournisseur", "Délivrable", "Jetable", "Inscrit sur", "Fuites de données", source]
        case "téléphone": ["Opérateur", "Type de ligne", "Pays", "Valide", "Inscrit sur", "Fuites de données"]
        case "pseudo": ["Comptes trouvés", "Lien du profil", "E-mail", "Fuites de données", "Instagram", "Discord", "Telegram", "X (Twitter)", "TikTok", "GitHub", "Steam"]
        case "personne": ["Prénom", "Nom de famille", "Date de naissance", "Lieu de naissance", "Adresse", "Téléphone", "Employeur", "Instagram", "Facebook", "LinkedIn"]
        case "pièce d'identité": ["Nom complet", "Date de naissance", "Nationalité", "Pays", "Délivré le", "Date d'expiration"]
        case "ip": ["FAI", "Organisation", "ASN", "Pays", "Ville", "Proxy"]
        case "domaine": ["Registrar", "Date de création", "Date d'expiration", "Serveurs DNS", "Adresse IP", "Enregistrements MX", "Sous-domaines", "Certificat SSL", "Technologies"]
        case "crypto": ["Réseau", "Solde", "Transactions", "Attribution", "Première apparition", "Dernière apparition"]
        case "nom d'hôte": ["Adresse IP", "Hébergeur", "Ports ouverts", "Système", "Première apparition", "Dernière apparition"]
        case "service exposé": ["Adresse IP", "Ports ouverts", "Système", "Hébergeur", "Pays", "Dernière apparition"]
        case "compte":
            ["Identifiant", "Nom affiché", "Lien du profil", "Abonnés", "Abonnements", "Publications", "Biographie", "Date de création", "Dernière connexion"]
        case "lieu": ["Adresse", "Quartier", "Ville", "Code postal", "Région", "Pays", "Coordonnées"]
        case "trajet": TripWay.plane.details
        case "organisation": ["Numéro d'entreprise", "Dirigeant", "Adresse", "Pays", "Site web", "Date de création", "Forme juridique", "Secteur d'activité", "Effectif", "LinkedIn"]
        case "compte bancaire": ["Titulaire", "Banque", "BIC", "Pays"]
        case "carte bancaire": ["Banque", "Type de carte", "Réseau", "Pays"]
        case "véhicule": ["Plaque", "Marque", "Modèle", "Année", "Couleur", "Propriétaire"]
        case "plaque": ["Pays", "Marque", "Modèle", "Couleur", "Propriétaire", "Numéro de châssis"]
        case "numéro de châssis": ["Marque", "Modèle", "Année", "Plaque", "Pays", "Propriétaire"]
        case "faille": ["Gravité", "Produit touché", "Date", source, link]
        case "empreinte": ["Algorithme", "Mot de passe", "E-mail", "Pseudo", "Fuites de données", source]
        case "mot de passe": ["Empreinte (hash)", "E-mail", "Pseudo", "Fuites de données", source, "Téléphone"]
        case "fuite de données": ["Date", "Site web", "Nombre de lignes", "Données exposées", source]
        case "événement": ["Date", "Lieu", source, link]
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
        let starts = pool.filter { k in [k.label, Brands.tickers[k.key] ?? ""].contains { $0.range(of: q, options: opts.union(.anchored)) != nil } }
        let inside = pool.filter { !starts.contains($0) && $0.label.range(of: q, options: opts) != nil }
        return starts + inside
    }
}

/// A detail being written: its name and its value, before it is saved.
struct DetailDraft: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var value: String
    /// The name it already has in the file.
    var key: String?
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
    /// Which one it is, when the card has several of the same name.
    var number: Int?
    /// The place that is being written.
    var sight: Sight?
    var onRemove: () -> Void


    @State private var highlighted = 0
    @State private var picked = false

    private var nameFocused: Bool { focus.wrappedValue == .name(draft.id) }

    private var suggestions: [FieldKind] {
        let list = FieldCatalog.matches(draft.name, excluding: used.intersection(FieldCatalog.single))
        // nothing to suggest once the name is exactly a known one
        if let only = list.first, list.count == 1, only.label.compare(draft.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
            return []
        }
        return list
    }

    private var web: WebLink? { FieldCatalog.web(Field(name: FieldCatalog.stored(draft.name), value: draft.value)) }

    private var showList: Bool { nameFocused && !picked && !suggestions.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            line
            if let sight, focus.wrappedValue == .value(draft.id) {
                HStack(spacing: 12) {
                    SightPreview(sight: sight, size: CGSize(width: 200, height: 118))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                    Text(verbatim: sight.title).font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text).lineLimit(2)
                    Spacer(minLength: 0)
                }
            }
        }
        .zIndex(showList ? 10 : 0)
    }

    private var line: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                if !draft.name.trimmingCharacters(in: .whitespaces).isEmpty {
                    Glyph(FieldCatalog.symbol(draft.name, value: draft.value), size: 11.5)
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
                if let number {
                    Text(verbatim: "#\(number)").font(.system(size: 12, weight: .semibold)).foregroundColor(HushTheme.muted).fixedSize()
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
                .onChange(of: focus.wrappedValue) { old, _ in
                    guard old == .value(draft.id), draft.name.trimmingCharacters(in: .whitespaces).isEmpty,
                          let w = WebLink(draft.value, free: true) else { return }
                    draft.name = FieldCatalog.label(FieldCatalog.name(for: w, used: used))
                }
                .padding(.leading, 12)
                .padding(.trailing, web == nil ? 12 : 34)
                .frame(height: 36)
                .background(box(active: focus.wrappedValue == .value(draft.id)))
                .overlay(alignment: .trailing) {
                    if let web { TorLink(link: web) { open in OpenLink(link: web, tint: HushTheme.accent, size: 11, visit: open) }.padding(.trailing, 7) }
                }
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
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, k in
                            Button { pick(k) } label: {
                                HStack(spacing: 10) {
                                    Glyph(k.symbol, size: 11.5)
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
                            .id(k.id)
                            .onHover { if $0 { highlighted = i } }
                        }
                    }
                    .padding(6)
                }
                .scrollIndicators(.never)
                .frame(height: min(CGFloat(items.count) * 36 + 12, 200))
                .onChange(of: highlighted) { if items.indices.contains(highlighted) { proxy.scrollTo(items[highlighted].id) } }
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
    /// How many details come before the link. None: it is the last.
    var urlAt: Int?
    var tags: [String] = []
    var fields: [Field] = []

    init(_ drafts: [DetailDraft]) {
        let used = Set(drafts.map { FieldCatalog.stored($0.name) })
        /// The name a line had in the file, as long as it was not given another.
        func kept(_ d: DetailDraft) -> String? {
            guard let k = d.key, FieldCatalog.base(k).caseInsensitiveCompare(FieldCatalog.base(FieldCatalog.stored(d.name))) == .orderedSame else { return nil }
            return k
        }
        // what was there keeps its name, and with it its look on the graph and its history
        var taken = Set(drafts.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.compactMap(kept).map { $0.lowercased() })
        for d in drafts {
            let value = d.value.trimmingCharacters(in: .whitespacesAndNewlines)
            var name = d.name.trimmingCharacters(in: .whitespaces)
            // an address pasted without a name is kept, under a name for links
            if name.isEmpty, let w = WebLink(value, free: true) { name = FieldCatalog.name(for: w, used: used.union(fields.map(\.name))) }
            guard !value.isEmpty, !name.isEmpty else { continue }
            switch FieldCatalog.stored(name) {
            case FieldCatalog.source: source = value
            case FieldCatalog.link: url = value; urlAt = fields.count
            case FieldCatalog.tags:
                tags += value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            case let key:
                let name = kept(d) ?? FieldCatalog.free(key, used: taken)
                taken.insert(name.lowercased())
                fields.append(Field(name: name, value: value))
            }
        }
        if urlAt == fields.count { urlAt = nil }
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
