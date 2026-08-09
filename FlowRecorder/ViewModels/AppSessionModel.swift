import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// Orquesta el estudio: setup → countdown → grabación → guardado.
@Observable
@MainActor
final class AppSessionModel {
    var phase: AppPhase = .configuring
    var section: StudioSection = .videoSources
    var showsPermissionsModal = false

    let permissions = PermissionManager()
    let preferences = PreferencesStore.shared
    private let recorder = ScreenRecorder()
    private let cameraCapture = CameraCaptureService()
    private let hud = RecordingHUDController.shared
    private let countdownOverlay = CountdownOverlayController.shared

    var displays: [DisplaySource] = []
    var windows: [WindowSource] = []
    var applications: [AppSource] = []
    var recordings: [RecordingItem] = []
    var selectedDisplayID: CGDirectDisplayID?
    var selectedWindowID: CGWindowID?
    var selectedAppBundleID: String?
    var selectedRegion: CaptureRegion?
    var selectedSource: CaptureSourceKind = .display
    var isSelectingRegion = false

    var microphones: [AudioInputDevice] = []
    var selectedMicrophoneID: String?

    var includeMicrophone: Bool {
        get { preferences.includeMicrophone }
        set { preferences.includeMicrophone = newValue }
    }

    var includeSystemAudio: Bool {
        get { preferences.includeSystemAudio }
        set { preferences.includeSystemAudio = newValue }
    }

    var includeWebcam: Bool {
        get { preferences.includeWebcam }
        set { preferences.includeWebcam = newValue }
    }

    /// Alias used by capture UI.
    var includeCamera: Bool {
        get { includeWebcam }
        set { includeWebcam = newValue }
    }

    var resolution: OutputResolution {
        get { preferences.resolution }
        set { preferences.resolution = newValue }
    }

    var framerate: OutputFramerate {
        get { preferences.framerate }
        set { preferences.framerate = newValue }
    }

    var countdown: CountdownOption {
        get { preferences.countdown }
        set { preferences.countdown = newValue }
    }

    var language: AppLanguage {
        get { preferences.language }
        set {
            preferences.language = newValue
            if phase == .recording {
                hud.show(session: self)
            }
        }
    }

    var recordingStartedAt: Date?
    var isPaused = false
    private var accumulatedRecordingTime: TimeInterval = 0
    private var pauseStartedAt: Date?
    private var countdownTask: Task<Void, Never>?
    private var permissionWatchTask: Task<Void, Never>?
    private var escapeMonitor: Any?
    private var observers: [NSObjectProtocol] = []

    var lastError: String?
    var isBusy = false

    /// Active editor session when `phase == .editing`.
    var editor: EditorSessionModel?
    private let cursorTracker = CursorEventTracker()

    var statusLabel: String {
        switch phase {
        case .idle, .configuring: L10n.t("Setup", es: "Preparación")
        case .countdown: L10n.t("Countdown", es: "Cuenta atrás")
        case .recording: isPaused ? L10n.t("Paused", es: "Pausado") : L10n.t("Recording", es: "Grabando")
        case .saved: L10n.t("Saved", es: "Guardado")
        case .editing: L10n.t("Editor", es: "Editor")
        }
    }

    var needsScreenPermissionUI: Bool {
        !permissions.hasScreenAccess || permissions.screenNeedsRelaunch
    }

    var needsMicrophonePermissionUI: Bool {
        includeMicrophone && !permissions.hasMicrophoneAccess
    }

    var canStartRecording: Bool {
        guard permissions.hasScreenAccess,
              (phase == .configuring || phase == .idle),
              !isBusy,
              !isSelectingRegion
        else { return false }

        switch selectedSource {
        case .display:
            return selectedDisplayID != nil
        case .window:
            return selectedWindowID != nil || selectedAppBundleID != nil
        case .region:
            return selectedRegion != nil
        }
    }

    var selectedDisplay: DisplaySource? {
        displays.first(where: { $0.id == selectedDisplayID })
    }

    var selectedWindow: WindowSource? {
        windows.first(where: { $0.id == selectedWindowID })
    }

    var selectedApp: AppSource? {
        applications.first(where: { $0.bundleIdentifier == selectedAppBundleID })
    }

    var isScreenPermissionOn: Bool {
        permissions.hasScreenAccess || permissions.screenNeedsRelaunch
    }

