import SwiftUI

/// A card that already has what is being typed.
struct SameCard: Decodable, Hashable, Sendable {
    let project: UUID
    let projectTitle: String
    let item: UUID
    let title: String
    /// The detail that has it. None: its title or its address.
    let field: String?
}

/// A value being typed, as the core compares it.
struct LookedValue: Hashable {
    let value: String
    /// It names someone or something whatever its shape, as a title or an alias do.
    let sure: Bool

    private static let sureNames: Set<String> = Set(["Pseudo", "Nom complet", "Numéro d'entreprise", "Plaque"] + Brands.all.map(\.name))
    /// Shared by many cards that have nothing else in common.
    private static let common: Set<String> = [FieldCatalog.source, FieldCatalog.tags, "Serveurs DNS", "Hébergeur", "Registrar", "Opérateur", "Employeur", "Plateformes"]

    /// The details worth comparing, without those the card already had.
    static func details(_ drafts: [DetailDraft], but old: Item?) -> [LookedValue] {
        let had = Set((old?.fields ?? []).map(\.value) + [old?.url].compactMap { $0 })
        return drafts.compactMap { d in
            let name = FieldCatalog.base(FieldCatalog.stored(d.name)), value = d.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, !had.contains(value), !common.contains(name) else { return nil }
            return LookedValue(value: value, sure: sureNames.contains(name))
        }
    }
}

/// Says that what is typed is already on another card, and leads to it. It never prevents from adding.
struct SameCards: View {
    @EnvironmentObject var store: VaultStore
    let values: [LookedValue]
    /// The card being changed.
    let except: UUID?
    /// Whether one of them is in this project.
    @Binding var here: Bool
    /// Where to keep away from what is around, once there is something to say.
    let away: Edge.Set
    /// Before going to the card found.
    let leave: () -> Void
    @State private var found: [SameCard] = []

    private static let most = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(found.prefix(Self.most), id: \.self) { row($0) }
            if found.count > Self.most {
                Text(verbatim: "+ \(found.count - Self.most)").font(.system(size: 11.5)).foregroundColor(HushTheme.secondary).padding(.leading, 13)
            }
        }
        .padding(away, found.isEmpty ? 0 : 10)
        .task(id: values) {
            // not at each letter
            try? await Task.sleep(for: .milliseconds(values.isEmpty ? 0 : 250))
            guard !Task.isCancelled else { return }
            let now = await store.same(values, except: except)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.15)) { found = now }
            here = now.contains { $0.project == store.currentInvestigation }
        }
    }

    private func row(_ s: SameCard) -> some View {
        let inside = s.project == store.currentInvestigation
        let place = ([inside ? nil : s.projectTitle, s.title, s.field.map { FieldCatalog.label(FieldCatalog.base($0)) }] as [String?]).compactMap { $0 }
        return HStack(spacing: 11) {
            Image(systemName: inside ? "square.on.square" : "folder").font(.system(size: 13)).foregroundColor(HushTheme.accent).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(inside ? "Déjà dans ce projet" : "Aussi dans un autre projet").font(.system(size: 12.5, weight: .medium)).foregroundColor(HushTheme.text)
                Text(verbatim: place.joined(separator: " · ")).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button(inside ? "Voir la carte" : "Ouvrir le projet") {
                leave()
                store.show(s)
            }
            .buttonStyle(HushButtonStyle())
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(HushTheme.accent.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HushTheme.accent.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}
