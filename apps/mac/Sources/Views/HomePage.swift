import SwiftUI

struct HomePage: View {
    @EnvironmentObject var store: VaultStore
    @State private var title = ""

    var body: some View {
        PageFrame(title: "Bonjour \(store.author)", subtitle: subtitle) {
            if store.investigations.isEmpty {
                VStack(spacing: 18) {
                    EmptyState(title: "Aucune enquête pour l'instant",
                               detail: "Une enquête rassemble tout ce que tu trouves sur un sujet : notes, liens, fichiers, entités, et les flèches qui les relient.",
                               mood: .wink)
                        .frame(height: 220)
                    HStack(spacing: 8) {
                        HushField(placeholder: "Titre de la première enquête", text: $title)
                            .frame(width: 280)
                            .onSubmit(create)
                        Button("Créer", action: create).buttonStyle(HushButtonStyle(primary: true))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12)], spacing: 12) {
                        ForEach(store.investigations) { inv in
                            InvestigationCard(inv: inv)
                        }
                    }
                }
            }
        }
    }

    private var subtitle: String {
        let open = store.investigations.filter { $0.status == .open }.count
        switch store.investigations.count {
        case 0: return "Ton coffre est prêt."
        case 1: return "1 enquête, \(open) en cours."
        default: return "\(store.investigations.count) enquêtes, \(open) en cours."
        }
    }

    private func create() {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        title = ""
        store.createInvestigation(t)
    }
}

private struct InvestigationCard: View {
    @EnvironmentObject var store: VaultStore
    let inv: InvSummary
    @State private var hover = false

    var body: some View {
        Button { store.open(inv.uuid) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "magnifyingglass.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(inv.status == .open ? HushTheme.accent : HushTheme.muted)
                    Spacer()
                    Text(inv.status.label)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(HushTheme.secondary)
                        .padding(.horizontal, 7).frame(height: 18)
                        .background(Capsule().fill(Color.white.opacity(0.06)))
                }
                Text(inv.title)
                    .font(.system(size: 14, weight: .semibold)).foregroundColor(HushTheme.text)
                    .lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text("Version \(inv.head.prefix(7))")
                    .font(.system(size: 10.5, design: .monospaced)).foregroundColor(HushTheme.muted)
            }
            .padding(14)
            .frame(height: 128)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(hover ? 0.05 : 0.025)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(hover ? 0.14 : 0.08), lineWidth: 0.75))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(HushMotion.snap) { hover = h } }
    }
}