    var isMicrophonePermissionOn: Bool {
        permissions.hasMicrophoneAccess
    }

    var sourceSummary: String {
        switch selectedSource {
        case .display:
            return selectedDisplay?.name ?? L10n.t("Display", es: "Pantalla")
        case .window:
            if let window = selectedWindow {
                return window.displayTitle
            }
            return selectedApp?.name ?? L10n.t("Application", es: "Aplicación")
        case .region:
            if let region = selectedRegion {
                return L10n.tf("Region %@", es: "Región %@", region.subtitle)
            }
            return L10n.t("Region", es: "Región")
        }
    }

    var activeCaptureDisplayID: CGDirectDisplayID? {
        switch selectedSource {
        case .display:
            return selectedDisplayID
        case .window:
            return nil
        case .region:
            return selectedRegion?.displayID
        }
    }

    func bootstrap() {
        permissions.refresh()
        if phase == .idle {
            phase = .configuring
        }
        refreshMicrophones()
        refreshRecordings()
        GlobalHotKeyManager.shared.bind(session: self)
        installDeviceObservers()
        recorder.onFatalError = { [weak self] message in
            Task { @MainActor in
                await self?.abortForStreamFailure(message)
            }
        }
        if needsScreenPermissionUI {
            showsPermissionsModal = true
            section = .permissions
        } else {
            Task { await refreshCaptureSources() }
        }
    }

    func refreshRecordings() {
        recordings = RecordingsLibrary.list(in: preferences.outputFolderURL)
    }

    func openPreferences() {
        section = .presets
        showsPermissionsModal = false
        if phase != .recording && !isCountdown {
            phase = .configuring
        }
    }

    func chooseOutputFolder() {
        if preferences.chooseOutputFolder() {
            refreshRecordings()
            lastError = nil
        }
    }

    func resetOutputFolder() {
        preferences.resetOutputFolder()
        refreshRecordings()
    }

    func deleteRecording(_ item: RecordingItem) {
        do {
            try RecordingsLibrary.delete(item.url)
            refreshRecordings()
            lastError = nil
        } catch {
            lastError = friendlyError(error, fallback: L10n.t("Could not delete the recording.", es: "No se pudo eliminar la grabación."))
        }
    }

    func refreshMicrophones() {
        let list = ScreenRecorder.availableMicrophones()
        microphones = list
        if selectedMicrophoneID == nil || !list.contains(where: { $0.id == selectedMicrophoneID }) {
            selectedMicrophoneID = list.first?.id
        }
    }

    func refreshDisplays() async {
        await refreshCaptureSources()
    }

    func refreshCaptureSources() async {
        guard permissions.hasScreenAccess else {
            displays = []
            windows = []
            applications = []
            selectedDisplayID = nil
            selectedWindowID = nil
            selectedAppBundleID = nil
            return
        }

        do {
            async let displayList = ScreenRecorder.availableDisplays()
            async let windowList = ScreenRecorder.availableWindows()
            async let appList = ScreenRecorder.availableApplications()
            let (nextDisplays, nextWindows, nextApps) = try await (displayList, windowList, appList)
            displays = nextDisplays
            windows = nextWindows
            applications = nextApps

            if selectedDisplayID == nil || !nextDisplays.contains(where: { $0.id == selectedDisplayID }) {
                selectedDisplayID = nextDisplays.first?.id
            }
            if let selectedWindowID, !nextWindows.contains(where: { $0.id == selectedWindowID }) {
                self.selectedWindowID = nil
            }
            if let selectedAppBundleID, !nextApps.contains(where: { $0.bundleIdentifier == selectedAppBundleID }) {
                self.selectedAppBundleID = nil
            }
            if let region = selectedRegion, !nextDisplays.contains(where: { $0.id == region.displayID }) {
                selectedRegion = nil
            }
            lastError = nil
        } catch {
            displays = []
            windows = []
            applications = []
            selectedDisplayID = nil
            selectedWindowID = nil
            selectedAppBundleID = nil
            lastError = friendlyError(error, fallback: L10n.t("Could not list capture sources.", es: "No se pudieron listar las fuentes de captura."))
        }
    }

    func openPermissions() {
        section = .permissions
        showsPermissionsModal = true
        if phase != .recording && !isCountdown {
            phase = .configuring
        }
    }

    func dismissPermissionsModal() {
        showsPermissionsModal = false
        if section == .permissions {
            section = .videoSources
        }
        Task { await refreshCaptureSources() }
    }

