import AppKit
import AudioToolbox
import AVFoundation
import ImageIO
import PDFKit
import SwiftUI

// What a stored file looks like on a card: its picture, its first page, its first lines, its sound,
// or the icon and colour of its type. Read into memory only.

/// The family of a file: an icon and a colour for each.
enum FileLook {
    case image, pdf, table, text, audio, video, archive, other

    init(_ f: FileRef) {
        let ext = (f.name as NSString).pathExtension.lowercased()
        switch ext {
        case "csv", "tsv", "xls", "xlsx", "ods", "numbers": self = .table
        case "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst", "dmg": self = .archive
        case "mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac", "ogg", "opus", "amr": self = .audio
        case "mp4", "mov", "m4v", "avi", "mkv", "webm", "3gp": self = .video
        case "doc", "docx", "odt", "rtf", "pages": self = .text
        default:
            switch PreviewKind(f) {
            case .image: self = .image
            case .pdf: self = .pdf
            case .text: self = .text
            case .video: self = .video
            case .none: self = f.mime.hasPrefix("audio/") ? .audio : f.mime.hasPrefix("video/") ? .video : .other
            }
        }
    }

    var symbol: String {
        switch self {
        case .image: "photo"
        case .pdf: "doc.richtext"
        case .table: "tablecells"
        case .text: "doc.text"
        case .audio: "waveform"
        case .video: "film"
        case .archive: "archivebox"
        case .other: "doc"
        }
    }

    var color: Color {
        switch self {
        case .image: Color(hex: "#A78BFA")
        case .pdf: Color(hex: "#FF6B6B")
        case .table: Color(hex: "#34D399")
        case .text: Color(hex: "#F5B544")
        case .audio: Color(hex: "#4CC3A5")
        case .video: Color(hex: "#F472B6")
        case .archive: Color(hex: "#D6A371")
        case .other: Color(hex: "#9AA1AC")
        }
    }
}

/// What was made out of a file to show it small.
struct FileFace {
    var picture: NSImage?
    var lines: String?
    /// The loudness along a sound, 0 to 1.
    var wave: [Float]?
    /// Its pages, or how long it lasts.
    var note: String?
}

extension VaultStore {
    /// The small look of a file, made once and kept while the vault is open.
    func fileFace(_ item: Item) async -> FileFace {
        guard let f = item.file else { return FileFace() }
        if let known = PreviewCache.shared.face(f.sha256) { return known }
        let kind = PreviewKind(f), sound = FileLook(f) == .audio
        if kind == .video {
            guard let v = videoSource(item), let still = await v.still(at: 640) else { return FileFace() }
            let made = FileFace(picture: still.picture, note: Self.time(still.seconds))
            if handle != nil { PreviewCache.shared.store(f.sha256, made) }
            return made
        }
        guard kind != .none || sound, let data = await fileData(item, max: kind == .text ? 2 << 20 : 40 << 20) else { return FileFace() }
        let made = await Task.detached(priority: .utility) { () -> FileFace in
            if sound {
                guard let w = SoundWave.read(data, bars: 48) else { return FileFace() }
                return FileFace(wave: w.bars, note: Self.time(w.seconds))
            }
            switch kind {
            case .image:
                return FileFace(picture: Self.shrunk(data, to: 640))
            case .pdf:
                guard let doc = PDFDocument(data: data), let page = doc.page(at: 0) else { return FileFace() }
                return FileFace(picture: page.thumbnail(of: NSSize(width: 480, height: 640), for: .cropBox), note: tr("\(doc.pageCount) pages"))
            case .text:
                let head = String(decoding: data.prefix(1200), as: UTF8.self)
                return FileFace(lines: head.split(whereSeparator: \.isNewline).prefix(14).joined(separator: "\n"))
            case .video, .none:
                return FileFace()
            }
        }.value
        // the vault may have been closed meanwhile
        if handle != nil { PreviewCache.shared.store(f.sha256, made) }
        return made
    }

