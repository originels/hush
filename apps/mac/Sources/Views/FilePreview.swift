import AppKit
import PDFKit
import SwiftUI

// Previews of the files stored in the vault, read into memory only: nothing decrypted is written to disk.

/// What a file can be shown as.
enum PreviewKind {
    case image, pdf, text, video, none

    init(_ f: FileRef) {
        let ext = (f.name as NSString).pathExtension.lowercased()
        if f.mime.hasPrefix("image/") || ["png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tiff", "tif", "bmp"].contains(ext) {
            self = .image
        } else if f.mime == "application/pdf" || ext == "pdf" {
            self = .pdf
        } else if f.mime.hasPrefix("text/") || ["json", "xml", "csv", "tsv", "md", "markdown", "txt", "log", "yml", "yaml", "toml",
                                                "ini", "html", "htm", "css", "js", "ts", "py", "rs", "swift", "sh", "sql", "eml", "vcf"].contains(ext) {
            self = .text
        } else if ["mp4", "m4v", "mov", "3gp"].contains(ext) || ["video/mp4", "video/quicktime"].contains(f.mime) {
            // what the system plays by itself; the others open with their app
            self = .video
        } else {
            self = .none
        }
    }
}

/// What was read for a preview, kept in memory while the vault is open.
enum PreviewContent {
    case image(NSImage)
    case pdf(PDFDocument)
    case text(String)
    case video(VideoSource)
    case tooBig
    case unavailable
    /// A spoiler, until someone asks to see it.
    case covered
}

@MainActor
final class PreviewCache {
    static let shared = PreviewCache()
    private final class Box { let face: FileFace; init(_ f: FileFace) { face = f } }
    private let faces = NSCache<NSString, Box>()
    /// The members' pictures: the history shows the same one on many lines.
    let members = NSCache<NSString, NSImage>()

    init() {
        faces.countLimit = 400
        faces.totalCostLimit = 160 << 20
    }

    func face(_ sha: String) -> FileFace? { faces.object(forKey: sha as NSString)?.face }

    func store(_ sha: String, _ face: FileFace) {
        let size = face.picture?.size ?? .zero
        faces.setObject(Box(face), forKey: sha as NSString, cost: Int(size.width * size.height * 4))
    }

    /// Forgets everything, when the vault is locked or closed.
    func clear() {
        faces.removeAllObjects()
        members.removeAllObjects()
    }
}

extension VaultStore {
    /// The bytes of a stored file, read on a background thread, if it is not bigger than `max`.
    func fileData(_ item: Item, max: UInt64) async -> Data? {
        struct Out: Decodable, Sendable { let data: String }
        // the open investigation, also on pages (Files, Members…) that are not the investigation page
        guard let h = handle, let inv = current?.tree.uuid, let f = item.file, f.size <= max else { return nil }
        guard let out: Out = try? await h.getInBackground("read_file", ["inv": inv, "item": item.uuid, "max": max]) else { return nil }
        return Data(base64Encoded: out.data)
    }

    /// Everything the large preview needs.
    func previewContent(_ item: Item) async -> PreviewContent {
        guard let f = item.file else { return .unavailable }
        let kind = PreviewKind(f)
        let limit: UInt64 = kind == .text ? 8 << 20 : 128 << 20
        guard kind != .none else { return .unavailable }
        if kind == .video {
            guard let v = videoSource(item), (try? await v.asset.load(.isPlayable)) == true else { return .unavailable }
            return .video(v)
        }
        guard f.size <= limit else { return .tooBig }
        guard let data = await fileData(item, max: limit) else { return .unavailable }
        switch kind {
        case .image: return NSImage(data: data).map(PreviewContent.image) ?? .unavailable
        case .pdf: return PDFDocument(data: data).map(PreviewContent.pdf) ?? .unavailable
        case .text: return .text(String(decoding: data, as: UTF8.self))
        case .video, .none: return .unavailable
        }
    }
}

// MARK: - Thumbnail in the grid

/// The top of a file tile, the same picture as on the graph.
struct FileThumbnail: View {
    let item: Item
    let play: () -> Void

