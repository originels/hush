import SwiftUI

/// Colours a card can take, and what each kind of card looks like by default.
enum CardColor: String, CaseIterable, Identifiable {
    case blue, violet, green, amber, red, grey

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .blue: HushTheme.accent
        case .violet: Color(hex: "#A78BFA")
        case .green: Color(hex: "#34D399")
        case .amber: Color(hex: "#F5B544")
        case .red: Color(hex: "#FF6B6B")
        case .grey: Color(hex: "#9AA1AC")
        }
    }

    var label: String {
        switch self {
        case .blue: tr("Bleu")
        case .violet: tr("Violet")
        case .green: tr("Vert")
        case .amber: tr("Ambre")
        case .red: tr("Rouge")
        case .grey: tr("Gris")
        }
    }
}

enum EntityTypes {
    static let all = ["personne", "pseudo", "organisation", "domaine", "ip", "e-mail", "téléphone", "lieu", "compte", "véhicule", "crypto", "autre"]

    static func symbol(_ t: String?) -> String {
        switch t?.lowercased() {
        case "personne": "person.fill"
        case "pseudo": "at"
        case "organisation": "building.2.fill"
        case "domaine", "domain": "globe"
        case "ip": "network"
        case "e-mail", "email": "envelope.fill"
        case "téléphone", "phone": "phone.fill"
        case "lieu", "place": "mappin.and.ellipse"
        case "compte": "person.crop.circle"
        case "véhicule": "car.fill"
        case "crypto": "bitcoinsign.circle.fill"
        default: "circle.hexagongrid.fill"
        }
    }

    /// The type in the app's language. Types are stored in French in the vault, so every member's
    /// Hush shows them in its own language; a type typed by hand stays as written.
    static func label(_ t: String) -> String {
        let s: String = switch t.lowercased() {
        case "personne": tr("personne")
        case "pseudo": tr("pseudo")
        case "organisation": tr("organisation")
        case "domaine", "domain": tr("domaine")
        case "ip": tr("ip")
        case "e-mail", "email": tr("e-mail")
        case "téléphone", "phone": tr("téléphone")
        case "lieu", "place": tr("lieu")
        case "compte": tr("compte")
        case "véhicule": tr("véhicule")
        case "crypto": tr("crypto")
        case "autre": tr("autre")
        default: t
        }
        return s.count <= 3 ? s.uppercased() : s.prefix(1).uppercased() + s.dropFirst()
    }
}

extension Item {
    /// The card's colour: the one chosen, or the default of its kind.
    var tint: Color {
        if let c = color.flatMap(CardColor.init(rawValue:)) { return c.color }
        switch kind {
        case .entity: return HushTheme.accent
        case .link: return Color(hex: "#5EC8E5")
        case .image: return Color(hex: "#A78BFA")
        case .text: return Color(hex: "#F5B544")
        case .file, .folder: return Color(hex: "#9AA1AC")
        }
    }

    var symbol: String { kind == .entity ? EntityTypes.symbol(entityType) : kind.symbol }

    var typeLabel: String {
        if let t = entityType { return EntityTypes.label(t) }
        return kind.label
    }

    /// One line under the title.
    var caption: String? {
        if let f = file { return "\(f.size.humanSize) · \(f.name.split(separator: ".").last.map { $0.uppercased() } ?? f.mime)" }
        if let u = url { return URL(string: u)?.host ?? u }
        return nil
    }

    /// A few lines of the note, for note cards.
    var preview: String? {
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        let lines = t.split(separator: "\n", omittingEmptySubsequences: true)
        let body = lines.first.map(String.init) == title ? lines.dropFirst() : lines[...]
        let s = body.joined(separator: " ")
        return s.isEmpty ? nil : s
    }
}

enum LinkPresets {
    /// Suggested names for an arrow, in the app's language: the name chosen is stored as written.
    static var all: [String] {
        [tr("résout vers"), tr("appartient à"), tr("possède"), tr("a écrit"), tr("connaît"), tr("utilise"),
         tr("mentionne"), tr("même personne que"), tr("hébergé par"), tr("publié sur")]
    }
}
