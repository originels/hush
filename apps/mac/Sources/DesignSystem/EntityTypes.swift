import SwiftUI

/// A type of entity: stored by its key, in French, so every member's Hush shows it in its own language.
struct EntityKind: Identifiable, Hashable {
    let key: String
    let symbol: String
    let label: String
    /// One line under its name in the menu of types.
    let hint: String
    /// What the first box shows while it is empty.
    let example: String
    var id: String { key }
}

/// A family of types, as the menu « Plus de types » sorts them.
struct EntityGroup: Identifiable, Hashable {
    let id: String
    let symbol: String
    let label: String
    let kinds: [EntityKind]
}

enum EntityTypes {
    static var other: EntityKind { otherIn.value }
    private static let otherIn = PerLanguage {
        EntityKind(key: "autre", symbol: "circle.hexagongrid.fill", label: tr("autre"),
                   hint: "", example: tr("Tape ou colle un e-mail, un téléphone, un nom…"))
    }

    static var groups: [EntityGroup] { groupsIn.value }
    private static let groupsIn = PerLanguage<[EntityGroup]> { [
        EntityGroup(id: "identity", symbol: "person", label: tr("Identité"), kinds: [
            EntityKind(key: "e-mail", symbol: "envelope.fill", label: tr("e-mail"),
                       hint: tr("Une adresse e-mail"), example: "name@example.com"),
            EntityKind(key: "pseudo", symbol: "at", label: tr("pseudo"),
                       hint: tr("Un nom utilisé sur un ou plusieurs sites"), example: tr("pseudo")),
            EntityKind(key: "personne", symbol: "person.fill", label: tr("personne"),
                       hint: tr("Quelqu'un, par son nom"), example: tr("Nom complet")),
            EntityKind(key: "pièce d'identité", symbol: "person.text.rectangle.fill", label: tr("pièce d'identité"),
                       hint: tr("Carte d'identité, passeport ou permis"), example: tr("Numéro du document")),
        ]),
        EntityGroup(id: "contact", symbol: "phone", label: tr("Contact"), kinds: [
            EntityKind(key: "téléphone", symbol: "phone.fill", label: tr("téléphone"),
                       hint: tr("Un numéro, avec son indicatif"), example: "+33 6 00 00 00 00"),
            EntityKind(key: "lieu", symbol: "mappin.and.ellipse", label: tr("lieu"),
                       hint: tr("Une adresse, une ville ou un point sur la carte"), example: tr("Adresse ou nom du lieu")),
            EntityKind(key: "trajet", symbol: "airplane.departure", label: tr("trajet"),
                       hint: tr("D'un lieu à un autre : avion, train, voiture…"), example: tr("Paris → Tokyo")),
        ]),
        EntityGroup(id: "business", symbol: "building.2", label: tr("Entreprises et véhicules"), kinds: [
            EntityKind(key: "organisation", symbol: "building.2.fill", label: tr("organisation"),
                       hint: tr("Entreprise, association ou groupe"), example: tr("Nom de l'organisation")),
            EntityKind(key: "compte bancaire", symbol: "building.columns.fill", label: tr("compte bancaire"),
                       hint: tr("Un IBAN ou un numéro de compte"), example: "FR76…"),
            EntityKind(key: "carte bancaire", symbol: "creditcard.fill", label: tr("carte bancaire"),
                       hint: tr("Seulement les 6 à 8 premiers chiffres"), example: "497010"),
            EntityKind(key: "véhicule", symbol: "car.fill", label: tr("véhicule"),
                       hint: tr("Voiture, moto, bateau ou avion"), example: tr("Marque et modèle")),
            EntityKind(key: "plaque", symbol: "rectangle.and.text.magnifyingglass", label: tr("Plaque"),
                       hint: tr("Une plaque d'immatriculation"), example: "AB-123-CD"),
            EntityKind(key: "numéro de châssis", symbol: "barcode", label: tr("numéro de châssis"),
                       hint: tr("Le VIN : 17 caractères"), example: "VF1…"),
        ]),
        EntityGroup(id: "network", symbol: "network", label: tr("Réseau informatique"), kinds: [
            EntityKind(key: "ip", symbol: "network", label: tr("ip"),
                       hint: tr("Une adresse IPv4 ou IPv6"), example: "192.168.1.1"),
            EntityKind(key: "crypto", symbol: "wallet.pass.fill", label: tr("crypto"),
                       hint: tr("L'adresse d'un portefeuille"), example: "0x… / bc1…"),
            EntityKind(key: "domaine", symbol: "globe", label: tr("domaine"),
                       hint: tr("Un nom de domaine"), example: "example.com"),
            EntityKind(key: "nom d'hôte", symbol: "server.rack", label: tr("nom d'hôte"),
                       hint: tr("Une machine ou un sous-domaine"), example: "mail.example.com"),
            EntityKind(key: "service exposé", symbol: "dot.radiowaves.left.and.right", label: tr("service exposé"),
                       hint: tr("Un serveur visible sur Internet, avec son port"), example: "192.168.1.1:22"),
        ]),
        EntityGroup(id: "security", symbol: "lock", label: tr("Sécurité"), kinds: [
            EntityKind(key: "faille", symbol: "checkmark.shield.fill", label: tr("faille"),
                       hint: tr("Une vulnérabilité, par son numéro CVE"), example: "CVE-2024-0001"),
            EntityKind(key: "empreinte", symbol: "number", label: tr("Empreinte (hash)"),
                       hint: tr("Le hash d'un fichier ou d'un mot de passe"), example: "5f4dcc3b5aa765d6…"),
            EntityKind(key: "mot de passe", symbol: "lock.fill", label: tr("Mot de passe"),
                       hint: tr("Un mot de passe trouvé dans une fuite"), example: tr("Mot de passe")),
            EntityKind(key: "fuite de données", symbol: "exclamationmark.shield.fill", label: tr("fuite de données"),
                       hint: tr("Une base ou un fichier qui a fuité"), example: tr("Nom de la fuite")),
        ]),
    ] + Brands.families.map { f in
        // an account on any other site comes first among the networks
        let any = f.id == "social" ? [EntityKind(key: "compte", symbol: "person.crop.circle", label: tr("compte"), hint: "", example: tr("Nom du compte"))] : []
        return EntityGroup(id: f.id, symbol: f.symbol, label: f.label, kinds: any + f.brands.map {
            EntityKind(key: $0.name, symbol: Glyph.logo + $0.logo, label: $0.name, hint: Brands.tickers[$0.name] ?? "",
                       example: Brands.wallets.contains($0.name) ? tr("Adresse du portefeuille") : "@…")
        })
    } + [
        EntityGroup(id: "other", symbol: "doc.text", label: tr("Autre"), kinds: [
            EntityKind(key: "événement", symbol: "calendar", label: tr("événement"),
                       hint: tr("Quelque chose qui a une date"), example: tr("Ce qui s'est passé")),
            EntityKind(key: "document en ligne", symbol: "doc.text.fill", label: tr("document en ligne"),
                       hint: tr("Un Google Docs, un PDF ou une page"), example: "https://…"),
        ]),
    ] }

