import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// One's own picture, or the first letter of the name.
struct ProfilePhoto: View {
    @EnvironmentObject var store: VaultStore
    let size: CGFloat
    /// nil: a circle.
    var corner: CGFloat?
    var tint = HushTheme.text
    var fill = Color.white.opacity(0.12)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner ?? size / 2, style: corner == nil ? .circular : .continuous)
        Group {
            if let photo = store.photo {
                Image(nsImage: photo).resizable().interpolation(.high).scaledToFill()
            } else {
                Text(verbatim: String((store.identity?.name ?? store.author).prefix(1)).uppercased())
                    .font(.system(size: size * 0.42, weight: .semibold)).foregroundColor(tint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(fill)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .accessibilityHidden(true)
    }
}

/// The picture another member shares in the open project. Read once: a new picture has another `photo`.
struct MemberPhoto: View {
    @EnvironmentObject var store: VaultStore
    let member: MemberInfo
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.12))
            if let image { Image(nsImage: image).resizable().interpolation(.high).scaledToFill() }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
        .onChange(of: member.photo, initial: true) { image = store.memberPhoto(member) }
    }
}

/// The picture as a button that lets one choose another.
struct ProfilePhotoButton: View {
    @EnvironmentObject var store: VaultStore
    let size: CGFloat
    var corner: CGFloat?
    @State private var hover = false

    var body: some View {
        let title = store.photo == nil ? tr("Choisir une photo") : tr("Changer la photo")
        Button { store.choosePhoto() } label: {
            ProfilePhoto(size: size, corner: corner)
                .overlay {
                    if hover {
                        ZStack {
                            Color.black.opacity(0.55)
                            Image(systemName: "camera.fill").font(.system(size: size * 0.34)).foregroundColor(.white)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: corner ?? size / 2, style: corner == nil ? .circular : .continuous))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(title)
        .accessibilityLabel(title)
        .contextMenu {
            Button(title) { store.choosePhoto() }
            if store.photo != nil { Button(tr("Retirer la photo")) { store.setPhoto(nil) } }
        }
    }
}

extension VaultStore {
    func memberPhoto(_ m: MemberInfo) -> NSImage? {
        guard let h = handle, let inv = currentInvestigation, let photo = m.photo else { return nil }
        let name = "\(inv) \(m.key) \(photo)" as NSString
        if let known = PreviewCache.shared.members.object(forKey: name) { return known }
        let data: String? = try? h.get("member_photo", ["inv": inv, "key": m.key])
        let image = data.flatMap { Data(base64Encoded: $0) }.flatMap(NSImage.init(data:))
        if let image { PreviewCache.shared.members.setObject(image, forKey: name) }
        return image
    }

    func choosePhoto() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.allowsMultipleSelection = false
        guard p.runModal() == .OK, let url = p.url else { return }
        guard let small = Self.profileJPEG(url) else {
            error = tr("Cette image ne peut pas être lue.")
            return
        }
        setPhoto(small)
    }

    /// The middle of the picture as a small square. Drawn again from its pixels, so that nothing
    /// written in the file (place, date, camera) goes into the vault.
    nonisolated static func profileJPEG(_ url: URL, side: Int = 256) -> Data? {
        let how: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                    kCGImageSourceThumbnailMaxPixelSize: side * 4]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, how as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let (w, h, s) = (CGFloat(image.width), CGFloat(image.height), CGFloat(side))
        let scale = s / min(w, h)
        ctx.setFillColor(CGColor(gray: 0.12, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: (s - w * scale) / 2, y: (s - h * scale) / 2, width: w * scale, height: h * scale))
        guard let square = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, square, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
