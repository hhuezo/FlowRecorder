import AppKit
import Foundation

enum CountdownOption: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case three = 3
    case five = 5

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .off: L10n.t("No countdown", es: "Sin cuenta atrás")
        case .three: L10n.t("3 seconds", es: "3 segundos")
        case .five: L10n.t("5 seconds", es: "5 segundos")
        }
    }

    var values: [Int] {
        switch self {
        case .off: []
        case .three: [3, 2, 1]
        case .five: [5, 4, 3, 2, 1]
        }
    }
}

enum WebcamCorner: String, CaseIterable, Identifiable, Sendable {
    case bottomRight
    case bottomLeft
    case topRight
    case topLeft

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bottomRight: L10n.t("Bottom right", es: "Abajo derecha")
        case .bottomLeft: L10n.t("Bottom left", es: "Abajo izquierda")
        case .topRight: L10n.t("Top right", es: "Arriba derecha")
        case .topLeft: L10n.t("Top left", es: "Arriba izquierda")
        }
    }
}

/// Persistencia ligera de preferencias de FlowRecorder.
@Observable
@MainActor
final class PreferencesStore {
    static let shared = PreferencesStore()

    private enum Key {
        static let language = "prefs.language"
        static let resolution = "prefs.resolution"
        static let framerate = "prefs.framerate"
        static let countdown = "prefs.countdown"
        static let includeMicrophone = "prefs.includeMicrophone"
        static let includeSystemAudio = "prefs.includeSystemAudio"
        static let includeWebcam = "prefs.includeWebcam"
        static let webcamCorner = "prefs.webcamCorner"
        static let useProxiesWhenLong = "prefs.useProxiesWhenLong"
        static let outputFolderPath = "prefs.outputFolderPath"
        static let outputFolderBookmark = "prefs.outputFolderBookmark"
    }

    var language: AppLanguage {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: Key.language) }
    }

    var resolution: OutputResolution {
        didSet { UserDefaults.standard.set(resolution.rawValue, forKey: Key.resolution) }
    }

    var framerate: OutputFramerate {
        didSet { UserDefaults.standard.set(framerate.rawValue, forKey: Key.framerate) }
    }

    var countdown: CountdownOption {
        didSet { UserDefaults.standard.set(countdown.rawValue, forKey: Key.countdown) }
    }

    var includeMicrophone: Bool {
        didSet { UserDefaults.standard.set(includeMicrophone, forKey: Key.includeMicrophone) }
    }

    var includeSystemAudio: Bool {
        didSet { UserDefaults.standard.set(includeSystemAudio, forKey: Key.includeSystemAudio) }
    }

    var includeWebcam: Bool {
        didSet { UserDefaults.standard.set(includeWebcam, forKey: Key.includeWebcam) }
    }

    var webcamCorner: WebcamCorner {
        didSet { UserDefaults.standard.set(webcamCorner.rawValue, forKey: Key.webcamCorner) }
    }

    /// When opening long projects (>10 min), generate library proxies automatically.
    var useProxiesWhenLong: Bool {
        didSet { UserDefaults.standard.set(useProxiesWhenLong, forKey: Key.useProxiesWhenLong) }
    }

    private(set) var outputFolderPath: String

    var outputFolderURL: URL {
        URL(fileURLWithPath: outputFolderPath, isDirectory: true)
    }

    var outputFolderDisplayPath: String {
        (outputFolderPath as NSString).abbreviatingWithTildeInPath
    }

    private init() {
        let defaults = UserDefaults.standard

        let langRaw = defaults.string(forKey: Key.language) ?? AppLanguage.english.rawValue
        language = AppLanguage(rawValue: langRaw) ?? .english

        if let raw = defaults.string(forKey: Key.resolution),
           let value = OutputResolution.fromStored(raw) {
            resolution = value
        } else {
            resolution = .native
        }

        let fps = defaults.object(forKey: Key.framerate) as? Int ?? OutputFramerate.fps60.rawValue
        framerate = OutputFramerate(rawValue: fps) ?? .fps60

        let countdownRaw = defaults.object(forKey: Key.countdown) as? Int ?? CountdownOption.three.rawValue
        countdown = CountdownOption(rawValue: countdownRaw) ?? .three

        if defaults.object(forKey: Key.includeMicrophone) == nil {
            includeMicrophone = true
        } else {
            includeMicrophone = defaults.bool(forKey: Key.includeMicrophone)
        }

        if defaults.object(forKey: Key.includeSystemAudio) == nil {
            includeSystemAudio = true
        } else {
            includeSystemAudio = defaults.bool(forKey: Key.includeSystemAudio)
        }

        if defaults.object(forKey: Key.includeWebcam) == nil {
            includeWebcam = false
        } else {
            includeWebcam = defaults.bool(forKey: Key.includeWebcam)
        }

        if let cornerRaw = defaults.string(forKey: Key.webcamCorner),
           let corner = WebcamCorner(rawValue: cornerRaw) {
            webcamCorner = corner
        } else {
            webcamCorner = .bottomRight
        }

        if defaults.object(forKey: Key.useProxiesWhenLong) == nil {
            useProxiesWhenLong = true
        } else {
            useProxiesWhenLong = defaults.bool(forKey: Key.useProxiesWhenLong)
        }

        if let bookmark = defaults.data(forKey: Key.outputFolderBookmark) {
            var stale = false
            if let url = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                _ = url.startAccessingSecurityScopedResource()
                outputFolderPath = url.path
            } else {
                outputFolderPath = Self.defaultOutputFolder().path
            }
        } else if let path = defaults.string(forKey: Key.outputFolderPath), !path.isEmpty {
            outputFolderPath = path
        } else {
            outputFolderPath = Self.defaultOutputFolder().path
        }
    }

    static func defaultOutputFolder() -> URL {
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return movies.appendingPathComponent("FlowRecorder", isDirectory: true)
    }

    func ensureOutputFolderExists() throws {
        try FileManager.default.createDirectory(at: outputFolderURL, withIntermediateDirectories: true)
    }

    func makeRecordingURL(date: Date = Date()) throws -> URL {
        try ensureOutputFolderExists()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "FlowRecorder-\(formatter.string(from: date)).mov"
        return outputFolderURL.appendingPathComponent(name)
    }

    @discardableResult
    func chooseOutputFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.t("Choose", es: "Elegir")
        panel.message = L10n.t(
            "Folder where recordings will be saved",
            es: "Carpeta donde se guardarán las grabaciones"
        )
        panel.directoryURL = outputFolderURL

        guard panel.runModal() == .OK, let url = panel.url else { return false }
        setOutputFolder(url)
        return true
    }

    func resetOutputFolder() {
        setOutputFolder(Self.defaultOutputFolder())
    }

    private func setOutputFolder(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        outputFolderPath = url.path
        UserDefaults.standard.set(url.path, forKey: Key.outputFolderPath)

        if let bookmark = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            UserDefaults.standard.set(bookmark, forKey: Key.outputFolderBookmark)
        }
    }
}
