import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct InvestigationPage: View {
    @EnvironmentObject var store: VaultStore
    @State private var adding: ItemKind?
    @State private var checkpointing = false
    @State private var shared: ShareReady?
    @State private var resolving = false
    @State private var renaming: Renaming?

    private func share(_ data: InvestigationData) {
        guard let url = SharePanels.askDestination(title: data.tree.title),
              let code = store.share(data.tree.uuid, to: url) else { return }
        shared = ShareReady(title: data.tree.title, file: url, code: code)
    }

    var body: some View {
        if let data = store.current {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    HushHero(title: data.tree.title, subtitle: subtitle(data)) {
                        HStack(spacing: 6) {
                            Menu {
                                ForEach(Status.allCases, id: \.self) { s in
                                    Button(s.label) { store.setStatus(s) }
                                }
                            } label: {
                                Text(data.tree.status.label)
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 8).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
                            Button { checkpointing = true } label: { Label("Point d'étape", systemImage: "flag.fill") }
                                .buttonStyle(HushButtonStyle())
                                .help("Fige l'enquête avec un message, comme un commit")
                            Button { share(data) } label: { Label("Partager", systemImage: "square.and.arrow.up") }
                                .buttonStyle(HushButtonStyle())
                                .help("Écrit cette enquête seule dans un fichier fermé par un code, pour la donner à quelqu'un")
                            InvestigationMenu(rename: { renaming = Renaming(id: data.tree.uuid, title: data.tree.title) },
                                              share: { share(data) },
                                              delete: {
                                                  if InvestigationActions.confirmDelete(data.tree.title) { store.deleteInvestigation(data.tree.uuid) }
                                              })
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
                        }
                    }
                    if !data.conflicts.isEmpty {
                        ConflictBanner(conflicts: data.conflicts) { resolving = true }
                    }
                    HStack(spacing: 10) {
                        PillTabs(tabs: [(.graph, "Graphe", "point.3.connected.trianglepath.dotted"),
                                        (.list, "Liste", "list.bullet"),
                                        (.timeline, "Chronologie", "calendar.day.timeline.left")],
                                 selection: $store.tab)
                        AddBar(adding: $adding)
                    }
                    Group {
                        switch store.tab {
                        case .graph: GraphView()
                        case .list: ListView()
                        case .timeline: ChronologyView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
                    .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                        loadURLs(providers) { store.addFiles($0) }
                        return true
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 34)
                .padding(.bottom, 20)

                if let item = store.item(store.selection) {
                    Rectangle().fill(HushTheme.line).frame(width: 1)
                    Inspector(item: item)
                        .frame(width: 300)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                } else if let link = store.selectedLink {
                    Rectangle().fill(HushTheme.line).frame(width: 1)
                    LinkInspector(link: link)
                        .frame(width: 300)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(HushMotion.slide, value: store.selection)
            .animation(HushMotion.slide, value: store.selectedLink)
            .sheet(item: $adding) { kind in
                AddItemSheet(kind: kind)
            }
            .sheet(isPresented: $checkpointing) {
                CheckpointSheet()
            }
            .sheet(item: $shared) { ShareResultSheet(share: $0) }
            .sheet(isPresented: $resolving) { ConflictsSheet() }
            .sheet(item: $renaming) { RenameSheet(renaming: $0).environmentObject(store) }
        } else {
            EmptyState(title: "Choisis une enquête", detail: "Ou crée-en une avec le + de la barre latérale.")
        }
    }

    private func subtitle(_ d: InvestigationData) -> String {
        let n = d.items.count
        let l = d.tree.links.count
        let base = "\(n) élément\(n > 1 ? "s" : "") · \(l) lien\(l > 1 ? "s" : "")"
        return d.tree.summary.isEmpty ? base : "\(base) · \(d.tree.summary)"
    }
}

extension ItemKind: Identifiable {
    var id: String { rawValue }
}

func loadURLs(_ providers: [NSItemProvider], then: @escaping ([URL]) -> Void) {
    var urls: [URL] = []
    let group = DispatchGroup()
    for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
        group.enter()
        _ = p.loadObject(ofClass: URL.self) { u, _ in
            if let u { DispatchQueue.main.async { urls.append(u) } }
            group.leave()
        }
    }
    group.notify(queue: .main) { if !urls.isEmpty { then(urls) } }
}

/// The add buttons: note, link, entity, files.
struct AddBar: View {
    @EnvironmentObject var store: VaultStore
    @Binding var adding: ItemKind?

    var body: some View {
        // full labels when there is room, icons only when the side panel is open
        ViewThatFits(in: .horizontal) {
            buttons(labels: true)
            buttons(labels: false)
        }
    }

    private func buttons(labels: Bool) -> some View {
        HStack(spacing: 6) {
            button("Note", "text.alignleft", labels) { adding = .text }
            button("Lien", "link", labels) { adding = .link }
            button("Entité", "circle.hexagongrid.fill", labels) { adding = .entity }
            button("Fichiers", "doc.badge.plus", labels) {
                let p = NSOpenPanel()
                p.allowsMultipleSelection = true
                p.canChooseDirectories = true
                if p.runModal() == .OK { store.addFiles(p.urls) }
            }
        }
        .fixedSize()
    }

    private func button(_ title: String, _ symbol: String, _ labels: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if labels {
                Label(title, systemImage: symbol).labelStyle(.titleAndIcon)
            } else {
                Image(systemName: symbol)
            }
        }
        .buttonStyle(HushButtonStyle())
        .help("Ajouter : \(title.lowercased())")
        .accessibilityLabel(title)
    }
}

