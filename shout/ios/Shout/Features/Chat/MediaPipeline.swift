import AVFoundation
import CoreTransferable
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A photo or video picked from the library, ready to upload.
struct PickedMedia {
    var source: UploadSource
    var mime: String
    var type: String
    var width: Double?
    var height: Double?
    var durationMs: Double?
}

/// A movie file handed over by the Photos picker (copied out of the picker's sandbox).
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent("pick-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: destination)
            return PickedMovie(url: destination)
        }
    }
}

enum MediaPipelineError: LocalizedError {
    case unreadable
    case tooBig(Int)

    var errorDescription: String? {
        switch self {
        case .unreadable: return "Couldn't read that photo or video."
        case .tooBig(let bytes): return "That's \(Formatting.byteCount(bytes)) — the limit is 100 MB."
        }
    }
}

/// PhotosPicker item → (JPEG | GIF | MP4) → `POST /api/media` → `Media`.
enum MediaPipeline {
    static let maxBytes = 100 * 1024 * 1024

    static func load(_ item: PhotosPickerItem) async throws -> PickedMedia {
        let types = item.supportedContentTypes
        if types.contains(where: { $0.conforms(to: .movie) || $0.conforms(to: .video) }) {
            guard let movie = try await item.loadTransferable(type: PickedMovie.self) else { throw MediaPipelineError.unreadable }
            return try await prepareVideo(movie.url)
        }
        guard let data = try await item.loadTransferable(type: Data.self) else { throw MediaPipelineError.unreadable }
        // Keep GIFs as GIFs so they stay animated.
        if types.contains(where: { $0.conforms(to: .gif) }), let image = UIImage(data: data) {
            return PickedMedia(source: .data(data), mime: "image/gif", type: "image",
                               width: Double(image.size.width * image.scale), height: Double(image.size.height * image.scale))
        }
        return try prepareImage(data)
    }

    /// Downscale to 2048 px on the long edge and re-encode as JPEG (HEIC → JPEG for the web).
    static func prepareImage(_ data: Data) throws -> PickedMedia {
        guard let image = UIImage(data: data) else { throw MediaPipelineError.unreadable }
        let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let longest = max(pixelSize.width, pixelSize.height)
        let factor = longest > 2048 ? 2048 / longest : 1
        let target = CGSize(width: (pixelSize.width * factor).rounded(), height: (pixelSize.height * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let jpeg = rendered.jpegData(compressionQuality: 0.82) else { throw MediaPipelineError.unreadable }
        return PickedMedia(source: .data(jpeg), mime: "image/jpeg", type: "image", width: Double(target.width), height: Double(target.height))
    }

    /// Re-encode to H.264 MP4 at up to 720p so it plays everywhere and fits the limit.
    static func prepareVideo(_ url: URL) async throws -> PickedMedia {
        let asset = AVURLAsset(url: url)
        var output = url
        var mime = url.pathExtension.lowercased() == "mp4" ? "video/mp4" : "video/quicktime"
        if let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1280x720) {
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent("upload-\(UUID().uuidString).mp4")
            session.outputURL = destination
            session.outputFileType = .mp4
            session.shouldOptimizeForNetworkUse = true
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                session.exportAsynchronously { continuation.resume() }
            }
            if session.status == .completed {
                output = destination
                mime = "video/mp4"
            }
        }
        var width: Double?
        var height: Double?
        let outputAsset = AVURLAsset(url: output)
        if let track = try? await outputAsset.loadTracks(withMediaType: .video).first,
           let loaded = try? await track.load(.naturalSize, .preferredTransform) {
            let rect = CGRect(origin: .zero, size: loaded.0).applying(loaded.1)
            width = Double(abs(rect.width))
            height = Double(abs(rect.height))
        }
        let duration = (try? await outputAsset.load(.duration)).map { CMTimeGetSeconds($0) * 1000 }
        let source = UploadSource.file(output)
        if source.byteCount > maxBytes { throw MediaPipelineError.tooBig(source.byteCount) }
        return PickedMedia(source: source, mime: mime, type: "video", width: width, height: height,
                           durationMs: duration.flatMap { $0.isFinite ? $0.rounded() : nil })
    }

    static func upload(_ picked: PickedMedia, groupId: String, api: APIClient,
                       progress: (@MainActor @Sendable (Double) -> Void)? = nil) async throws -> Media {
        let size = picked.source.byteCount
        if size > maxBytes { throw MediaPipelineError.tooBig(size) }
        let uploaded = try await api.upload(groupId: groupId, source: picked.source, mime: picked.mime, progress: progress)
        if case .file(let url) = picked.source { try? FileManager.default.removeItem(at: url) }
        return Media(url: uploaded.url, type: uploaded.type, mime: uploaded.mime, size: uploaded.size == 0 ? size : uploaded.size,
                     width: picked.width, height: picked.height, durationMs: picked.durationMs)
    }
}
