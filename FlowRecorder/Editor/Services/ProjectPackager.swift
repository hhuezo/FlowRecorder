import AppKit
import Foundation

enum ProjectPackager {
    /// Creates a zip next to the project containing relative media + `.flowproj`.
    static func exportPackage(project: EditorProject, projectURL: URL) throws -> URL {
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        let packageDir = projectURL.deletingLastPathComponent()
            .appendingPathComponent("\(project.name)-Package-\(stamp)", isDirectory: true)
        if fm.fileExists(atPath: packageDir.path) {
            try fm.removeItem(at: packageDir)
        }
        try fm.createDirectory(at: packageDir, withIntermediateDirectories: true)
        let mediaDir = packageDir.appendingPathComponent("Media", isDirectory: true)
        try fm.createDirectory(at: mediaDir, withIntermediateDirectories: true)

        var rewritten = project
        var pathMap: [String: String] = [:]

        func copyMedia(_ path: String) throws -> String {
            if let existing = pathMap[path] { return existing }
            let src = URL(fileURLWithPath: path)
            guard fm.fileExists(atPath: src.path) else { return path }
            let name = uniqueName(src.lastPathComponent, in: mediaDir)
            let dest = mediaDir.appendingPathComponent(name)
            try fm.copyItem(at: src, to: dest)
            let relative = "Media/\(name)"
            pathMap[path] = relative
            return relative
        }

        rewritten.mediaPath = try copyMedia(project.mediaPath)
        if let cursor = project.cursorLogPath, fm.fileExists(atPath: cursor) {
            let name = URL(fileURLWithPath: cursor).lastPathComponent
            let dest = packageDir.appendingPathComponent(name)
            try? fm.copyItem(at: URL(fileURLWithPath: cursor), to: dest)
            rewritten.cursorLogPath = name
        }
        for i in rewritten.mediaLibrary.indices {
            rewritten.mediaLibrary[i].path = try copyMedia(project.mediaLibrary[i].path)
            if let proxy = project.mediaLibrary[i].proxyPath {
                rewritten.mediaLibrary[i].proxyPath = try copyMedia(proxy)
            }
        }
        for t in rewritten.tracks.indices {
            for c in rewritten.tracks[t].clips.indices {
                rewritten.tracks[t].clips[c].mediaPath = try copyMedia(project.tracks[t].clips[c].mediaPath)
            }
        }

        let projFile = packageDir.appendingPathComponent("\(project.name).flowproj")
        let data = try JSONEncoder().encode(rewritten)
        try data.write(to: projFile)

        let zipURL = packageDir.deletingLastPathComponent()
            .appendingPathComponent("\(project.name)-Package-\(stamp).zip")
        try zipDirectory(packageDir, to: zipURL)
        try? fm.removeItem(at: packageDir)
        return zipURL
    }

    static func importPackage(zipURL: URL, into outputFolder: URL) throws -> URL {
        let fm = FileManager.default
        let projects = try ProjectStore.ensureProjectsDirectory(under: outputFolder)
        let extract = projects.appendingPathComponent(zipURL.deletingPathExtension().lastPathComponent, isDirectory: true)
        if fm.fileExists(atPath: extract.path) {
            try fm.removeItem(at: extract)
        }
        try fm.createDirectory(at: extract, withIntermediateDirectories: true)
        try unzip(zipURL, to: extract)

        guard let proj = fm.enumerator(at: extract, includingPropertiesForKeys: nil)?
            .compactMap({ $0 as? URL })
            .first(where: { $0.pathExtension == ProjectStore.projectExtension })
        else {
            throw ProjectStoreError.invalidProject
        }

        var project = try ProjectStore.load(from: proj)
        let base = proj.deletingLastPathComponent()
        func absPath(_ relative: String) -> String {
            if relative.hasPrefix("/") { return relative }
            return base.appendingPathComponent(relative).path
        }
        project.mediaPath = absPath(project.mediaPath)
        if let cursor = project.cursorLogPath {
            project.cursorLogPath = absPath(cursor)
        }
        for i in project.mediaLibrary.indices {
            project.mediaLibrary[i].path = absPath(project.mediaLibrary[i].path)
            if let proxy = project.mediaLibrary[i].proxyPath {
                project.mediaLibrary[i].proxyPath = absPath(proxy)
            }
        }
        for t in project.tracks.indices {
            for c in project.tracks[t].clips.indices {
                project.tracks[t].clips[c].mediaPath = absPath(project.tracks[t].clips[c].mediaPath)
            }
        }
        let destProj = projects.appendingPathComponent(proj.lastPathComponent)
        try ProjectStore.save(project, to: destProj)
        return destProj
    }

    private static func uniqueName(_ name: String, in dir: URL) -> String {
        let fm = FileManager.default
        var candidate = name
        var i = 1
        while fm.fileExists(atPath: dir.appendingPathComponent(candidate).path) {
            let base = URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent
            let ext = URL(fileURLWithPath: name).pathExtension
            candidate = ext.isEmpty ? "\(base)-\(i)" : "\(base)-\(i).\(ext)"
            i += 1
        }
        return candidate
    }

    private static func zipDirectory(_ source: URL, to destination: URL) throws {
        let coordinator = NSFileCoordinator()
        var error: NSError?
        coordinator.coordinate(readingItemAt: source, options: [.forUploading], error: &error) { zipTemp in
            try? FileManager.default.removeItem(at: destination)
            try? FileManager.default.copyItem(at: zipTemp, to: destination)
        }
        if let error { throw error }
        guard FileManager.default.fileExists(atPath: destination.path) else {
            throw NSError(domain: "ProjectPackager", code: 1, userInfo: [
                NSLocalizedDescriptionKey: L10n.t("Could not create package.", es: "No se pudo crear el paquete.")
            ])
        }
    }

    private static func unzip(_ zipURL: URL, to destination: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zipURL.path, destination.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "ProjectPackager", code: 2)
        }
    }
}