    nonisolated private static func time(_ seconds: Double) -> String {
        let s = Int(seconds.rounded(.up))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// A small copy of an image, the right way up, without keeping the full one in memory.
    nonisolated private static func shrunk(_ data: Data, to side: Int) -> NSImage? {
        let how: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                    kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side]
        if let src = CGImageSourceCreateWithData(data as CFData, nil), let small = CGImageSourceCreateThumbnailAtIndex(src, 0, how as CFDictionary) {
            return NSImage(cgImage: small, size: NSSize(width: small.width, height: small.height))
        }
        // a drawing such as SVG
        return NSImage(data: data)
    }
}

/// Reads a sound from memory: nothing is written to disk.
enum SoundWave {
    private final class Bytes { let data: Data; init(_ d: Data) { data = d } }

    static func read(_ data: Data, bars: Int) -> (bars: [Float], seconds: Double)? {
        let bytes = Bytes(data)
        return withExtendedLifetime(bytes) { () -> (bars: [Float], seconds: Double)? in
            var file: AudioFileID?
            let read: AudioFile_ReadProc = { ref, at, want, into, got in
                let d = Unmanaged<Bytes>.fromOpaque(ref).takeUnretainedValue().data
                let n = max(0, min(Int(want), d.count - Int(at)))
                got.pointee = UInt32(n)
                if n > 0, at >= 0 {
                    d.copyBytes(to: into.assumingMemoryBound(to: UInt8.self), from: d.startIndex + Int(at) ..< d.startIndex + Int(at) + n)
                }
                return noErr
            }
            let size: AudioFile_GetSizeProc = { Int64(Unmanaged<Bytes>.fromOpaque($0).takeUnretainedValue().data.count) }
            guard AudioFileOpenWithCallbacks(Unmanaged.passUnretained(bytes).toOpaque(), read, nil, size, nil, 0, &file) == noErr, let file else { return nil }
            defer { AudioFileClose(file) }
            var ext: ExtAudioFileRef?
            guard ExtAudioFileWrapAudioFileID(file, false, &ext) == noErr, let ext else { return nil }
            defer { ExtAudioFileDispose(ext) }

            var own = AudioStreamBasicDescription(), len = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            guard ExtAudioFileGetProperty(ext, kExtAudioFileProperty_FileDataFormat, &len, &own) == noErr, own.mSampleRate > 0 else { return nil }
            var frames: Int64 = 0
            len = UInt32(MemoryLayout<Int64>.size)
            guard ExtAudioFileGetProperty(ext, kExtAudioFileProperty_FileLengthFrames, &len, &frames) == noErr, frames > 0 else { return nil }
            var plain = AudioStreamBasicDescription(mSampleRate: own.mSampleRate, mFormatID: kAudioFormatLinearPCM,
                                                    mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 4,
                                                    mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
            guard ExtAudioFileSetProperty(ext, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &plain) == noErr else { return nil }

            // a short listen at each bar is enough, however long the sound
            var out = [Float](repeating: 0, count: bars)
            var buffer = [Float](repeating: 0, count: 2048)
            for i in 0..<bars {
                guard ExtAudioFileSeek(ext, frames * Int64(i) / Int64(bars)) == noErr else { return nil }
                var n = UInt32(min(Int64(buffer.count), max(1, frames / Int64(bars))))
                let ok = buffer.withUnsafeMutableBytes { raw -> OSStatus in
                    var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: n * 4, mData: raw.baseAddress))
                    return ExtAudioFileRead(ext, &n, &list)
                }
                guard ok == noErr else { return nil }
                if n > 0 { out[i] = (buffer.prefix(Int(n)).reduce(0) { $0 + $1 * $1 } / Float(n)).squareRoot() }
            }
            let top = max(out.max() ?? 0, 0.0001)
            return (out.map { ($0 / top).squareRoot() }, Double(frames) / own.mSampleRate)
        }
    }
}

/// The picture part of a file's or a folder's card.
struct FilePicture: View {
    @EnvironmentObject var store: VaultStore
    let item: Item
    let face: FileFace?
    /// Opens the large preview, for a video.
    var play: (() -> Void)?