    private static let byKey = PerLanguage<[String: EntityKind]> {
        var d = Dictionary(uniqueKeysWithValues: (groups.flatMap(\.kinds) + [other]).map { ($0.key.lowercased(), $0) })
        // names written by other tools
        for (alias, key) in ["domain": "domaine", "email": "e-mail", "phone": "téléphone", "place": "lieu", "trip": "trajet"] { d[alias] = d[key] }
        return d
    }

    static func kind(_ t: String?) -> EntityKind? { t.flatMap { byKey.value[$0.lowercased()] } }

    static func symbol(_ t: String?) -> String { kind(t)?.symbol ?? other.symbol }

    /// The type in the app's language; a type typed by hand stays as written.
    static func label(_ t: String) -> String {
        let s = kind(t)?.label ?? t
        // a brand is written its own way: « npm », « dev.to »
        if symbol(t).hasPrefix(Glyph.logo) { return s }
        return s.count <= 3 ? s.uppercased() : s.prefix(1).uppercased() + s.dropFirst()
    }
}

/// The types sorted by family, for the system's own menus.
struct EntityTypeItems: View {
    let pick: (String) -> Void

    var body: some View {
        ForEach(EntityTypes.groups) { g in
            Menu {
                ForEach(g.kinds) { k in
                    Button { pick(k.key) } label: { GlyphLabel(EntityTypes.label(k.key), symbol: k.symbol) }
                }
            } label: { Label(g.label, systemImage: g.symbol) }
        }
        Divider()
        Button { pick(EntityTypes.other.key) } label: {
            Label(EntityTypes.label(EntityTypes.other.key), systemImage: EntityTypes.other.symbol)
        }
    }
}
