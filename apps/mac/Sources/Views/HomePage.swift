import SwiftUI
import AppKit

struct HomePage: View {
    @EnvironmentObject var store: VaultStore
    @State private var title = ""
    @State private var naming = false
    @State private var adding = false
    @State private var sheet: ProjectSheet?

    var body: some View {
        PageFrame(title: tr("Bonjour \(store.identity?.name ?? store.author)"), subtitle: subtitle, trailing: {
            HStack(spacing: 6) {
                Button { store.showSettings = true } label: { Image(systemName: "gearshape") }
                    .buttonStyle(HushButtonStyle())
                    .help("Réglages").accessibilityLabel(Text("Réglages"))
                Button { store.close() } label: { Image(systemName: "lock") }
                    .buttonStyle(HushButtonStyle())
                    .help("Verrouiller").accessibilityLabel(Text("Verrouiller"))
                Menu {
                    Button { startNaming() } label: { Label("Nouveau projet", systemImage: "plus") }
                    Button { adding = true } label: { Label("Avec un fichier ou une invitation…", systemImage: "tray.and.arrow.down") }
                } label: {
                    Label("Ajouter un projet", systemImage: "plus")
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(HushButtonStyle(primary: true))
                .fixedSize()
                .background {
                    Button("Nouveau projet", action: startNaming).keyboardShortcut("n", modifiers: .command).opacity(0).accessibilityHidden(true)
                }
            }
        }) {
            if store.investigations.isEmpty {
                VStack(spacing: 18) {
                    EmptyState(title: "Aucun projet pour l'instant",
                               detail: "Un projet rassemble tout ce que tu trouves sur un sujet : notes, liens, fichiers, entités, et les flèches qui les relient.",
                               symbol: "folder.badge.plus")
                        .frame(height: 220)
                    HStack(spacing: 8) {
                        HushField(placeholder: "Titre du premier projet", text: $title)
                            .frame(width: 280)
                            .onSubmit(create)
                        Button("Créer", action: create).buttonStyle(HushButtonStyle(primary: true))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    ForEach(store.copies.filter { $0.ahead && $0.into != nil }) { copy in
                        MergeOffer(copy: copy, title: title(of: copy)) { sheet = .merge(copy) }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 14)], spacing: 14) {
                        if naming { NewInvestigationCard(naming: $naming, title: $title, create: create) }
                        ForEach(store.recentProjects) { inv in
                            InvestigationCard(inv: inv)
                                .overlay(alignment: .bottomTrailing) {
                                    InvestigationMenu(id: inv.uuid, title: inv.title, sheet: $sheet)
                                        .padding(.trailing, 6).padding(.bottom, 9)
                                }
                                .contextMenu { ProjectMenuItems(id: inv.uuid, title: inv.title, sheet: $sheet) }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $adding) { AddProjectSheet().environmentObject(store) }
        .projectSheets($sheet, store)
        .onAppear { store.loadOverviews() }
    }

    private func startNaming() {
        guard !store.investigations.isEmpty else { return }
        withAnimation(HushMotion.snap) { naming = true }
    }

    private var subtitle: String {
        let lock = store.meta?.encrypted == false ? tr("non chiffré") : tr("chiffré")
        return "\(store.meta?.name ?? "Hush") (\(lock)) · " + count
    }

    private var count: String {
        switch store.investigations.count {
        case 0: return tr("Ton coffre est prêt.")
        default: return tr("\(store.investigations.count) projets.")
        }
    }

    private func create() {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        title = ""
        naming = false
        store.createInvestigation(t)
    }

    private func title(of copy: CopyInfo) -> String {
        store.investigations.first { $0.uuid == copy.investigation }?.title ?? ""
    }
}

/// The title of a new project, first in the grid while it is being typed.
private struct NewInvestigationCard: View {
    @Binding var naming: Bool
    @Binding var title: String
    let create: () -> Void
    @FocusState private var focused: Bool

    private var ready: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HushLabel("Nouveau projet")
            HushField(placeholder: "Titre du projet", text: $title)
                .focused($focused)
                .onSubmit(create)
                .onExitCommand(perform: cancel)
            Spacer(minLength: 0)
            HStack {
                Button("Annuler", action: cancel).buttonStyle(HushButtonStyle())
                Spacer()
                Button("Créer", action: create).buttonStyle(HushButtonStyle(primary: true))
                    .disabled(!ready).opacity(ready ? 1 : 0.5)
            }
        }
        .padding(14)
        .frame(height: InvestigationCard.height)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(HushTheme.accent.opacity(0.5), lineWidth: 1))
        .onAppear { focused = true }
    }

    private func cancel() {
        withAnimation(HushMotion.snap) { naming = false }
        title = ""
    }
}

/// A project: its graph in small, its title, what it holds and when it last changed.
private struct InvestigationCard: View {
    static let height: CGFloat = 206

