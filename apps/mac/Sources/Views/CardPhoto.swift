import AppKit
import SwiftUI

/// The round picture of a card with its icon in a corner; without a picture, its icon as it was.
struct CardPhoto<Icon: View>: View {
    @EnvironmentObject var store: VaultStore
    let item: Item
    let size: CGFloat
    @ViewBuilder let icon: () -> Icon
    @State private var picture: NSImage?

    var body: some View {
        if let photo = store.photo(of: item) {
            Group {
                if let picture {
                    Image(nsImage: picture).resizable().interpolation(.high).scaledToFill()
                        .blur(radius: store.isCovered(photo.uuid) ? size / 4 : 0)
                } else {
                    Color.white.opacity(0.08)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
            .overlay(alignment: .bottomTrailing) {
                let badge = max(16, size * 0.36)
                Glyph(item.symbol, size: badge * 0.52, weight: .medium).foregroundColor(item.tint)
                    .frame(width: badge, height: badge)
                    .background(Circle().fill(HushTheme.window))
                    .overlay(Circle().strokeBorder(HushTheme.edge, lineWidth: 0.75))
                    .offset(x: badge * 0.2, y: badge * 0.12)
            }
            .task(id: photo.uuid) { picture = await store.fileFace(photo).picture }
        } else {
            icon()
        }
    }
}

/// Chooses the picture of a card: among the images of the project, or a file of this Mac.
struct PhotoPicker: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let item: Item

    var body: some View {
        let images = store.items.filter { $0.kind == .image }
        ExploreFrame(title: tr("Photo de profil"), detail: item.title, close: { dismiss() }) {
            if images.isEmpty {
                EmptyState(title: "Aucune image dans la Médiathèque", detail: "Choisis une image sur ton ordinateur. Elle sera aussi rangée dans la Médiathèque.", symbol: "photo")
                    .frame(maxWidth: .infinity).padding(.vertical, 20)
            } else {
                ExploreLabel(text: tr("Dans la Médiathèque"))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                    ForEach(images) { i in
                        Button {
                            store.setPhoto(item.uuid, i.uuid)
                            dismiss()
                        } label: { ImageTile(item: i, on: i.uuid == item.photo) }
                        .buttonStyle(.plain)
                    }
                }
            }
        } foot: {
            if item.photo != nil {
                Button("Retirer la photo") {
                    store.setPhoto(item.uuid, nil)
                    dismiss()
                }
                .buttonStyle(HushButtonStyle())
            }
            Spacer()
            Button("Choisir une image…") {
                let p = NSOpenPanel()
                p.allowedContentTypes = [.png, .jpeg, .webP, .gif]
                guard p.runModal() == .OK, let u = p.url else { return }
                store.setPhoto(item.uuid, file: u)
                dismiss()
            }
            .buttonStyle(HushButtonStyle(primary: true))
        }
    }
}

private struct ImageTile: View {
    @EnvironmentObject var store: VaultStore
    let item: Item
    let on: Bool
    @State private var picture: NSImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(spacing: 5) {
            Color.white.opacity(0.06).aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let picture {
                        Image(nsImage: picture).resizable().interpolation(.high).scaledToFill().blur(radius: store.isCovered(item.uuid) ? 14 : 0)
                    }
                }
                .clipShape(shape)
                .overlay(shape.strokeBorder(on ? HushTheme.text : HushTheme.edge, lineWidth: on ? 2 : 0.75))
            Text(verbatim: item.title).font(.system(size: 10.5)).foregroundColor(HushTheme.secondary).lineLimit(1).truncationMode(.middle)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(on ? .isSelected : [])
        .task(id: item.uuid) { picture = await store.fileFace(item).picture }
    }
}