    var body: some View {
        FileFaceReader(item: item) { FilePicture(item: item, face: $0, play: play) }
            .frame(height: 104)
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Large preview (Space)

/// The large preview, like Quick Look: Space or Escape closes it, the arrows go to the next file.
struct QuickLookOverlay: View {
    @EnvironmentObject var store: VaultStore
    let files: [Item]
    @Binding var current: UUID?
    /// What the sidebar takes on the left and on the right, where the page goes under it.
    var beside: (left: CGFloat, right: CGFloat) = (0, 0)
    @Environment(\.layoutDirection) private var direction
    @State private var content: PreviewContent?
    /// Markdown shown formatted (the default) or as its source.
    @State private var showSource = false

    private var index: Int? { files.firstIndex { $0.uuid == current } }
    private var item: Item? { index.map { files[$0] } }

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture { close() }
            if let item {
                VStack(spacing: 0) {
                    header(item)
                    Divider().overlay(Color.white.opacity(0.08))
                    Group {
                        switch store.isCovered(item.uuid) ? .covered : content {
                        case .covered?:
                            SpoilerCover { store.revealed.insert(item.uuid) }
                        case nil:
                            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                        case .image(let img)?:
                            Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                                .frame(maxWidth: .infinity, maxHeight: .infinity).padding(16)
                        case .pdf(let doc)?:
                            PDFPreview(document: doc)
                        case .text(let t)? where isMarkdown(item) && !showSource:
                            ScrollView { MarkdownView(source: t) }
                        case .text(let t)?:
                            ScrollView {
                                Text(t)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundColor(HushTheme.text)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(18)
                            }
                        case .video(let v)?:
                            VideoPreview(source: v).id(item.uuid)
                        case .tooBig?:
                            noPreview(item, "Ce fichier est trop gros pour un aperçu.")
                        case .unavailable?:
                            noPreview(item, "Pas d'aperçu pour ce type de fichier.")
                        }
                    }
                }
                .frame(maxWidth: 980, maxHeight: 760)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .black)))
                .compositingGroup()
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.6), radius: 30, y: 10)
                .padding(40)
                .padding(.leading, direction == .rightToLeft ? beside.right : beside.left)
                .padding(.trailing, direction == .rightToLeft ? beside.left : beside.right)
                .task(id: item.uuid) {
                    content = nil
                    content = await store.previewContent(item)
                }
            }
        }
        .transition(.opacity)
    }

    private func header(_ item: Item) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.file?.name ?? item.title)
                    .font(.system(size: 13, weight: .semibold)).foregroundColor(HushTheme.text).lineLimit(1)
                Text([item.file?.size.humanSize, index.map { tr("\($0 + 1) sur \(files.count)") }].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundColor(HushTheme.secondary)
            }
            Spacer()
            if isMarkdown(item) {
                Picker("", selection: $showSource) {
                    Text("Mise en forme").tag(false)
                    Text("Code").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Le Markdown mis en forme, ou son texte brut")
            }
            Button { step(-1) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(HushButtonStyle()).disabled((index ?? 0) == 0).help("Fichier précédent (←)")
            Button { step(1) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(HushButtonStyle()).disabled((index ?? 0) >= files.count - 1).help("Fichier suivant (→)")
            Button { store.preview(item) } label: { Label("Ouvrir", systemImage: "arrow.up.forward.app") }
                .buttonStyle(HushButtonStyle())
                .help("Ouvre une copie avec son app. La copie est effacée à la fermeture de Hush.")
            Button { store.export(item) } label: { Label("Exporter…", systemImage: "square.and.arrow.down") }
                .buttonStyle(HushButtonStyle())
            Button { close() } label: { Image(systemName: "xmark") }
                .buttonStyle(HushButtonStyle()).help("Fermer (Espace ou Échap)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func isMarkdown(_ item: Item) -> Bool {
        guard let f = item.file else { return false }
        let ext = (f.name as NSString).pathExtension.lowercased()
        return ["md", "markdown", "mdown", "mkd"].contains(ext) || f.mime == "text/markdown"
    }

    private func noPreview(_ item: Item, _ why: LocalizedStringKey) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.fill").font(.system(size: 54, weight: .light)).foregroundColor(HushTheme.secondary)
            Text(why).font(.system(size: 13)).foregroundColor(HushTheme.secondary)
            Button { store.preview(item) } label: { Label("Ouvrir avec son app", systemImage: "arrow.up.forward.app") }
                .buttonStyle(HushButtonStyle(primary: true))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func step(_ d: Int) {
        guard let i = index, files.indices.contains(i + d) else { return }
        current = files[i + d].uuid
        store.selection = current
    }

    private func close() {
        withAnimation(HushMotion.snap) { current = nil }
    }
}

private struct PDFPreview: NSViewRepresentable {
    let document: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.backgroundColor = .black
        v.document = document
        return v
    }

    func updateNSView(_ v: PDFView, context: Context) {
        if v.document !== document { v.document = document }
    }
}

// MARK: - Keys

/// Listens to Space, Escape and the arrows while the Files page shows, like the Finder.
struct PreviewKeys: NSViewRepresentable {
    /// Return true when the key was used.
    let handle: (UInt16) -> Bool

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        context.coordinator.start(handle)
        return v
    }

    func updateNSView(_ v: NSView, context: Context) { context.coordinator.handle = handle }

    static func dismantleNSView(_ v: NSView, coordinator: Coordinator) { coordinator.stop() }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var handle: ((UInt16) -> Bool)?
        private var monitor: Any?

        func start(_ h: @escaping (UInt16) -> Bool) {
            handle = h
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                // leave keys alone while someone types in a field, or with a modifier held
                if e.modifierFlags.intersection([.command, .control, .option]).isEmpty == false { return e }
                if let r = e.window?.firstResponder, r is NSTextView || r is NSTextField { return e }
                if e.window?.attachedSheet != nil { return e }
                return self?.handle?(e.keyCode) == true ? nil : e
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

enum KeyCode {
    static let space: UInt16 = 49
    static let escape: UInt16 = 53
    static let left: UInt16 = 123
    static let right: UInt16 = 124
    static let down: UInt16 = 125
    static let up: UInt16 = 126
}
