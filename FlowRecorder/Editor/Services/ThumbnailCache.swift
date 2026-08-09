import AppKit
import AVFoundation
import Foundation
import SwiftUI

/// Disk-backed video thumbnails for library / media bin.
@MainActor
enum ThumbnailCache {
    private static var memory: [String: NSImage] = [:]

    private static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("FlowRecorder/Thumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func image(for url: URL, maxPixelSize: CGFloat = 480) -> NSImage? {
        let key = cacheKey(for: url)
        if let cached = memory[key] { return cached }
        let diskURL = directory.appendingPathComponent(key).appendingPathExtension("jpg")
        if let data = try? Data(contentsOf: diskURL), let image = NSImage(data: data) {
            memory[key] = image
            return image
        }
        return nil
    }

    static func load(for url: URL, maxPixelSize: CGFloat = 480) async -> NSImage? {
        if let existing = image(for: url, maxPixelSize: maxPixelSize) { return existing }
        let key = cacheKey(for: url)
        let diskURL = directory.appendingPathComponent(key).appendingPathExtension("jpg")

        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        let time = CMTime(seconds: 0.35, preferredTimescale: 600)

        do {
            let cg = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<CGImage, Error>) in
                generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { _, image, _, result, error in
                    if let image, result == .succeeded {
                        cont.resume(returning: image)
                    } else {
                        cont.resume(throwing: error ?? NSError(domain: "ThumbnailCache", code: -1))
                    }
                }
            }
            let ns = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            if let tiff = ns.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82]) {
                try? jpg.write(to: diskURL)
            }
            memory[key] = ns
            return ns
        } catch {
            return nil
        }
    }

    private static func cacheKey(for url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let stamp = Int((values?.contentModificationDate?.timeIntervalSince1970 ?? 0).rounded())
        let size = values?.fileSize ?? 0
        let raw = "\(url.path)|\(stamp)|\(size)"
        var hasher = Hasher()
        hasher.combine(raw)
        return String(format: "%016x", UInt64(bitPattern: Int64(hasher.finalize())))
    }
}

/// SwiftUI helper that loads a thumbnail asynchronously.
struct ThumbnailView: View {
    let url: URL
    var maxPixelSize: CGFloat = 480
    var placeholderSystemImage: String = "video.fill"

    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: placeholderSystemImage)
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(AppTheme.onSurface.opacity(0.22))
            }
        }
        .task(id: url.path) {
            image = await ThumbnailCache.load(for: url, maxPixelSize: maxPixelSize)
        }
    }
}
