import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct FilesPage: View {
    @EnvironmentObject var store: VaultStore
    /// The file under the pointer: Space shows it large, like the Finder.
    @State private var hovered: UUID?
    @State private var looking: UUID?
    @State private var dropping = false
    @State private var reading: UUID?

    private func pick() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        if p.runModal() == .OK { store.addFiles(p.urls, aside: true) }
    }

    var body: some View {
        let files = store.items.filter { $0.file != nil }
        // a folder that is not on the graph yet can only be found here
        let folders = store.items.filter { $0.kind == .folder && store.current?.tree.flags[$0.uuid]?.aside == true }
        let total = files.reduce(UInt64(0)) { $0 + ($1.file?.size ?? 0) }
        PageFrame(title: tr("Médiathèque"), subtitle: [tr("\(files.count) fichiers"), total.humanSize, store.current?.tree.title ?? "", tr("Espace pour un aperçu")].joined(separator: " · ")) {
            Button(action: pick) { Label("Ajouter des fichiers", systemImage: "plus") }
                .buttonStyle(HushButtonStyle(primary: true))
                .help("Choisis des fichiers ou des dossiers, ou glisse-les sur la page")
        } content: {
            if files.isEmpty && folders.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "paperclip").font(.system(size: 22)).foregroundColor(HushTheme.muted)
                    Text("Aucun fichier").font(.system(size: 14, weight: .semibold)).foregroundColor(HushTheme.text)
                    Text("Glisse des fichiers ou des dossiers ici : ils sont découpés, compressés et chiffrés dans le coffre.")
                        .font(.system(size: 12)).foregroundColor(HushTheme.secondary).multilineTextAlignment(.center).frame(maxWidth: 340)
                    Button(action: pick) { Text("Ajouter des fichiers") }.buttonStyle(HushButtonStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
                        ForEach(folders + files) { item in
                            FileTile(item: item, hovered: $hovered, reading: $reading) { look(item.uuid) }
                        }
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            loadURLs(providers) { store.addFiles($0, aside: true) }
            return true
        }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(HushTheme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(HushTheme.accent.opacity(0.07)))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .modifier(CardPanel(item: $reading))
        .overlay {
            if looking != nil {
                QuickLookOverlay(files: files, current: $looking)
            }
        }
        .background(PreviewKeys { key in keyDown(key, files) })
    }

    private func look(_ u: UUID?) {
        if let u, store.item(u)?.file == nil { return }
        withAnimation(HushMotion.snap) { looking = u }
        if let u { store.selection = u }
    }

    /// Space opens the file under the pointer (or the selected one) and closes the preview; the arrows move.
    private func keyDown(_ key: UInt16, _ files: [Item]) -> Bool {
        switch key {
        case KeyCode.space:
            look(looking == nil ? (hovered ?? store.selection.flatMap { s in files.first { $0.uuid == s }?.uuid }) : nil)
            return true
        case KeyCode.escape where looking != nil:
            look(nil)
            return true
        case KeyCode.left, KeyCode.right, KeyCode.up, KeyCode.down:
            guard looking != nil, let i = files.firstIndex(where: { $0.uuid == looking }) else { return false }
            let j = i + ((key == KeyCode.left || key == KeyCode.up) ? -1 : 1)
            if files.indices.contains(j) { look(files[j].uuid) }
            return true
        default:
            return false
        }
    }
}

private struct FileTile: View {
    @EnvironmentObject var store: VaultStore
    let item: Item
    @Binding var hovered: UUID?
    @Binding var reading: UUID?
    let look: () -> Void
    @State private var hover = false

    private var selected: Bool { store.selection == item.uuid }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FileThumbnail(item: item, play: look)
            Text(item.title).font(.system(size: 12, weight: .medium)).foregroundColor(HushTheme.text).lineLimit(1)
            HStack(spacing: 6) {
                Text(item.file?.size.humanSize ?? item.shownType).font(.system(size: 10.5)).foregroundColor(HushTheme.muted).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 0)
                if !store.isOnGraph(item) {
                    Button { store.setOnGraph(item, true) } label: {
                        Text("Ajouter au graphe").font(.system(size: 10.5, weight: .medium)).foregroundColor(HushTheme.accent).lineLimit(1)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .help("Ajouter au graphe")
                }
            }
            .frame(height: 14)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(selected ? 0.09 : (hover ? 0.05 : 0.02))))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? HushTheme.accent : Color.white.opacity(0.08), lineWidth: selected ? 1.2 : 0.75))
        .contentShape(Rectangle())
        .onHover { h in
            hover = h
            if h { hovered = item.uuid } else if hovered == item.uuid { hovered = nil }
        }
        .simultaneousGesture(TapGesture().onEnded { if NSEvent.modifierFlags.isDisjoint(with: [.shift, .command]) { CardPanel.click(item.uuid, $reading, store) } else { store.selection = item.uuid } })
        .contextMenu {
            let on = store.isOnGraph(item)
            Button(on ? "Retirer du graphe" : "Ajouter au graphe") { store.setOnGraph(item, !on) }
            if item.file != nil {
                Button("Aperçu") { look() }
                SpoilerItems(item: item)
            }
            Divider()
            CardMenu(item: item)
        }
    }
}

