import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The graph, on the whole page: the rest is in the sidebar.
struct InvestigationPage: View {
    @EnvironmentObject var store: VaultStore
    @State private var resolving = false

    var body: some View {
        if let data = store.current {
            VStack(alignment: .leading, spacing: 8) {
                if !data.conflicts.isEmpty {
                    ConflictBanner(conflicts: data.conflicts) { resolving = true }
                        .padding([.horizontal, .top], 8)
                }
                GraphView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                        loadURLs(providers) { store.addFiles($0) }
                        return true
                    }
            }
            .sheet(isPresented: $resolving) { ConflictsSheet() }
        } else {
            EmptyState(title: "Choisis une enquête", detail: "Ou crée-en une avec le + de la barre latérale.")
        }
    }
}

extension InvestigationData {
    /// « 2 éléments · 1 lien »
    var counts: String {
        // arrows of trashed cards wait with them
        let here = Set(items.map(\.uuid))
        let l = tree.links.filter { here.contains($0.from) && here.contains($0.to) }.count
        return tr("\(items.count) éléments") + " · " + tr("\(l) liens")
    }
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
