import AppKit
import AVFoundation
import Foundation
import ImageIO

/// Converts still images / freeze frames into silent MOV clips for the timeline.
enum StillMediaFactory {
    static func movieURL(
        fromImageURL imageURL: URL,
        size: CGSize,
        duration: TimeInterval,
        into folder: URL
    ) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let image = loadCGImage(imageURL) else {
            throw NSError(domain: "StillMediaFactory", code: 1, userInfo: [
                NSLocalizedDescriptionKey: L10n.t("Could not read image.", es: "No se pudo leer la imagen.")
            ])
        }
        let stamp = Int(Date().timeIntervalSince1970)
        let output = folder.appendingPathComponent("Still-\(stamp).mov")
        if FileManager.default.fileExists(atPath: output.path) {
            try FileManager.default.removeItem(at: output)
        }
        try TitleCardGenerator.writeSilentVideo(image: image, size: evenSize(size), duration: duration, to: output)
        return output
    }

    static func freezeFrame(
        from videoURL: URL,
        at seconds: TimeInterval,
        size: CGSize,
        duration: TimeInterval,
        into folder: URL
    ) async throws -> URL {
        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 60_000)
        let cg = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<CGImage, Error>) in
            generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { _, image, _, result, error in
                if let image, result == .succeeded {
                    cont.resume(returning: image)
                } else {
                    cont.resume(throwing: error ?? NSError(domain: "StillMediaFactory", code: 2))
                }
            }
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let output = folder.appendingPathComponent("Freeze-\(stamp).mov")
        try TitleCardGenerator.writeSilentVideo(image: cg, size: evenSize(size), duration: duration, to: output)
        return output
    }

    private static func loadCGImage(_ url: URL) -> CGImage? {
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            return image
        }
        return NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private static func evenSize(_ size: CGSize) -> CGSize {
        CGSize(
            width: max(floor(size.width / 2) * 2, 2),
            height: max(floor(size.height / 2) * 2, 2)
        )
    }
}