    var body: some View {
        let covered = item.file != nil && store.isCovered(item.uuid)
        ZStack {
            // opaque, so that nothing sharp shows at the edges
            picture.blur(radius: covered ? 24 : 0, opaque: covered).accessibilityHidden(covered)
            if covered {
                SpoilerCover { withAnimation(HushMotion.snap) { _ = store.revealed.insert(item.uuid) } }
            } else if let play, face?.picture != nil, item.file.map(PreviewKind.init) == .video {
                PlayButton(action: play)
            }
        }
        .clipped()
    }

    private var picture: some View {
        let tint = item.tint
        return GeometryReader { g in
            ZStack {
                Rectangle().fill(tint.opacity(0.09))
                if let p = face?.picture, item.file.map(PreviewKind.init) == .pdf {
                    // the top of the first page, like a sheet standing in the card
                    Image(nsImage: p)
                        .resizable().aspectRatio(contentMode: .fit)
                        .frame(width: g.size.width * 0.58)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        .frame(width: g.size.width, height: g.size.height, alignment: .top)
                        .offset(y: min(10, g.size.height * 0.1))
                } else if let p = face?.picture {
                    Image(nsImage: p)
                        .resizable().aspectRatio(contentMode: .fill)
                        .frame(width: g.size.width, height: g.size.height)
                } else if let t = face?.lines, !t.isEmpty, g.size.height > 50 {
                    Text(verbatim: t)
                        .font(.system(size: 8.5, design: .monospaced))
                        .foregroundColor(HushTheme.body)
                        .lineSpacing(2)
                        .padding(10)
                        .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                } else if let w = face?.wave {
                    wave(w, in: g.size, tint)
                } else {
                    Image(systemName: item.symbol)
                        .font(.system(size: max(14, min(38, g.size.height * 0.4)), weight: .medium))
                        .foregroundColor(tint)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
    }

    private func wave(_ w: [Float], in size: CGSize, _ tint: Color) -> some View {
        Canvas { ctx, s in
            let n = max(6, min(w.count, Int(s.width / 5)))
            let step = (s.width - 20) / CGFloat(n)
            for i in 0..<n {
                let h = max(2.5, CGFloat(w[i * w.count / n]) * s.height * 0.66)
                let bar = CGRect(x: 10 + step * CGFloat(i) + step * 0.2, y: (s.height - h) / 2, width: step * 0.6, height: h)
                ctx.fill(Path(roundedRect: bar, cornerRadius: step * 0.3), with: .color(tint))
            }
        }
    }
}

/// Over a blurred picture: what it is, and a click to see it.
struct SpoilerCover: View {
    let reveal: () -> Void
    @State private var hover = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
            Button(action: reveal) {
                HStack(spacing: 5) {
                    Image(systemName: hover ? "eye" : "eye.slash").font(.system(size: 10, weight: .semibold)).frame(width: 14)
                    Text(verbatim: tr("Spoiler")).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                }
                .foregroundColor(HushTheme.text)
                .padding(.horizontal, 10).frame(height: 25)
                .background(Capsule().fill(Color.black.opacity(hover ? 0.85 : 0.65)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .pointerStyle(.link)
            .onHover { hover = $0 }
            .help(tr("Clique pour voir"))
        }
    }
}

private struct PlayButton: View {
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "play.fill").font(.system(size: 13)).foregroundColor(.white).offset(x: 1)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.black.opacity(hover ? 0.8 : 0.55)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.75))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { hover = $0 }
        .help(tr("Lire la vidéo"))
        .accessibilityLabel(tr("Lire la vidéo"))
    }
}

/// The face of a file, read as soon as it shows.
struct FileFaceReader<Content: View>: View {
    @EnvironmentObject var store: VaultStore
    let item: Item
    @ViewBuilder let content: (FileFace?) -> Content
    @State private var face: FileFace?

    var body: some View {
        content(face)
            .task(id: item.file?.sha256) { face = await store.fileFace(item) }
    }
}