    func cancelToIdle() {
        selectedSource = .display
        section = .videoSources
        showsPermissionsModal = false
        phase = .configuring
        lastError = nil
    }

    func selectDisplay(_ display: DisplaySource) {
        selectedSource = .display
        selectedDisplayID = display.id
    }

    func selectWindowSource() {
        selectedSource = .window
        Task { await refreshCaptureSources() }
    }

    func selectApp(_ app: AppSource) {
        selectedSource = .window
        selectedAppBundleID = app.bundleIdentifier
        selectedWindowID = nil
    }

    func selectWindow(_ window: WindowSource) {
        selectedSource = .window
        selectedWindowID = window.id
        selectedAppBundleID = window.bundleIdentifier
    }

    func beginRegionSelection() {
        guard permissions.hasScreenAccess, !isBusy, !isSelectingRegion else { return }
        selectedSource = .region
        isSelectingRegion = true
        lastError = nil

        // No minimizar el estudio: el overlay va encima y se puede arrastrar entre monitores.
        RegionSelectionController.shared.beginSelection(initial: selectedRegion) { [weak self] region in
            guard let self else { return }
            self.isSelectingRegion = false
            if let region {
                self.selectedRegion = region
                self.selectedSource = .region
                self.lastError = nil
            } else if self.selectedRegion == nil {
                self.selectedSource = .display
            }
        }
    }

    func startRecording() async {
        permissions.refresh()
        guard permissions.hasScreenAccess else {
            openPermissions()
            return
        }

        let target: CaptureTarget
        switch selectedSource {
        case .display:
            guard let displayID = selectedDisplayID else {
                lastError = L10n.t("Select a display to record.", es: "Selecciona una pantalla para grabar.")
                return
            }
            target = .display(displayID)
        case .window:
            if let windowID = selectedWindowID {
                target = .window(id: windowID, fallbackBundle: selectedAppBundleID)
            } else if let bundleID = selectedAppBundleID {
                target = .application(bundleIdentifier: bundleID)
            } else {
                lastError = L10n.t("Select Chrome or another app/window.", es: "Selecciona Chrome u otra aplicación/ventana.")
                return
            }
        case .region:
            guard let region = selectedRegion else {
                lastError = L10n.t("Set a region before recording.", es: "Dibuja una región antes de grabar.")
                beginRegionSelection()
                return
            }
            target = .region(region)
        }

        guard canStartRecording else { return }

        if includeMicrophone {
            if permissions.microphoneStatus == .undetermined {
                let granted = await permissions.requestMicrophoneAccess()
                if !granted {
                    lastError = L10n.t("Microphone permission is required, or turn the option off.", es: "Se necesita permiso de micrófono o desactiva la opción.")
                    return
                }
            } else if !permissions.hasMicrophoneAccess {
                lastError = L10n.t("Enable Microphone in System Settings → Privacy.", es: "Activa el permiso de micrófono en Sistema → Permisos.")
                openPermissions()
                return
            }
        }

        isBusy = true
        showsPermissionsModal = false
        lastError = nil
        isPaused = false
        accumulatedRecordingTime = 0
        pauseStartedAt = nil
        recordingStartedAt = nil

        // Minimizar estudio y preparar exclusión de ventanas durante la cuenta atrás.
        hud.minimizeStudio()
        installEscapeMonitor()

        countdownTask?.cancel()
        countdownTask = Task { [weak self] in
            guard let self else { return }
            await self.runCountdownThenCapture(target: target)
        }
    }

    func cancelCountdown() {
        guard isCountdown else { return }
        countdownTask?.cancel()
        countdownTask = nil
        stopPermissionWatch()
        removeEscapeMonitor()
        countdownOverlay.hide()
        phase = .configuring
        isBusy = false
        hud.restoreStudio()
        lastError = nil
    }

    func togglePause() {
        guard phase == .recording, recorder.isActive, !isBusy else { return }
        if isPaused {
            resumeRecording()
        } else {
            pauseRecording()
        }
    }

    func pauseRecording() {
        guard phase == .recording, recorder.isActive, !isPaused else { return }
        if let started = recordingStartedAt {
            accumulatedRecordingTime += Date().timeIntervalSince(started)
        }
        recordingStartedAt = nil
        pauseStartedAt = Date()
        isPaused = true
        recorder.setPaused(true)
        cursorTracker.setPaused(true)
        hud.show(session: self)
    }