struct AddItemSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let kind: ItemKind

    @State private var title = ""
    @State private var text = ""
    @State private var url = ""
    @State private var entityType = "personne"
    @State private var source = ""

    static let entityTypes = ["personne", "pseudo", "organisation", "domaine", "ip", "e-mail", "téléphone", "lieu", "compte", "véhicule", "autre"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: kind.symbol).foregroundColor(HushTheme.accent)
                Text(heading).font(.system(size: 15, weight: .bold)).foregroundColor(HushTheme.text)
            }
            switch kind {
            case .entity:
                Picker("Type", selection: $entityType) {
                    ForEach(Self.entityTypes, id: \.self) { Text($0.capitalized).tag($0) }
                }
                .pickerStyle(.menu)
                HushField(placeholder: "Valeur (nom, domaine, adresse…)", text: $title)
            case .link:
                HushField(placeholder: "https://…", text: $url)
                HushField(placeholder: "Titre (facultatif)", text: $title)
            default:
                HushField(placeholder: "Titre", text: $title)
                TextEditor(text: $text)
                    .font(.system(size: 12.5))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 160)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.055)))
            }
            HushField(placeholder: "Source (où tu l'as trouvé, facultatif)", text: $source)
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.buttonStyle(HushButtonStyle())
                Button("Ajouter", action: add)
                    .buttonStyle(HushButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!valid)
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(Color.black)
    }

    private var heading: String {
        switch kind {
        case .entity: "Nouvelle entité"
        case .link: "Nouveau lien"
        default: "Nouvelle note"
        }
    }

    private var valid: Bool {
        kind == .link ? !url.trimmingCharacters(in: .whitespaces).isEmpty : !title.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func add() {
        let src = source.isEmpty ? nil : source
        switch kind {
        case .entity:
            store.addItem(kind: .entity, title: title, entityType: entityType, source: src)
        case .link:
            let u = url.trimmingCharacters(in: .whitespaces)
            let t = title.isEmpty ? (URL(string: u)?.host ?? u) : title
            store.addItem(kind: .link, title: t, url: u, source: src)
        default:
            store.addItem(kind: .text, title: title, text: text, source: src)
        }
        dismiss()
    }
}