    @EnvironmentObject var store: VaultStore
    let inv: InvSummary
    @State private var hover = false

    private var overview: ProjectOverview? { store.overviews[inv.uuid] }
    private var isCopy: Bool { store.copies.contains { $0.investigation == inv.uuid } }

    var body: some View {
        Button { store.open(inv.uuid) } label: {
            VStack(alignment: .leading, spacing: 0) {
                GraphPreview(overview: overview)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Rectangle().fill(HushTheme.line).frame(height: 0.75)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(verbatim: inv.title)
                            .font(.system(size: 14, weight: .semibold)).foregroundColor(HushTheme.text).lineLimit(1)
                        if isCopy {
                            Label("Ma copie", systemImage: "doc.on.doc").font(.system(size: 10.5)).foregroundColor(HushTheme.secondary).fixedSize()
                                .help("Ta copie d'un projet reçu en fichier : elle est à toi, à part de l'original.")
                        }
                    }
                    if let o = overview {
                        Text(verbatim: contents(o)).font(.system(size: 11.5)).foregroundColor(HushTheme.secondary).lineLimit(1)
                        Text("Modifié \(o.changed.ago)").font(.system(size: 11)).foregroundColor(HushTheme.muted).lineLimit(1)
                            .help(o.changed.formatted(date: .long, time: .shortened))
                    }
                }
                .padding(.leading, 14).padding(.trailing, 40).padding(.vertical, 11)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Self.height)
            .background(Color.white.opacity(hover ? 0.05 : 0.025))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(hover ? 0.18 : 0.08), lineWidth: 0.75))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(HushMotion.snap) { hover = h } }
    }

    private func contents(_ o: ProjectOverview) -> String {
        var parts = [tr("\(o.items.count) éléments")]
        if !o.tree.links.isEmpty { parts.append(tr("\(o.tree.links.count) liens")) }
        if o.members > 1 { parts.append(tr("\(o.members) membres")) }
        return parts.joined(separator: " · ")
    }
}

/// The shape of a project's graph: its cards where they are, and the links between them.
private struct GraphPreview: View {
    let overview: ProjectOverview?

    var body: some View {
        if let o = overview, case let cards = o.tree.shown(o.items), !cards.isEmpty {
            let places = o.tree.positions(for: cards)
            Canvas { ctx, size in
                let xs = places.values.map(\.x), ys = places.values.map(\.y)
                let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
                    .insetBy(dx: -150, dy: -80)
                // a lone card stays small, a large graph stays readable
                let k = min((size.width - 24) / box.width, (size.height - 24) / box.height, 0.2)
                func at(_ p: CGPoint) -> CGPoint {
                    CGPoint(x: size.width / 2 + (p.x - box.midX) * k, y: size.height / 2 + (p.y - box.midY) * k)
                }
                var lines = Path()
                for l in o.tree.links {
                    guard let a = places[l.from], let b = places[l.to] else { continue }
                    lines.move(to: at(a))
                    lines.addLine(to: at(b))
                }
                ctx.stroke(lines, with: .color(.white.opacity(0.22)), lineWidth: 1)
                for c in cards {
                    let p = at(places[c.uuid]!)
                    let w = max(6, 210 * k), h = max(4, 84 * k)
                    let card = Path(roundedRect: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), cornerRadius: min(4, h / 3))
                    ctx.fill(card, with: .color(Color(white: 0.17)))
                    ctx.stroke(card, with: .color(.white.opacity(0.3)), lineWidth: 0.75)
                }
            }
            .accessibilityHidden(true)
        } else if overview != nil {
            Text("Vide pour l'instant").font(.system(size: 11.5)).foregroundColor(HushTheme.muted)
        } else {
            Color.clear
        }
    }
}

private extension Date {
    var ago: String { RelativeDateTimeFormatter().localizedString(for: min(self, Date()), relativeTo: Date()) }
}
