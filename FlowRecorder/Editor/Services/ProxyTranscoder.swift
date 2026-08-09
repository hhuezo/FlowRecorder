import AVFoundation
import Foundation

enum ProxyTranscoder {
    static func proxyURL(for mediaURL: URL, nextTo projectURL: URL) -> URL {
        let dir = projectURL.deletingLastPathComponent().appendingPathComponent("Proxies", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(mediaURL.deletingPathExtension().lastPathComponent + "-proxy.mov")
    }

    static func ensureProxy(for mediaURL: URL, projectURL: URL) async throws -> URL {
        let out = proxyURL(for: mediaURL, nextTo: projectURL)
        if FileManager.default.fileExists(atPath: out.path) { return out }
        let asset = AVURLAsset(url: mediaURL)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset960x540)
                ?? AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1280x720)
        else {
            throw NSError(domain: "ProxyTranscoder", code: 1)
        }
        session.outputURL = out
        session.outputFileType = .mov
        session.shouldOptimizeForNetworkUse = true
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { cont.resume() }
        }
        guard session.status == .completed else {
            throw session.error ?? NSError(domain: "ProxyTranscoder", code: 2)
        }
        return out
    }
}