    func resumeRecording() {
        guard phase == .recording, recorder.isActive, isPaused else { return }
        pauseStartedAt = nil
        recordingStartedAt = Date()
        isPaused = false
        recorder.setPaused(false)
        cursorTracker.setPaused(false)
        hud.show(session: self)
    }

    func stopRecording() async {
        if isCountdown {
            cancelCountdown()
            return
        }
        guard recorder.isActive || phase == .recording else { return }
        isBusy = true
        defer { isBusy = false }

        do {
            let url: URL
            if recorder.isActive {
                cursorTracker.stop()
                url = try await recorder.stop()
            } else {
                throw ScreenRecorderError.notRecording
            }
            _ = cameraCapture.stop()
            resetRecordingClock()
            removeEscapeMonitor()
            hud.hide()
            hud.restoreStudio()
            stopPermissionWatch()
            phase = .saved(url: url)
            section = .recordings
            refreshRecordings()
            lastError = nil
        } catch {
            cursorTracker.stop()
            _ = cameraCapture.stop()
            stopPermissionWatch()
            resetRecordingClock()
            removeEscapeMonitor()
            hud.hide()
            hud.restoreStudio()
            lastError = friendlyError(error, fallback: L10n.t("Could not stop or save the recording.", es: "No se pudo detener o guardar la grabación."))
            phase = .configuring
            section = .videoSources
        }
    }

    /// Llamar cuando la app vuelve al frente: detecta permisos revocados.
    func handleAppBecameActive() {
        permissions.refresh()
        if (phase == .recording || isCountdown) && !permissions.hasScreenAccess {
            Task { await abortForLostScreenPermission() }
            return
        }
        if phase == .configuring || phase == .idle {
            refreshMicrophones()
        }
    }

    func handleToggleRecordHotKey() async {
        switch phase {
        case .countdown:
            cancelCountdown()
        case .recording:
            await stopRecording()
        case .idle, .configuring:
            await startRecording()
        case .saved, .editing:
            break
        }
    }

    func handleTogglePauseHotKey() async {
        guard phase == .recording else { return }
        togglePause()
    }

    func elapsedSeconds(at date: Date = Date()) -> Int {
        var total = accumulatedRecordingTime
        if let started = recordingStartedAt, !isPaused {
            total += date.timeIntervalSince(started)
        }
        return max(0, Int(total))
    }

    func newRecording() {
        editor?.close()
        editor = nil
        phase = .configuring
        section = .videoSources
        showsPermissionsModal = false
        lastError = nil
        refreshRecordings()
        Task { await refreshCaptureSources() }
    }

    func openEditor(for mediaURL: URL) async {
        isBusy = true
        defer { isBusy = false }
        do {
            var created = try await ProjectStore.createProject(
                from: mediaURL,
                outputFolder: preferences.outputFolderURL
            )
            ProjectStore.attachWebcamPIPIfPresent(
                to: &created.project,
                screenMediaURL: mediaURL,
                corner: preferences.webcamCorner
            )
            try? ProjectStore.save(created.project, to: created.url)
            editor?.close()
            let session = EditorSessionModel(project: created.project, projectURL: created.url)
            editor = session
            phase = .editing
            lastError = nil
            if preferences.useProxiesWhenLong, created.project.timelineDuration > 600 {
                Task { await session.generateProxiesForLibrary() }
            }
        } catch {
            lastError = friendlyError(error, fallback: L10n.t("Could not open the editor.", es: "No se pudo abrir el editor."))
        }
    }

