import Foundation

enum StudioSection: String, CaseIterable, Identifiable {
    case videoSources
    case audioInputs
    case presets
    case permissions
    case recordings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .videoSources: L10n.t("Video Sources", es: "Fuentes de video")
        case .audioInputs: L10n.t("Audio Inputs", es: "Entradas de audio")
        case .presets: L10n.t("Preferences", es: "Preferencias")
        case .permissions: L10n.t("Permissions", es: "Permisos")
        case .recordings: L10n.t("Recordings", es: "Grabaciones")
        }
    }

    var systemImage: String {
        switch self {
        case .videoSources: "display"
        case .audioInputs: "mic.fill"
        case .presets: "slider.horizontal.3"
        case .permissions: "lock.shield"
        case .recordings: "folder"
        }
    }

    var isSetupItem: Bool {
        switch self {
        case .videoSources, .audioInputs, .presets: true
        case .permissions, .recordings: false
        }
    }

    var isSystemItem: Bool {
        self == .permissions
    }
}

enum CaptureSourceKind: String, CaseIterable, Identifiable {
    case display
    case window
    case region

    var id: String { rawValue }

    var title: String {
        switch self {
        case .display: L10n.t("Display", es: "Pantalla")
        case .window: L10n.t("Specific window", es: "Ventana específica")
        case .region: L10n.t("Custom region", es: "Región personalizada")
        }
    }

    var subtitle: String {
        switch self {
        case .display: L10n.t("Full screen capture", es: "Captura de pantalla completa")
        case .window: L10n.t("Capture a single app", es: "Captura una sola aplicación")
        case .region: L10n.t("Draw a selection area", es: "Dibuja un área de selección")
        }
    }

    var systemImage: String {
        switch self {
        case .display: "desktopcomputer"
        case .window: "macwindow"
        case .region: "crop"
        }
    }
}

enum OutputResolution: String, CaseIterable, Identifiable {
    case native
    case p1080
    case p720

    var id: String { rawValue }

    var label: String {
        switch self {
        case .native: L10n.t("Native", es: "Nativa")
        case .p1080: "1080p (1920×1080)"
        case .p720: "720p (1280×720)"
        }
    }

    static func fromStored(_ raw: String) -> OutputResolution? {
        if let value = OutputResolution(rawValue: raw) { return value }
        // Migrate older Spanish/display labels.
        switch raw {
        case "Nativa", "Native": return .native
        case "1080p (1920×1080)": return .p1080
        case "720p (1280×720)": return .p720
        default: return nil
        }
    }
}

enum OutputFramerate: Int, CaseIterable, Identifiable {
    case fps60 = 60
    case fps30 = 30

    var id: Int { rawValue }
    var label: String { "\(rawValue) FPS" }
}
