import SwiftUI

// What a merge leaves to choose, when two people changed the same thing.

/// Above the graph when a merge left choices to make.
struct ConflictBanner: View {
    let conflicts: [ConflictInfo]
    let open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(HushTheme.amber)
            Text(text).font(.system(size: 12, weight: .medium)).foregroundColor(HushTheme.text)
            Spacer()
            Button("Choisir", action: open).buttonStyle(HushButtonStyle(primary: true))
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(HushTheme.amber.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HushTheme.amber.opacity(0.35), lineWidth: 0.75))
    }

    private var text: String {
        let who = Set(conflicts.map(\.theirsAuthor)).sorted().joined(separator: ", ")
        let n = conflicts.count
        return tr("\(n) éléments modifiés des deux côtés (toi et \(who)) : choisis quelle version garder.")
    }
}

/// Each conflicting item: the two versions side by side, keep mine or take theirs.
struct ConflictsSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let conflicts = store.current?.conflicts ?? []
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Conflits").font(.system(size: 17, weight: .bold)).foregroundColor(HushTheme.text)
                Spacer()
                Button("Fermer") { dismiss() }.buttonStyle(HushButtonStyle()).keyboardShortcut(.cancelAction)
            }
            Text("Vous avez modifié la même chose tous les deux. Ta version reste en place tant que tu n'as pas choisi ; l'autre est gardée dans l'historique quoi qu'il arrive.")
                .font(.system(size: 12)).foregroundColor(HushTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if conflicts.isEmpty {
                EmptyState(title: "Tout est tranché", detail: "Il n'y a plus de conflit dans ce projet.", symbol: "checkmark.circle")
                    .frame(height: 200)
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(conflicts) { c in ConflictCard(conflict: c) }
                    }
                }
            }
        }
        .padding(22)
        .frame(width: 620, height: 520)
        .background(HushTheme.window)
    }
}

private struct ConflictCard: View {
    @EnvironmentObject var store: VaultStore
    let conflict: ConflictInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: conflict.ours.symbol).foregroundColor(conflict.ours.tint)
                Text(conflict.ours.title).font(.system(size: 13.5, weight: .semibold)).foregroundColor(HushTheme.text).lineLimit(1)
            }
            ForEach(conflict.fields, id: \.self) { f in
                VStack(alignment: .leading, spacing: 6) {
                    HushLabel(verbatim: FieldNames.label(f))
                    HStack(alignment: .top, spacing: 8) {
                        side("Ta version", FieldNames.value(f, of: conflict.ours), HushTheme.accent)
                        side("Version de \(conflict.theirsAuthor)", FieldNames.value(f, of: conflict.theirs), HushTheme.amber)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Garder la mienne") { store.resolveConflict(conflict.item, takeTheirs: false) }
                    .buttonStyle(HushButtonStyle())
                Button("Prendre celle de \(conflict.theirsAuthor)") { store.resolveConflict(conflict.item, takeTheirs: true) }
                    .buttonStyle(HushButtonStyle(primary: true))
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.03)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
    }

    private func side(_ title: LocalizedStringKey, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10.5, weight: .semibold)).foregroundColor(tint)
            Text(value).font(.system(size: 12)).foregroundColor(HushTheme.text)
                .lineLimit(8).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.07)))
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
