import AppKit
import AVFoundation
import CoreMedia
import ScreenCaptureKit

enum ScreenRecorderError: LocalizedError {
    case noDisplay
    case noWindow
    case noApplication
    case invalidRegion
    case writerFailed(String)
    case alreadyRecording
    case notRecording

    var errorDescription: String? {
        switch self {
        case .noDisplay:
            return L10n.t("The selected display was not found.", es: "No se encontró la pantalla seleccionada.")
        case .noWindow:
            return L10n.t("The selected window was not found.", es: "No se encontró la ventana seleccionada.")
        case .noApplication:
            return L10n.t("The selected application was not found.", es: "No se encontró la aplicación seleccionada.")
        case .invalidRegion:
            return L10n.t("The capture region is not valid.", es: "La región de captura no es válida.")
        case .writerFailed(let message):
            return L10n.tf("Could not save the video: %@", es: "No se pudo guardar el video: %@", message)
        case .alreadyRecording:
            return L10n.t("A recording is already in progress.", es: "Ya hay una grabación en curso.")
        case .notRecording:
            return L10n.t("There is no active recording.", es: "No hay una grabación activa.")
        }
    }
}

/// Grabación de pantalla + audio del sistema/micrófono (Fase 3).
final class ScreenRecorder: NSObject, @unchecked Sendable {
    private let sampleQueue = DispatchQueue(label: "hhuezo.FlowRecorder.screenSample")
    private let stateQueue = DispatchQueue(label: "hhuezo.FlowRecorder.screenState")

    private var stream: SCStream?
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var systemAudioInput: AVAssetWriterInput?
    private var microphoneInput: AVAssetWriterInput?
    private var sessionStarted = false
    private var isRecording = false
    private var isPausedFlag = false
    private var outputURL: URL?
    private var captureSystemAudio = false
    private var captureMicrophone = false
    /// Capture area in global AppKit coordinates (bottom-left origin), for cursor logging.
    private var captureRectGlobal: CGRect = .zero

    /// Error fatal del stream (permiso, display, etc.). Se invoca fuera del stateQueue.
    var onFatalError: ((String) -> Void)?

    var isActive: Bool {
        stateQueue.sync { isRecording }
    }

    /// Global capture rect (AppKit / NSEvent.mouseLocation space).
    var activeCaptureRect: CGRect {
        stateQueue.sync { captureRectGlobal }
    }

    var isPaused: Bool {
        stateQueue.sync { isPausedFlag }
    }

    func setPaused(_ paused: Bool) {
        stateQueue.sync { isPausedFlag = paused }
    }