/// Blurs a file, or stops.
struct SpoilerItems: View {
    @EnvironmentObject var store: VaultStore
    let item: Item

    var body: some View {
        let on = store.isSpoiler(item.uuid)
        if on, !store.isCovered(item.uuid) { Button("Flouter à nouveau") { store.revealed.remove(item.uuid) } }
        Button(on ? "Retirer le spoiler" : "Mettre en spoiler") { store.setSpoiler(item.uuid, !on) }
    }
}

/// What changed between a version and now.
struct DiffSummary: View {
    let diff: Diff

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Depuis cette version :").font(.system(size: 10.5, weight: .semibold)).foregroundColor(HushTheme.muted)
            if diff.isEmpty { Text("aucun changement").font(.system(size: 11.5)).foregroundColor(HushTheme.muted) }
            DiffLines(diff: diff)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.03)))
    }
}

/// One line per item or link added, removed or changed.
struct DiffLines: View {
    let diff: Diff

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(diff.added) { line("+", $0.title, HushTheme.green) }
            ForEach(diff.removed) { line("−", $0.title, HushTheme.red) }
            ForEach(diff.changed, id: \.after.uuid) { c in
                line("~", c.after.title, HushTheme.amber)
                ForEach(Array(c.text.filter { $0.tag != " " }.prefix(6).enumerated()), id: \.offset) { _, l in
                    Text(verbatim: "\(l.tag) \(l.text)").font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(l.tag == "+" ? HushTheme.green : HushTheme.red).padding(.leading, 16)
                }
            }
            ForEach(diff.linksAdded, id: \.self) { line("+", tr("lien \($0.label)"), HushTheme.green) }
            ForEach(diff.linksRemoved, id: \.self) { line("−", tr("lien \($0.label)"), HushTheme.red) }
        }
    }

    private func line(_ sign: String, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Text(sign).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundColor(color).frame(width: 10)
            Text(text).font(.system(size: 11.5)).foregroundColor(HushTheme.body).lineLimit(1)
        }
    }
}

/// What was taken out of the investigation, beside the sidebar: anything can come back.
struct TrashPanel: View {
    @EnvironmentObject var store: VaultStore
    /// The height there is beside the sidebar.
    let room: CGFloat
    let close: () -> Void

    var body: some View {
        let trash = store.current?.trash ?? []
        VStack(alignment: .leading, spacing: 0) {
            PanelTitle(title: tr("Corbeille"), detail: trash.isEmpty ? "" : tr("Tout reste récupérable"))
            PanelLine()
            if trash.isEmpty {
                EmptyState(title: "La corbeille est vide", detail: "Rien n'a été retiré de ce projet.", symbol: "trash")
                    .frame(height: 200)
            } else {
                PanelScroll(max: room - 50) {
                    VStack(spacing: 0) {
                        ForEach(trash) { item in
                            HStack(spacing: 12) {
                                Glyph(item.symbol, size: 13).foregroundColor(HushTheme.secondary)
                                    .frame(width: 30, height: 30)
                                    .background(Circle().fill(Color.white.opacity(0.06)))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: item.title).font(.system(size: 13, weight: .medium)).foregroundColor(HushTheme.text)
                                        .help(item.title)
                                    Text(verbatim: item.shownType).font(.system(size: 11)).foregroundColor(HushTheme.secondary)
                                }
                                .lineLimit(1)
                                Spacer(minLength: 4)
                                Button("Récupérer") { store.restoreItem(item.uuid) }.buttonStyle(HushButtonStyle()).fixedSize()
                                    .help("Remet la carte dans le projet")
                            }
                            .padding(.horizontal, 14).frame(height: 52)
                            if item.id != trash.last?.id { PanelLine() }
                        }
                    }
                }
            }
        }
        .modifier(PanelFrame(width: HistoryPanel.width, close: close))
    }
}