    func openProjectPackage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.zip]
        panel.prompt = L10n.t("Open", es: "Abrir")
        panel.message = L10n.t("Choose a FlowRecorder project package (.zip)", es: "Elige un paquete de proyecto FlowRecorder (.zip)")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let projectURL = try ProjectPackager.importPackage(zipURL: url, into: preferences.outputFolderURL)
            let project = try ProjectStore.load(from: projectURL)
            editor?.close()
            let session = EditorSessionModel(project: project, projectURL: projectURL)
            editor = session
            phase = .editing
            lastError = nil
            if preferences.useProxiesWhenLong, project.timelineDuration > 600 {
                Task { await session.generateProxiesForLibrary() }
            }
        } catch {
            lastError = friendlyError(error, fallback: L10n.t("Could not open the package.", es: "No se pudo abrir el paquete."))
        }
    }

    func closeEditor() {
        editor?.close()
        editor = nil
        phase = .configuring
        section = .recordings
        refreshRecordings()
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func toggleScreenPermission() {
        if isScreenPermissionOn {
            permissions.openScreenRecordingSettings()
        } else {
            permissions.activateScreenPermission()
        }
    }

    func toggleMicrophonePermission() async {
        guard !isMicrophonePermissionOn else { return }
        includeMicrophone = true
        _ = await permissions.requestMicrophoneAccess()
    }

    private var isCountdown: Bool {
        if case .countdown = phase { return true }
        return false
    }

    private func runCountdownThenCapture(target: CaptureTarget) async {
        let steps = countdown.values
        for value in steps {
            guard !Task.isCancelled else {
                await finishCancelledCountdown()
                return
            }
            phase = .countdown(value)
            countdownOverlay.show(value: value)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }

        guard !Task.isCancelled else {
            await finishCancelledCountdown()
            return
        }

        removeEscapeMonitor()
        countdownOverlay.hide()

        do {
            // Pequeña pausa para que WindowServer aplique exclusiones.
            try await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else {
                await finishCancelledCountdown()
                return
            }

            permissions.refresh()
            guard permissions.hasScreenAccess else {
                throw ScreenRecorderError.writerFailed(
                    L10n.t(
                        "Screen Recording permission was lost. Enable it in Settings and restart FlowRecorder.",
                        es: "Se perdió el permiso de Grabación de pantalla. Actívalo en Ajustes y reinicia FlowRecorder."
                    )
                )
            }

            let excluded = hud.excludedWindowNumbers + countdownOverlay.excludedWindowNumbers
            let url = try preferences.makeRecordingURL()
            try await recorder.start(
                target: target,
                fps: framerate.rawValue,
                resolution: resolution,
                outputURL: url,
                excludedWindowIDs: excluded,
                includeSystemAudio: includeSystemAudio,
                includeMicrophone: includeMicrophone
            )

            if includeWebcam {
                let camURL = Self.webcamURL(for: url)
                do {
                    let camOK = permissions.hasCameraAccess
                        ? true
                        : await permissions.requestCameraAccess()
                    if camOK {
                        try cameraCapture.start(to: camURL, device: nil)
                    }
                } catch {
                    // Screen capture continues even if webcam fails.
                    lastError = friendlyError(error, fallback: L10n.t("Webcam could not start.", es: "No se pudo iniciar la webcam."))
                }
            }

            let cursorURL = ProjectStore.cursorLogURL(for: url)
            cursorTracker.start(outputURL: cursorURL, captureRect: recorder.activeCaptureRect)

            recordingStartedAt = Date()
            accumulatedRecordingTime = 0
            isPaused = false
            phase = .recording
            hud.show(session: self)
            isBusy = false
            startPermissionWatch()
        } catch {
            cursorTracker.stop()
            _ = cameraCapture.stop()
            resetRecordingClock()
            stopPermissionWatch()
            hud.hide()
            hud.restoreStudio()
            phase = .configuring
            lastError = friendlyError(error, fallback: L10n.t("Could not start recording.", es: "No se pudo iniciar la grabación."))
            isBusy = false
        }
    }

    static func webcamURL(for screenURL: URL) -> URL {
        let base = screenURL.deletingPathExtension().lastPathComponent
        return screenURL.deletingLastPathComponent().appendingPathComponent("\(base)-cam.mov")
    }

    private func finishCancelledCountdown() async {
        removeEscapeMonitor()
        countdownOverlay.hide()
        if phase != .configuring && phase != .recording && !isSaved {
            phase = .configuring
            hud.restoreStudio()
            isBusy = false
        }
    }

    private var isSaved: Bool {
        if case .saved = phase { return true }
        return false
    }

    private func resetRecordingClock() {
        recordingStartedAt = nil
        pauseStartedAt = nil
        accumulatedRecordingTime = 0
        isPaused = false
    }

    private func installEscapeMonitor() {
        removeEscapeMonitor()
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Esc
                Task { @MainActor in
                    self?.cancelCountdown()
                }
                return nil
            }
            return event
        }
    }

    private func removeEscapeMonitor() {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
    }

    private func installDeviceObservers() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default

        observers.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.handleDisplayTopologyChange()
            }
        })

        observers.append(center.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                self?.handleMicrophoneDisconnected(note.object as? AVCaptureDevice)
            }
        })

        observers.append(center.addObserver(
            forName: AVCaptureDevice.wasConnectedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshMicrophones()
            }
        })
    }

    private func handleDisplayTopologyChange() async {
        await refreshCaptureSources()
        guard phase == .recording || isCountdown else { return }

        switch selectedSource {
        case .display:
            guard let selectedDisplayID,
                  displays.contains(where: { $0.id == selectedDisplayID })
            else {
                await abortForMissingDisplay()
                return
            }
        case .region:
            guard let region = selectedRegion,
                  displays.contains(where: { $0.id == region.displayID })
            else {
                await abortForMissingDisplay()
                return
            }
        case .window:
            break
        }
    }

    private func abortForMissingDisplay() async {
        if isCountdown {
            cancelCountdown()
            lastError = L10n.t("The selected display disconnected. Choose another and try again.", es: "La pantalla seleccionada se desconectó. Elige otra e intenta de nuevo.")
            return
        }
        await endSessionAbruptly(
            message: L10n.t("The recorded display disconnected. The session was stopped.", es: "La pantalla grabada se desconectó. La sesión se detuvo.")
        )
    }

    private func abortForLostScreenPermission() async {
        if isCountdown {
            cancelCountdown()
            lastError = L10n.t("Screen Recording permission was lost. Check System Settings.", es: "Se perdió el permiso de Grabación de pantalla. Revísalo en Ajustes del Sistema.")
            openPermissions()
            return
        }
        await endSessionAbruptly(
            message: L10n.t("Screen Recording permission was lost. The session was stopped.", es: "Se perdió el permiso de Grabación de pantalla. La sesión se detuvo.")
        )
        openPermissions()
    }

    private func abortForStreamFailure(_ message: String) async {
        guard phase == .recording || isCountdown else { return }
        await endSessionAbruptly(message: message)
    }

    private func endSessionAbruptly(message: String) async {
        stopPermissionWatch()
        countdownTask?.cancel()
        countdownTask = nil
        cursorTracker.stop()
        _ = cameraCapture.stop()
        if recorder.isActive {
            _ = try? await recorder.stop()
        }
        resetRecordingClock()
        removeEscapeMonitor()
        countdownOverlay.hide()
        hud.hide()
        hud.restoreStudio()
        phase = .configuring
        section = .videoSources
        lastError = message
        isBusy = false
        refreshRecordings()
    }

    private func startPermissionWatch() {
        stopPermissionWatch()
        permissionWatchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.permissions.refresh()
                if self.phase == .recording && !self.permissions.hasScreenAccess {
                    await self.abortForLostScreenPermission()
                    return
                }
            }
        }
    }

    private func stopPermissionWatch() {
        permissionWatchTask?.cancel()
        permissionWatchTask = nil
    }

    private func handleMicrophoneDisconnected(_ device: AVCaptureDevice?) {
        refreshMicrophones()
        guard includeMicrophone else { return }
        guard let device else { return }
        guard device.uniqueID == selectedMicrophoneID else { return }

        if phase == .recording {
            lastError = L10n.tf("Microphone “%@” disconnected. Video continues; mic audio may stop.", es: "El micrófono «%@» se desconectó. El video sigue; el audio del micrófono puede interrumpirse.", device.localizedName)
            hud.show(session: self)
        } else if isCountdown {
            lastError = L10n.t("The selected microphone disconnected during countdown.", es: "El micrófono seleccionado se desconectó durante la cuenta atrás.")
        } else {
            selectedMicrophoneID = microphones.first?.id
        }
    }

    private func friendlyError(_ error: Error, fallback: String) -> String {
        if let recorderError = error as? ScreenRecorderError {
            return recorderError.errorDescription ?? fallback
        }
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain {
            switch ns.code {
            case NSFileWriteNoPermissionError, NSFileReadNoPermissionError:
                return L10n.t("No permission to write to the output folder. Choose another in Preferences.", es: "Sin permiso para escribir en la carpeta de salida. Elige otra en Preferencias.")
            case NSFileNoSuchFileError:
                return L10n.t("Output folder not found. Check Preferences.", es: "No se encontró la carpeta de salida. Revisa Preferencias.")
            default:
                break
            }
        }
        let text = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? fallback : text
    }
}
