import AppKit
import AVFoundation
import CoreGraphics
import Darwin

/// Gestiona permisos de micrófono y grabación de pantalla.
@Observable
@MainActor
final class PermissionManager {
    enum ScreenStatus: Equatable {
        case notGranted
        case grantedNeedsRelaunch
        case granted
    }

    enum MicrophoneStatus: Equatable {
        case undetermined
        case granted
        case denied
    }

    enum CameraStatus: Equatable {
        case undetermined
        case granted
        case denied
    }

    private(set) var screenStatus: ScreenStatus = .notGranted
    private(set) var microphoneStatus: MicrophoneStatus = .undetermined
    private(set) var cameraStatus: CameraStatus = .undetermined
    private(set) var lastScreenCheckDetail = ""
    private(set) var bundlePath = ""
    private(set) var isRunningUnderDebugger = false

    var hasScreenAccess: Bool { screenStatus == .granted }
    var hasMicrophoneAccess: Bool { microphoneStatus == .granted }
    var hasCameraAccess: Bool { cameraStatus == .granted }
    var screenNeedsRelaunch: Bool { screenStatus == .grantedNeedsRelaunch }

    private var sawScreenDeniedThisLaunch: Bool

    init() {
        isRunningUnderDebugger = Self.debuggerAttached()
        bundlePath = Bundle.main.bundlePath
        let preflight = CGPreflightScreenCaptureAccess()
        sawScreenDeniedThisLaunch = !preflight
        applyPreflight(preflight)
        refreshMicrophonePermission()
        refreshCameraPermission()
    }

    /// Solo lectura. No muestra diálogos.
    func refresh() {
        isRunningUnderDebugger = Self.debuggerAttached()
        bundlePath = Bundle.main.bundlePath
        applyPreflight(CGPreflightScreenCaptureAccess())
        refreshMicrophonePermission()
        refreshCameraPermission()
    }

    func requestMicrophoneAccess() async -> Bool {
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        microphoneStatus = granted ? .granted : .denied
        return granted
    }

    func requestCameraAccess() async -> Bool {
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        cameraStatus = granted ? .granted : .denied
        return granted
    }

    /// Una sola acción explícita del usuario: registra la app en TCC y abre Ajustes.
    func activateScreenPermission() {
        _ = CGRequestScreenCaptureAccess()
        refresh()

        if screenStatus == .granted {
            return
        }

        if CGPreflightScreenCaptureAccess() {
            screenStatus = .grantedNeedsRelaunch
            lastScreenCheckDetail = isRunningUnderDebugger
                ? L10n.t("Permission OK — in Xcode press Stop, then Run", es: "Permiso OK — en Xcode pulsa Stop y luego Run")
                : L10n.t("New permission — restart the app", es: "Permiso nuevo — reinicia la app")
            return
        }

        openScreenRecordingSettings()
        lastScreenCheckDetail = isRunningUnderDebugger
            ? L10n.t("Enable FlowRecorder in Settings, then Stop + Run in Xcode", es: "Activa FlowRecorder en Ajustes, luego Stop + Run en Xcode")
            : L10n.t("Enable FlowRecorder in Settings (blue) and restart", es: "Activa FlowRecorder en Ajustes (azul) y reinicia")
    }

    func openScreenRecordingSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
            "x-apple.systempreferences:com.apple.Settings.PrivacySecurity.extension?Privacy_ScreenCapture",
        ]
        for candidate in candidates {
            if let url = URL(string: candidate), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    /// Desde Xcode no se puede “reiniciar” bien: el depurador interpreta SIGTERM como crash.
    func relaunchApp() {
        if isRunningUnderDebugger || Self.debuggerAttached() {
            // Solo cerrar esta sesión; el usuario debe pulsar Run otra vez.
            NSApp.terminate(nil)
            return
        }

        let appURL = Bundle.main.bundleURL
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        // -n nueva instancia, -W no; pequeño delay vía shell para que este proceso termine primero
        task.arguments = ["-n", appURL.path]
        try? task.run()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NSApp.terminate(nil)
        }
    }

    private func applyPreflight(_ preflight: Bool) {
        if preflight {
            if sawScreenDeniedThisLaunch {
                screenStatus = .grantedNeedsRelaunch
                lastScreenCheckDetail = isRunningUnderDebugger
                    ? L10n.t("Permission OK — Stop and Run in Xcode", es: "Permiso OK — Stop y Run en Xcode")
                    : L10n.t("Permission OK — restart the app", es: "Permiso OK — reinicia la app")
            } else {
                screenStatus = .granted
                lastScreenCheckDetail = L10n.t("Screen: OK", es: "Pantalla: OK")
            }
        } else {
            sawScreenDeniedThisLaunch = true
            screenStatus = .notGranted
            lastScreenCheckDetail = L10n.t("Screen: no permission in this process", es: "Pantalla: sin permiso en este proceso")
        }
    }

    private func refreshMicrophonePermission() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            microphoneStatus = .granted
        case .denied, .restricted:
            microphoneStatus = .denied
        case .notDetermined:
            microphoneStatus = .undetermined
        @unknown default:
            microphoneStatus = .undetermined
        }
    }

    private func refreshCameraPermission() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraStatus = .granted
        case .denied, .restricted:
            cameraStatus = .denied
        case .notDetermined:
            cameraStatus = .undetermined
        @unknown default:
            cameraStatus = .undetermined
        }
    }

    private static func debuggerAttached() -> Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        let result = sysctl(&mib, u_int(mib.count), &info, &size, nil, 0)
        return result == 0 && (info.kp_proc.p_flag & P_TRACED) != 0
    }
}
