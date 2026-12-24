import AppKit
import AVFoundation
import AVKit
import SwiftUI
import UniformTypeIdentifiers

/// A video of the vault, given to the system's player piece by piece as it asks for them: it never sits whole in
/// memory, and nothing decrypted is written to disk.
final class VideoSource: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    typealias Read = @Sendable (_ at: UInt64, _ len: Int) async throws -> Data

    let asset: AVURLAsset
    private let type: String
    private let size: UInt64
    private let read: Read
    /// The vault keeps files in pieces of this size: asking for whole ones opens each only once.
    private static let piece: UInt64 = 1 << 20

    init?(_ f: FileRef, read: @escaping Read) {
        let ext = (f.name as NSString).pathExtension.lowercased()
        // an address of our own, that only this object can answer
        guard let url = URL(string: "hush-video://\(UUID().uuidString)/video") else { return nil }
        type = (UTType(filenameExtension: ext) ?? UTType(mimeType: f.mime) ?? .mpeg4Movie).identifier
        size = f.size
        self.read = read
        asset = AVURLAsset(url: url)
        super.init()
        asset.resourceLoader.setDelegate(self, queue: DispatchQueue(label: "hush.video"))
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource r: AVAssetResourceLoadingRequest) -> Bool {
        if let info = r.contentInformationRequest {
            info.contentType = type
            info.contentLength = Int64(size)
            info.isByteRangeAccessSupported = true
        }
        guard let d = r.dataRequest else {
            r.finishLoading()
            return true
        }
        let from = UInt64(max(0, d.requestedOffset))
        let end = d.requestsAllDataToEndOfResource ? size : min(size, from + UInt64(max(0, d.requestedLength)))
        let request = Request(r: r, d: d)
        Task.detached(priority: .userInitiated) { [read] in
            var at = from
            do {
                // the player lets go of a request once it has enough ahead
                while at < end, !request.r.isCancelled {
                    let stop = min(end, (at / Self.piece + 1) * Self.piece)
                    let data = try await read(at, Int(stop - at))
                    guard !data.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                    request.d.respond(with: data)
                    at += UInt64(data.count)
                }
                if !request.r.isCancelled { request.r.finishLoading() }
            } catch {
                if !request.r.isCancelled { request.r.finishLoading(with: error) }
            }
        }
        return true
    }

    private struct Request: @unchecked Sendable {
        let r: AVAssetResourceLoadingRequest
        let d: AVAssetResourceLoadingDataRequest
    }

    /// A picture from near the beginning, where it is seldom black, and how long the video lasts.
    func still(at side: CGFloat) async -> (picture: NSImage, seconds: Double)? {
        guard let length = try? await asset.load(.duration).seconds, length.isFinite, length > 0 else { return nil }
        let maker = AVAssetImageGenerator(asset: asset)
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: side, height: side)
        let when = CMTime(seconds: min(1, length / 10), preferredTimescale: 600)
        guard let made = try? await maker.image(at: when).image else { return nil }
        return (NSImage(cgImage: made, size: NSSize(width: made.width, height: made.height)), length)
    }
}

extension VaultStore {
    /// The video of a file item, read from the open vault only as it is needed.
    func videoSource(_ item: Item) -> VideoSource? {
        struct Out: Decodable, Sendable { let data: String }
        guard let h = handle, let inv = current?.tree.uuid, let f = item.file else { return nil }
        let u = item.uuid
        return VideoSource(f) { at, len in
            let out: Out = try await h.getInBackground("read_part", ["inv": inv, "item": u, "at": at, "len": len])
            return Data(base64Encoded: out.data) ?? Data()
        }
    }
}

/// The system's player, with its own controls.
struct VideoPreview: NSViewRepresentable {
    let source: VideoSource

    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        let p = AVPlayer(playerItem: AVPlayerItem(asset: source.asset))
        // what is watched here is nobody else's business: neither Control Center nor another screen
        p.allowsExternalPlayback = false
        v.updatesNowPlayingInfoCenter = false
        v.allowsPictureInPicturePlayback = false
        v.controlsStyle = .inline
        v.player = p
        context.coordinator.source = source
        p.play()
        return v
    }

    func updateNSView(_ v: AVPlayerView, context: Context) {}

    static func dismantleNSView(_ v: AVPlayerView, coordinator: Coordinator) {
        v.player?.pause()
        v.player = nil
        coordinator.source = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// The player only knows the video from afar: someone has to keep it.
    final class Coordinator { var source: VideoSource? }
}
