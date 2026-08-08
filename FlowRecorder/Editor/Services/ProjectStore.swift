import AVFoundation
import Foundation

enum ProjectStoreError: LocalizedError {
    case mediaMissing
    case invalidProject
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .mediaMissing:
            return L10n.t("The recording file was not found.", es: "No se encontró el archivo de grabación.")
        case .invalidProject:
            return L10n.t("The project file is invalid.", es: "El archivo de proyecto no es válido.")
        case .writeFailed(let message):
            return L10n.tf("Could not save the project: %@", es: "No se pudo guardar el proyecto: %@", message)
        }
    }
}

enum ProjectStore {
    static let projectExtension = "flowproj"

    static func projectsDirectory(under outputFolder: URL) -> URL {
        outputFolder.appendingPathComponent("Projects", isDirectory: true)
    }

    static func ensureProjectsDirectory(under outputFolder: URL) throws -> URL {
        let dir = projectsDirectory(under: outputFolder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func projectURL(for mediaURL: URL, under outputFolder: URL) throws -> URL {
        let dir = try ensureProjectsDirectory(under: outputFolder)
        let base = mediaURL.deletingPathExtension().lastPathComponent
        return dir.appendingPathComponent("\(base).\(projectExtension)")
    }

    /// Folder next to the `.flowproj` where imported media is copied (sandbox-safe).
    static func mediaDirectory(forProjectAt projectURL: URL) -> URL {
        let base = projectURL.deletingPathExtension().lastPathComponent
        return projectURL.deletingLastPathComponent().appendingPathComponent("\(base).media", isDirectory: true)
    }

    /// Copies a user-selected file into the project media folder and returns the local URL.
    static func importMediaFile(_ sourceURL: URL, intoProjectAt projectURL: URL) throws -> URL {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if scoped { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let dir = mediaDirectory(forProjectAt: projectURL)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let ext = sourceURL.pathExtension
        let stem = sourceURL.deletingPathExtension().lastPathComponent
        var dest = dir.appendingPathComponent(sourceURL.lastPathComponent)
        var suffix = 1
        while FileManager.default.fileExists(atPath: dest.path) {
            let name = ext.isEmpty ? "\(stem)-\(suffix)" : "\(stem)-\(suffix).\(ext)"
            dest = dir.appendingPathComponent(name)
            suffix += 1
        }
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        return dest
    }

    static func cursorLogURL(for mediaURL: URL) -> URL {
        mediaURL.deletingPathExtension().appendingPathExtension("cursor.jsonl")
    }

    static func createProject(from mediaURL: URL, outputFolder: URL) async throws -> (project: EditorProject, url: URL) {
        guard FileManager.default.fileExists(atPath: mediaURL.path) else {
            throw ProjectStoreError.mediaMissing
        }

        let asset = AVURLAsset(url: mediaURL)
        let duration = try await asset.load(.duration).seconds
        let tracks = try await asset.loadTracks(withMediaType: .video)
        var size = CGSize(width: 1920, height: 1080)
        var fps = 30.0
        if let track = tracks.first {
            let natural = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let rendered = natural.applying(transform)
            size = CGSize(width: abs(rendered.width), height: abs(rendered.height))
            let nominal = try await track.load(.nominalFrameRate)
            if nominal > 0 { fps = Double(nominal) }
        }

        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let cursorURL = cursorLogURL(for: mediaURL)
        let cursorPath = FileManager.default.fileExists(atPath: cursorURL.path) ? cursorURL : nil

        var project = EditorProject.make(
            from: mediaURL,
            duration: duration,
            size: size,
            frameRate: fps,
            cursorLogURL: cursorPath,
            audioTrackCount: audioTracks.count
        )

        let url = try projectURL(for: mediaURL, under: outputFolder)
        if FileManager.default.fileExists(atPath: url.path),
           let existing = try? load(from: url),
           existing.mediaPath == mediaURL.path || FileManager.default.fileExists(atPath: existing.mediaPath) {
            return (existing, url)
        }

        project.modifiedAt = Date()
        try save(project, to: url)
        return (project, url)
    }

    static func save(_ project: EditorProject, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(project)
            try data.write(to: url, options: .atomic)
        } catch {
            throw ProjectStoreError.writeFailed(error.localizedDescription)
        }
    }

    static func load(from url: URL) throws -> EditorProject {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            var project = try decoder.decode(EditorProject.self, from: data)
            // Relocate missing paths individually (projects may reference multiple media files).
            let moviesRoot = url.deletingLastPathComponent().deletingLastPathComponent()
            func relocateIfNeeded(_ path: String) -> String {
                if FileManager.default.fileExists(atPath: path) { return path }
                let sibling = moviesRoot.appendingPathComponent(URL(fileURLWithPath: path).lastPathComponent)
                return FileManager.default.fileExists(atPath: sibling.path) ? sibling.path : path
            }
            let oldPrimary = project.mediaPath
            project.mediaPath = relocateIfNeeded(project.mediaPath)
            for t in project.tracks.indices {
                for c in project.tracks[t].clips.indices {
                    let clipPath = project.tracks[t].clips[c].mediaPath
                    // Only rewrite clips that pointed at the old primary when primary moved.
                    if clipPath == oldPrimary, project.mediaPath != oldPrimary {
                        project.tracks[t].clips[c].mediaPath = project.mediaPath
                    } else {
                        project.tracks[t].clips[c].mediaPath = relocateIfNeeded(clipPath)
                    }
                }
            }
            for i in project.mediaLibrary.indices {
                let libPath = project.mediaLibrary[i].path
                if libPath == oldPrimary, project.mediaPath != oldPrimary {
                    project.mediaLibrary[i].path = project.mediaPath
                } else {
                    project.mediaLibrary[i].path = relocateIfNeeded(libPath)
                }
            }
            return project
        } catch {
            throw ProjectStoreError.invalidProject
        }
    }

    static func loadCursorEvents(from url: URL?) -> [CursorEvent] {
        guard let url, FileManager.default.fileExists(atPath: url.path),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return [] }

        let decoder = JSONDecoder()
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return nil }
            return try? decoder.decode(CursorEvent.self, from: data)
        }
    }
}