    /// Contenido compartible con el filtro más amplio posible.
    static func fetchShareableContent() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
    }

    static func availableDisplays() async throws -> [DisplaySource] {
        let content = try await fetchShareableContent()
        return content.displays.enumerated().map { index, display in
            DisplaySource(
                id: display.displayID,
                name: Self.displayName(for: display.displayID, fallbackIndex: index + 1),
                width: display.width,
                height: display.height
            )
        }
    }

    /// Apps capturables (Chrome suele aparecer aquí aunque sus ventanas no listen en SCK).
    static func availableApplications() async throws -> [AppSource] {
        let content = try await fetchShareableContent()
        let ownBundle = Bundle.main.bundleIdentifier
        let windowCountByBundle = Dictionary(grouping: content.windows.compactMap { window -> String? in
            window.owningApplication?.bundleIdentifier
        }, by: { $0 }).mapValues(\.count)

        // Complementa con CGWindowList: Chrome a veces no publica ventanas en SCK.
        let cgCounts = cgWindowCountsByBundle()

        return content.applications
            .compactMap { app -> AppSource? in
                let bundle = app.bundleIdentifier
                guard !bundle.isEmpty else { return nil }
                if let ownBundle, bundle == ownBundle { return nil }
                if isExcludedSystemApp(bundle) { return nil }
                // Ignora helpers sin UI típicos.
                if bundle.localizedCaseInsensitiveContains("helper")
                    && !bundle.localizedCaseInsensitiveContains("chrome") {
                    return nil
                }
                let count = max(windowCountByBundle[bundle] ?? 0, cgCounts[bundle] ?? 0)
                let name = app.applicationName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return nil }
                return AppSource(
                    bundleIdentifier: bundle,
                    name: name,
                    processID: app.processID,
                    windowCount: count
                )
            }
            .sorted { lhs, rhs in
                // Navegadores primero, luego alfabético.
                let leftBrowser = isBrowserBundle(lhs.bundleIdentifier)
                let rightBrowser = isBrowserBundle(rhs.bundleIdentifier)
                if leftBrowser != rightBrowser { return leftBrowser && !rightBrowser }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    static func availableWindows() async throws -> [WindowSource] {
        let content = try await fetchShareableContent()
        let ownBundle = Bundle.main.bundleIdentifier
        let cgTitles = cgWindowTitlesByID()

        let fromSCK = content.windows.compactMap { window -> WindowSource? in
            let bundle = window.owningApplication?.bundleIdentifier
            if let ownBundle, bundle == ownBundle { return nil }
            if isExcludedSystemApp(bundle) { return nil }
            // Solo descartamos capas de menú/sistema muy altas.
            guard window.windowLayer < 25 else { return nil }

            let appName = window.owningApplication?.applicationName
                ?? bundle.map { appNameForBundle($0) }
                ?? "App"
            var title = (window.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty, let cgTitle = cgTitles[window.windowID], !cgTitle.isEmpty {
                title = cgTitle
            }

            let width = max(Int(window.frame.width.rounded()), 0)
            let height = max(Int(window.frame.height.rounded()), 0)
            // Filtra basura minúscula, pero no ventanas “raras” de Chromium.
            if width > 0, height > 0, width < 40, height < 40 { return nil }

            return WindowSource(
                id: window.windowID,
                title: title,
                appName: appName,
                bundleIdentifier: bundle,
                width: max(width, 1),
                height: max(height, 1)
            )
        }

        // Si SCK omite ventanas de Chrome, sintetiza entradas desde CGWindowList.
        let existingIDs = Set(fromSCK.map(\.id))
        let synthesized = synthesizeWindowsFromCGList(excludingIDs: existingIDs, ownBundle: ownBundle)

        return (fromSCK + synthesized).sorted { lhs, rhs in
            if lhs.appName != rhs.appName {
                return lhs.appName.localizedCaseInsensitiveCompare(rhs.appName) == .orderedAscending
            }
            return lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
        }
    }

    private static func isExcludedSystemApp(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        let blocked = [
            "com.apple.dock",
            "com.apple.controlcenter",
            "com.apple.notificationcenterui",
            "com.apple.WindowManager",
            "com.apple.loginwindow",
            "com.apple.Spotlight",
            "com.apple.screencaptureui",
            "com.apple.TextInputUI",
            "com.apple.wallpaper",
            "com.apple.chronod",
            "com.apple.SystemUIServer",
            "com.apple.UIKitSystemApp",
            "com.apple.AppKit",
        ]
        return blocked.contains(where: { bundleIdentifier == $0 || bundleIdentifier.hasPrefix($0 + ".") })
    }

    private static func isBrowserBundle(_ bundleIdentifier: String) -> Bool {
        let browsers = [
            "com.google.Chrome",
            "com.google.Chrome.beta",
            "com.google.Chrome.canary",
            "com.google.Chrome.dev",
            "com.apple.Safari",
            "com.brave.Browser",
            "company.thebrowser.Browser", // Arc
            "com.microsoft.edgemac",
            "org.mozilla.firefox",
            "com.operasoftware.Opera",
            "com.vivaldi.Vivaldi",
        ]
        return browsers.contains(where: { bundleIdentifier == $0 || bundleIdentifier.hasPrefix($0) })
    }

    private static func appNameForBundle(_ bundleIdentifier: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            return FileManager.default.displayName(atPath: url.path)
        }
        return bundleIdentifier
    }

    private static func cgWindowTitlesByID() -> [CGWindowID: String] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return [:]
        }
        var result: [CGWindowID: String] = [:]
        for entry in info {
            guard let rawID = entry[kCGWindowNumber as String] as? NSNumber else { continue }
            let title = (entry[kCGWindowName as String] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !title.isEmpty {
                result[CGWindowID(rawID.uint32Value)] = title
            }
        }
        return result
    }

    private static func cgWindowCountsByBundle() -> [String: Int] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return [:]
        }
        var counts: [String: Int] = [:]
        for entry in info {
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let bundle = bundleID(forPID: pid),
                  !isExcludedSystemApp(bundle)
            else { continue }
            let bounds = entry[kCGWindowBounds as String] as? [String: Any]
            let width = (bounds?["Width"] as? NSNumber)?.doubleValue ?? 0
            let height = (bounds?["Height"] as? NSNumber)?.doubleValue ?? 0
            if width < 40 || height < 40 { continue }
            counts[bundle, default: 0] += 1
        }
        return counts
    }

    private static func synthesizeWindowsFromCGList(
        excludingIDs: Set<CGWindowID>,
        ownBundle: String?
    ) -> [WindowSource] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        return info.compactMap { entry -> WindowSource? in
            guard let rawID = entry[kCGWindowNumber as String] as? NSNumber else { return nil }
            let windowID = CGWindowID(rawID.uint32Value)
            if excludingIDs.contains(windowID) { return nil }

            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let bundle = bundleID(forPID: pid)
            else { return nil }
            if let ownBundle, bundle == ownBundle { return nil }
            if isExcludedSystemApp(bundle) { return nil }
            // Solo sintetizamos navegadores / apps que SCK suele omitir.
            guard isBrowserBundle(bundle) else { return nil }

            let bounds = entry[kCGWindowBounds as String] as? [String: Any]
            let width = Int((bounds?["Width"] as? NSNumber)?.doubleValue.rounded() ?? 0)
            let height = Int((bounds?["Height"] as? NSNumber)?.doubleValue.rounded() ?? 0)
            guard width >= 40, height >= 40 else { return nil }

            let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            guard layer < 25 else { return nil }

            let owner = (entry[kCGWindowOwnerName as String] as? String) ?? appNameForBundle(bundle)
            let title = (entry[kCGWindowName as String] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            return WindowSource(
                id: windowID,
                title: title,
                appName: owner,
                bundleIdentifier: bundle,
                width: width,
                height: height
            )
        }
    }

    private static func bundleID(forPID pid: pid_t) -> String? {
        NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }

    static func availableMicrophones() -> [AudioInputDevice] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInMicrophone, .externalUnknown],
            mediaType: .audio,
            position: .unspecified
        )
        let devices = discovery.devices.isEmpty
            ? AVCaptureDevice.devices(for: .audio)
            : discovery.devices
        return devices.map {
            AudioInputDevice(id: $0.uniqueID, name: $0.localizedName)
        }
    }

    func start(
        target: CaptureTarget,
        fps: Int,
        resolution: OutputResolution,
        outputURL: URL,
        excludedWindowIDs: [CGWindowID] = [],
        includeSystemAudio: Bool,
        includeMicrophone: Bool
    ) async throws {
        try stateQueue.sync {
            guard !isRecording else { throw ScreenRecorderError.alreadyRecording }
        }

        let content = try await Self.fetchShareableContent()
        let resolved = try Self.resolveCapture(
            target: target,
            content: content,
            excludedWindowIDs: excludedWindowIDs,
            resolution: resolution
        )

        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        let captureSize = resolved.pixelSize
        let writer = try AVAssetWriter(url: outputURL, fileType: .mov)

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: captureSize.width,
            AVVideoHeightKey: captureSize.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Int(Double(captureSize.width * captureSize.height) * Double(fps) * 0.1),
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ] as [String: Any],
        ]
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        video.expectsMediaDataInRealTime = true
        guard writer.canAdd(video) else {
            throw ScreenRecorderError.writerFailed(L10n.t("Could not add the video track.", es: "No se pudo agregar la pista de video."))
        }
        writer.add(video)

        var systemAudio: AVAssetWriterInput?
        var microphone: AVAssetWriterInput?

        if includeSystemAudio {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.audioSettings())
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else {
                throw ScreenRecorderError.writerFailed(L10n.t("Could not add system audio.", es: "No se pudo agregar audio del sistema."))
            }
            writer.add(input)
            systemAudio = input
        }

        let micSupported = includeMicrophone && Self.supportsMicrophoneCapture
        if micSupported {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.audioSettings())
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else {
                throw ScreenRecorderError.writerFailed(L10n.t("Could not add the microphone track.", es: "No se pudo agregar el micrófono."))
            }
            writer.add(input)
            microphone = input
        }

        guard writer.startWriting() else {
            throw ScreenRecorderError.writerFailed(writer.error?.localizedDescription ?? L10n.t("startWriting failed", es: "startWriting falló"))
        }

        let configuration = SCStreamConfiguration()
        configuration.width = captureSize.width
        configuration.height = captureSize.height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(fps, 1)))
        configuration.queueDepth = 5
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = true
        configuration.capturesAudio = includeSystemAudio
        configuration.excludesCurrentProcessAudio = true
        if let sourceRect = resolved.sourceRect {
            configuration.sourceRect = sourceRect
        }
        if includeSystemAudio {
            configuration.channelCount = 2
            configuration.sampleRate = 48_000
        }

        if micSupported {
            if #available(macOS 15.0, *) {
                configuration.captureMicrophone = true
            }
        }

        let stream = SCStream(filter: resolved.filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        if includeSystemAudio {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
        }
        if micSupported {
            if #available(macOS 15.0, *) {
                try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: sampleQueue)
            }
        }

        let globalRect = Self.globalCaptureRect(for: resolved)

        stateQueue.sync {
            self.assetWriter = writer
            self.videoInput = video
            self.systemAudioInput = systemAudio
            self.microphoneInput = microphone
            self.stream = stream
            self.outputURL = outputURL
            self.sessionStarted = false
            self.isRecording = true
            self.isPausedFlag = false
            self.captureSystemAudio = includeSystemAudio
            self.captureMicrophone = micSupported
            self.captureRectGlobal = globalRect
        }

        try await stream.startCapture()
    }

    private static func globalCaptureRect(for resolved: ResolvedCapture) -> CGRect {
        let displayID = resolved.displayID
        let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }) ?? NSScreen.main

        guard let screen else {
            return CGDisplayBounds(displayID ?? CGMainDisplayID())
        }

        if let source = resolved.sourceRect {
            // Region rect is top-left relative to the display in points.
            let x = screen.frame.minX + source.minX
            let yFromTop = source.minY
            let y = screen.frame.maxY - yFromTop - source.height
            return CGRect(x: x, y: y, width: source.width, height: source.height)
        }

        return screen.frame
    }

    private struct ResolvedCapture {
        let filter: SCContentFilter
        let pixelSize: (width: Int, height: Int)
        let sourceRect: CGRect?
        let displayID: CGDirectDisplayID?
    }

    private static func resolveCapture(
        target: CaptureTarget,
        content: SCShareableContent,
        excludedWindowIDs: [CGWindowID],
        resolution: OutputResolution
    ) throws -> ResolvedCapture {
        let bundleID = Bundle.main.bundleIdentifier
        let excludedWindows = content.windows.filter { window in
            if excludedWindowIDs.contains(window.windowID) { return true }
            if let bundleID, window.owningApplication?.bundleIdentifier == bundleID { return true }
            return false
        }

        switch target {
        case .display(let displayID):
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw ScreenRecorderError.noDisplay
            }
            let scale = displayScale(for: displayID)
            let size = captureSize(
                displayWidth: display.width,
                displayHeight: display.height,
                scale: scale,
                resolution: resolution
            )
            return ResolvedCapture(
                filter: SCContentFilter(display: display, excludingWindows: excludedWindows),
                pixelSize: size,
                sourceRect: nil,
                displayID: displayID
            )

        case .window(let windowID, let fallbackBundle):
            if let window = content.windows.first(where: { $0.windowID == windowID }) {
                let displayID = displayIDContaining(window.frame) ?? content.displays.first?.displayID
                let scale = displayScale(for: displayID)
                let pointWidth = max(Int(window.frame.width.rounded()), 2)
                let pointHeight = max(Int(window.frame.height.rounded()), 2)
                let size = captureSize(
                    displayWidth: pointWidth,
                    displayHeight: pointHeight,
                    scale: scale,
                    resolution: resolution
                )
                return ResolvedCapture(
                    filter: SCContentFilter(desktopIndependentWindow: window),
                    pixelSize: size,
                    sourceRect: nil,
                    displayID: displayID
                )
            }
            if let fallbackBundle {
                return try resolveApplication(
                    bundleIdentifier: fallbackBundle,
                    content: content,
                    resolution: resolution
                )
            }
            throw ScreenRecorderError.noWindow

        case .application(let bundleIdentifier):
            return try resolveApplication(
                bundleIdentifier: bundleIdentifier,
                content: content,
                resolution: resolution
            )

        case .region(let region):
            guard region.rect.width >= 40, region.rect.height >= 40 else {
                throw ScreenRecorderError.invalidRegion
            }
            guard let display = content.displays.first(where: { $0.displayID == region.displayID }) else {
                throw ScreenRecorderError.noDisplay
            }
            let scale = displayScale(for: region.displayID)
            let pointWidth = max(Int(region.rect.width.rounded()), 2)
            let pointHeight = max(Int(region.rect.height.rounded()), 2)
            let size = captureSize(
                displayWidth: pointWidth,
                displayHeight: pointHeight,
                scale: scale,
                resolution: resolution
            )
            return ResolvedCapture(
                filter: SCContentFilter(display: display, excludingWindows: excludedWindows),
                pixelSize: size,
                sourceRect: region.rect,
                displayID: region.displayID
            )
        }
    }

    private static func resolveApplication(
        bundleIdentifier: String,
        content: SCShareableContent,
        resolution: OutputResolution
    ) throws -> ResolvedCapture {
        guard let app = content.applications.first(where: { $0.bundleIdentifier == bundleIdentifier }) else {
            throw ScreenRecorderError.noApplication
        }

        let appWindows = content.windows.filter {
            $0.owningApplication?.bundleIdentifier == bundleIdentifier && $0.windowLayer < 25
        }

        // Si hay una ventana SCK clara, preferimos captura independiente (mejor recorte).
        if let window = appWindows.max(by: {
            ($0.frame.width * $0.frame.height) < ($1.frame.width * $1.frame.height)
        }), window.frame.width >= 40, window.frame.height >= 40 {
            let displayID = displayIDContaining(window.frame) ?? content.displays.first?.displayID
            let scale = displayScale(for: displayID)
            let size = captureSize(
                displayWidth: max(Int(window.frame.width.rounded()), 2),
                displayHeight: max(Int(window.frame.height.rounded()), 2),
                scale: scale,
                resolution: resolution
            )
            return ResolvedCapture(
                filter: SCContentFilter(desktopIndependentWindow: window),
                pixelSize: size,
                sourceRect: nil,
                displayID: displayID
            )
        }

        guard let display = content.displays.first else {
            throw ScreenRecorderError.noDisplay
        }
        let scale = displayScale(for: display.displayID)
        let size = captureSize(
            displayWidth: display.width,
            displayHeight: display.height,
            scale: scale,
            resolution: resolution
        )
        return ResolvedCapture(
            filter: SCContentFilter(
                display: display,
                including: [app],
                exceptingWindows: []
            ),
            pixelSize: size,
            sourceRect: nil,
            displayID: display.displayID
        )
    }

    private static func displayScale(for displayID: CGDirectDisplayID?) -> Int {
        guard let displayID else { return 2 }
        let scale = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        })?.backingScaleFactor ?? 2.0
        return max(Int(scale.rounded()), 1)
    }

    private static func displayIDContaining(_ rect: CGRect) -> CGDirectDisplayID? {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        // SCWindow.frame usa coordenadas Quartz (origen abajo-izquierda, como AppKit global).
        for screen in NSScreen.screens {
            if screen.frame.contains(center),
               let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value {
                return id
            }
        }
        return nil
    }

    func stop() async throws -> URL {
        let snapshot: (
            stream: SCStream?,
            writer: AVAssetWriter?,
            video: AVAssetWriterInput?,
            systemAudio: AVAssetWriterInput?,
            microphone: AVAssetWriterInput?,
            url: URL?,
            captureSystemAudio: Bool,
            captureMicrophone: Bool
        ) = stateQueue.sync {
            let values = (
                self.stream,
                self.assetWriter,
                self.videoInput,
                self.systemAudioInput,
                self.microphoneInput,
                self.outputURL,
                self.captureSystemAudio,
                self.captureMicrophone
            )
            self.isRecording = false
            self.isPausedFlag = false
            return values
        }

        guard let stream = snapshot.stream,
              let writer = snapshot.writer,
              let video = snapshot.video,
              let url = snapshot.url
        else {
            throw ScreenRecorderError.notRecording
        }

        try await stream.stopCapture()
        try? stream.removeStreamOutput(self, type: .screen)
        if snapshot.captureSystemAudio {
            try? stream.removeStreamOutput(self, type: .audio)
        }
        if snapshot.captureMicrophone {
            if #available(macOS 15.0, *) {
                try? stream.removeStreamOutput(self, type: .microphone)
            }
        }

        let systemAudio = snapshot.systemAudio
        let microphone = snapshot.microphone
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sampleQueue.async {
                video.markAsFinished()
                systemAudio?.markAsFinished()
                microphone?.markAsFinished()
                writer.finishWriting {
                    continuation.resume()
                }
            }
        }

        stateQueue.sync {
            self.stream = nil
            self.assetWriter = nil
            self.videoInput = nil
            self.systemAudioInput = nil
            self.microphoneInput = nil
            self.outputURL = nil
            self.sessionStarted = false
            self.isPausedFlag = false
            self.captureSystemAudio = false
            self.captureMicrophone = false
            self.captureRectGlobal = .zero
        }

        if writer.status == .failed {
            throw ScreenRecorderError.writerFailed(writer.error?.localizedDescription ?? L10n.t("Writing failed", es: "Escritura fallida"))
        }

        return url
    }

    private static var supportsMicrophoneCapture: Bool {
        if #available(macOS 15.0, *) { return true }
        return false
    }

    private static func audioSettings() -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVNumberOfChannelsKey: 2,
            AVSampleRateKey: 48_000,
            AVEncoderBitRateKey: 192_000,
        ]
    }

    private static func captureSize(
        displayWidth: Int,
        displayHeight: Int,
        scale: Int,
        resolution: OutputResolution
    ) -> (width: Int, height: Int) {
        let fullWidth = max(displayWidth * scale, 2)
        let fullHeight = max(displayHeight * scale, 2)

        let maxWidth: Int
        let maxHeight: Int
        switch resolution {
        case .native:
            return (fullWidth, fullHeight)
        case .p1080:
            maxWidth = 1920
            maxHeight = 1080
        case .p720:
            maxWidth = 1280
            maxHeight = 720
        }

        let widthRatio = Double(maxWidth) / Double(fullWidth)
        let heightRatio = Double(maxHeight) / Double(fullHeight)
        let ratio = min(1, min(widthRatio, heightRatio))
        var width = Int((Double(fullWidth) * ratio).rounded(.down))
        var height = Int((Double(fullHeight) * ratio).rounded(.down))
        if width % 2 != 0 { width -= 1 }
        if height % 2 != 0 { height -= 1 }
        return (max(width, 2), max(height, 2))
    }

    private static func displayName(for displayID: CGDirectDisplayID, fallbackIndex: Int) -> String {
        if let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }) {
            return screen.localizedName
        }
        return L10n.tf("Display %d", es: "Pantalla %d", fallbackIndex)
    }

    private func append(_ sampleBuffer: CMSampleBuffer, to input: AVAssetWriterInput?, writer: AVAssetWriter) {
        guard let input, writer.status == .writing else { return }
        if !sessionStarted {
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            writer.startSession(atSourceTime: pts)
            sessionStarted = true
        }
        if input.isReadyForMoreMediaData {
            input.append(sampleBuffer)
        }
    }
}

extension ScreenRecorder: SCStreamOutput {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard CMSampleBufferIsValid(sampleBuffer) else { return }

        if type == .screen {
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let info = attachments.first,
                  let statusRaw = info[.status] as? Int,
                  let status = SCFrameStatus(rawValue: statusRaw),
                  status == .complete
            else {
                return
            }
        }

        stateQueue.sync {
            guard isRecording, !isPausedFlag, let writer = assetWriter, writer.status == .writing else { return }

            switch type {
            case .screen:
                append(sampleBuffer, to: videoInput, writer: writer)
            case .audio:
                append(sampleBuffer, to: systemAudioInput, writer: writer)
            case .microphone:
                append(sampleBuffer, to: microphoneInput, writer: writer)
            @unknown default:
                break
            }
        }
    }
}

extension ScreenRecorder: SCStreamDelegate {
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let message: String
        if let recorderError = error as? ScreenRecorderError {
            message = recorderError.errorDescription ?? error.localizedDescription
        } else {
            message = L10n.tf("Capture interrupted: %@", es: "La captura se interrumpió: %@", error.localizedDescription)
        }
        onFatalError?(message)
    }
}
