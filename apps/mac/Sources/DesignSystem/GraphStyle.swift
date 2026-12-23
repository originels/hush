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

    /// A thing of no listed type.
    var isCustom: Bool { kind == .entity && (entityType == nil || entityType?.lowercased() == "autre") }

    /// The type as the graph writes it.
    var shownType: String { isCustom ? tr("Entité personnalisée") : typeLabel }

    /// The details that have a value.
    var known: [Field] { (fields ?? []).filter { !$0.value.isEmpty } }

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
        // the words without their Markdown signs
        let s = body.map {
            $0.replacingOccurrences(of: "^#{1,6} ", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\*{1,2}([^*]+)\\*{1,2}", with: "$1", options: .regularExpression)
        }.joined(separator: " ")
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
