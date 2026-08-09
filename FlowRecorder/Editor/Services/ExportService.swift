import AVFoundation
import Foundation

enum ExportServiceError: LocalizedError {
    case cancelled
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .cancelled:
            return L10n.t("Export cancelled.", es: "Exportación cancelada.")
        case .failed(let message):
            return L10n.tf("Export failed: %@", es: "Falló la exportación: %@", message)
        }
    }
}

@MainActor
enum ExportService {
    /// Dedicated folder under the user output directory so exports stay separate from recordings.
    static func exportsDirectory(under outputFolder: URL) -> URL {
        outputFolder.appendingPathComponent("Exports", isDirectory: true)
    }

    static func ensureExportsDirectory(under outputFolder: URL) throws -> URL {
        let dir = exportsDirectory(under: outputFolder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func exportURL(for project: EditorProject, folder: URL) throws -> URL {
        let dir = try ensureExportsDirectory(under: folder)
        let stamp = DateFormatter.exportStamp.string(from: Date())
        let name = "\(project.name)-Edit-\(stamp).\(project.exportSettings.container.pathExtension)"
        return dir.appendingPathComponent(name)
    }

    static func export(
        project: EditorProject,
        cursorEvents: [CursorEvent],
        to outputURL: URL,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> URL {
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        let built = try CompositionBuilder.build(
            project: project,
            cursorEvents: cursorEvents,
            applyZoomInComposition: true,
            includeOverlayLayers: true
        )

        let presets = preferredPresets(
            for: project.exportSettings.quality,
            asset: built.composition,
            hasVideoComposition: built.videoComposition != nil,
            renderSize: built.renderSize
        )
        var lastError: String?
        for preset in presets {
            do {
                let exported = try await exportSession(
                    asset: built.composition,
                    videoComposition: built.videoComposition,
                    audioMix: built.audioMix,
                    duration: built.duration,
                    container: project.exportSettings.container,
                    presetName: preset,
                    outputURL: outputURL,
                    progress: progress
                )
                if project.exportSettings.writeSRT, !project.captions.isEmpty {
                    try writeSRT(project.captions, nextTo: exported)
                }
                return exported
            } catch let error as ExportServiceError {
                if case .cancelled = error { throw error }
                lastError = error.localizedDescription
            } catch {
                lastError = describeError(Optional.some(error))
            }
        }

        throw ExportServiceError.failed(
            lastError ?? L10n.t("Could not create export session.", es: "No se pudo crear la sesión de exportación.")
        )
    }

    /// Writes a sidecar `.srt` next to the exported video (same basename).
    private static func writeSRT(_ captions: [CaptionCue], nextTo videoURL: URL) throws {
        let srtURL = videoURL.deletingPathExtension().appendingPathExtension("srt")
        let sorted = captions.sorted { $0.start < $1.start }
        var lines: [String] = []
        for (index, cue) in sorted.enumerated() {
            let end = max(cue.end, cue.start + 0.05)
            lines.append("\(index + 1)")
            lines.append("\(srtTimestamp(cue.start)) --> \(srtTimestamp(end))")
            lines.append(cue.text.replacingOccurrences(of: "\r\n", with: "\n"))
            lines.append("")
        }
        let body = lines.joined(separator: "\n")
        if FileManager.default.fileExists(atPath: srtURL.path) {
            try FileManager.default.removeItem(at: srtURL)
        }
        try body.write(to: srtURL, atomically: true, encoding: .utf8)
    }

    private static func srtTimestamp(_ seconds: TimeInterval) -> String {
        let totalMs = max(0, Int((seconds * 1000).rounded()))
        let ms = totalMs % 1000
        let totalSec = totalMs / 1000
        let s = totalSec % 60
        let totalMin = totalSec / 60
        let m = totalMin % 60
        let h = totalMin / 60
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
    }

    private static func preferredPresets(
        for quality: ExportQuality,
        asset: AVAsset,
        hasVideoComposition: Bool,
        renderSize: CGSize
    ) -> [String] {
        let compatible = Set(AVAssetExportSession.exportPresets(compatibleWith: asset))
        // Size presets are far more reliable with AVVideoComposition than HighestQuality.
        var preferred: [String]
        switch quality {
        case .high:
            preferred = [
                AVAssetExportPreset1920x1080,
                AVAssetExportPreset3840x2160,
                AVAssetExportPresetHighestQuality,
                AVAssetExportPreset1280x720,
                AVAssetExportPresetMediumQuality
            ]
        case .medium:
            preferred = [
                AVAssetExportPreset1920x1080,
                AVAssetExportPreset1280x720,
                AVAssetExportPresetHighestQuality,
                AVAssetExportPresetMediumQuality
            ]
        case .low:
            preferred = [
                AVAssetExportPreset1280x720,
                AVAssetExportPreset640x480,
                AVAssetExportPresetMediumQuality,
                AVAssetExportPresetLowQuality,
                AVAssetExportPreset1920x1080
            ]
        }

        if renderSize.width > 1920 || renderSize.height > 1080 {
            preferred.insert(AVAssetExportPreset3840x2160, at: 0)
        }

        if hasVideoComposition {
            // HighestQuality often yields -11841 with composed timelines; try it last.
            preferred.removeAll { $0 == AVAssetExportPresetHighestQuality }
            preferred.append(AVAssetExportPresetHighestQuality)
        }

        let filtered = preferred.filter { compatible.contains($0) }
        if !filtered.isEmpty { return Array(NSOrderedSet(array: filtered)) as? [String] ?? filtered }

        // Fallback: any compatible preset except passthrough (composition requires re-encode).
        return compatible
            .filter { $0 != AVAssetExportPresetPassthrough }
            .sorted()
    }

    private static func exportSession(
        asset: AVAsset,
        videoComposition: AVVideoComposition?,
        audioMix: AVAudioMix?,
        duration: CMTime,
        container: ExportContainer,
        presetName: String,
        outputURL: URL,
        progress: (@Sendable (Double) -> Void)?
    ) async throws -> URL {
        guard let session = AVAssetExportSession(asset: asset, presetName: presetName) else {
            throw ExportServiceError.failed(
                L10n.t("Could not create export session.", es: "No se pudo crear la sesión de exportación.")
            )
        }

        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        let fileType: AVFileType = container == .mp4 ? .mp4 : .mov
        guard session.supportedFileTypes.contains(fileType) else {
            throw ExportServiceError.failed(
                L10n.tf("Preset does not support %@.", es: "El preset no admite %@.", container.label)
            )
        }

        session.outputURL = outputURL
        session.outputFileType = fileType
        session.videoComposition = videoComposition
        session.audioMix = audioMix
        // Network optimization + custom / CA compositions is a frequent -11841 trigger.
        session.shouldOptimizeForNetworkUse = videoComposition == nil
        if duration.isValid, duration.isNumeric, duration.seconds > 0 {
            session.timeRange = CMTimeRange(start: .zero, duration: duration)
        }

        let progressTask = Task {
            while !Task.isCancelled {
                progress?(Double(session.progress))
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
        }
        defer { progressTask.cancel() }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously {
                continuation.resume()
            }
        }

        switch session.status {
        case .completed:
            progress?(1)
            return outputURL
        case .cancelled:
            throw ExportServiceError.cancelled
        default:
            throw ExportServiceError.failed(describeError(session.error) ?? "export")
        }
    }

    private static func describeError(_ error: Error?) -> String? {
        guard let error else { return nil }
        let ns = error as NSError
        if let reason = ns.localizedFailureReason, !reason.isEmpty {
            return "\(ns.localizedDescription) — \(reason)"
        }
        return ns.localizedDescription
    }
}

private extension DateFormatter {
    static let exportStamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()
}
