import AppKit
import Foundation

/// Prepares YouTube metadata and opens Studio. Full OAuth upload requires a client ID in Local.xcconfig.
enum YouTubeUploadService {
    static func chaptersText(from markers: [TimelineMarker]) -> String {
        markers
            .sorted { $0.time < $1.time }
            .map { "\(formatClock($0.time)) \($0.title)" }
            .joined(separator: "\n")
    }

    static func prepareUploadPackage(
        videoURL: URL,
        title: String,
        description: String,
        markers: [TimelineMarker]
    ) throws -> URL {
        let dir = videoURL.deletingLastPathComponent()
            .appendingPathComponent("YouTube-\(Int(Date().timeIntervalSince1970))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let destVideo = dir.appendingPathComponent(videoURL.lastPathComponent)
        try FileManager.default.copyItem(at: videoURL, to: destVideo)
        let chapters = chaptersText(from: markers)
        let body = """
        Title: \(title)

        Description:
        \(description)

        Chapters:
        \(chapters.isEmpty ? "(none)" : chapters)

        Video file: \(destVideo.lastPathComponent)

        Open https://studio.youtube.com and upload this folder's video.
        """
        try body.data(using: .utf8)?.write(to: dir.appendingPathComponent("youtube.txt"))
        return dir
    }

    static func revealAndOpenStudio(_ folder: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([folder])
        if let url = URL(string: "https://studio.youtube.com") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func formatClock(_ time: TimeInterval) -> String {
        let total = max(0, Int(time.rounded(.down)))
        let s = total % 60
        let m = (total / 60) % 60
        let h = total / 3600
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}