struct CheckpointSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Point d'étape").font(.system(size: 15, weight: .bold)).foregroundColor(HushTheme.text)
            Text("Fige l'enquête telle qu'elle est. Tu pourras toujours revenir à ce point ou comparer avec.")
                .font(.system(size: 11.5)).foregroundColor(HushTheme.secondary)
            HushField(placeholder: "Ce qui a été établi", text: $message)
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.buttonStyle(HushButtonStyle())
                Button("Figer") {
                    store.checkpoint(message)
                    dismiss()
                }
                .buttonStyle(HushButtonStyle(primary: true))
                .keyboardShortcut(.defaultAction)
                .disabled(message.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
        .background(Color.black)
    }
}

// MARK: - List and timeline

struct ListView: View {
    @EnvironmentObject var store: VaultStore

    var body: some View {
        if store.items.isEmpty {
            EmptyState(title: "Rien encore", detail: "Ajoute une note, un lien, une entité, ou glisse des fichiers ici.")
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    rows(folder: nil, depth: 0)
                }
                .padding(8)
            }
        }
    }

    private func rows(folder: UUID?, depth: Int) -> AnyView {
        AnyView(ForEach(store.items.filter { $0.folder == folder }) { item in
            ItemRow(item: item, depth: depth)
            if item.kind == .folder {
                rows(folder: item.uuid, depth: depth + 1)
            }
        })
    }
}

struct ItemRow: View {
    @EnvironmentObject var store: VaultStore
    let item: Item
    var depth = 0
    @State private var hover = false

    var body: some View {
        let selected = store.selection == item.uuid
        HStack(spacing: 10) {
            Image(systemName: item.kind.symbol)
                .font(.system(size: 12))
                .foregroundColor(item.kind == .entity || item.kind == .folder ? HushTheme.accent : HushTheme.secondary)
                .frame(width: 18)
            Text(item.title).font(.system(size: 12.5)).foregroundColor(HushTheme.text).lineLimit(1)
            if let t = item.entityType {
                Text(t).font(.system(size: 10.5)).foregroundColor(HushTheme.muted)
            }
            Spacer()
            if let f = item.file {
                Text(f.size.humanSize).font(.system(size: 10.5)).foregroundColor(HushTheme.muted)
            }
            Text(item.created, format: .dateTime.day().month(.abbreviated).hour().minute())
                .font(.system(size: 10.5)).foregroundColor(HushTheme.muted)
        }
        .padding(.leading, 10 + CGFloat(depth) * 18)
        .padding(.trailing, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Color.white.opacity(0.09) : (hover ? Color.white.opacity(0.04) : .clear)))
        .contentShape(Rectangle())
        .onTapGesture { store.selection = item.uuid }
        .onTapGesture(count: 2) { if item.file != nil { store.preview(item) } }
        .onHover { hover = $0 }
    }
}

/// Everything in the order it entered the investigation, grouped by day.
struct ChronologyView: View {
    @EnvironmentObject var store: VaultStore

    var body: some View {
        let days = Dictionary(grouping: store.items) { Calendar.current.startOfDay(for: $0.created) }
        if store.items.isEmpty {
            EmptyState(title: "La chronologie est vide", detail: "Chaque élément ajouté prend sa place ici, à sa date.")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(days.keys.sorted(by: >), id: \.self) { day in
                        VStack(alignment: .leading, spacing: 6) {
                            HushLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide).year()))
                            ForEach(days[day]!.sorted { $0.created > $1.created }) { item in
                                HStack(alignment: .top, spacing: 10) {
                                    Text(item.created, format: .dateTime.hour().minute())
                                        .font(.system(size: 10.5, design: .monospaced)).foregroundColor(HushTheme.muted)
                                        .frame(width: 40, alignment: .trailing)
                                    Circle().fill(HushTheme.accent).frame(width: 7, height: 7).padding(.top, 4)
                                    ItemRow(item: item)
                                }
                            }
                        }
                    }
                }
                .padding(14)
            }
        }
    }
}
