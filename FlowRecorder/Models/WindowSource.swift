import CoreGraphics
import Foundation

struct WindowSource: Identifiable, Hashable, Sendable {
    let id: CGWindowID
    let title: String
    let appName: String
    let bundleIdentifier: String?
    let width: Int
    let height: Int

    var displayTitle: String {
        title.isEmpty ? appName : title
    }

    var subtitle: String {
        appName
    }
}

struct AppSource: Identifiable, Hashable, Sendable {
    /// Bundle identifier (estable para seleccionar/capturar).
    var id: String { bundleIdentifier }
    let bundleIdentifier: String
    let name: String
    let processID: pid_t
    let windowCount: Int

    var subtitle: String {
        L10n.t("Application", es: "Aplicación")
    }
}

struct CaptureRegion: Hashable, Sendable {
    let displayID: CGDirectDisplayID
    /// Rectángulo en puntos, origen arriba-izquierda relativo a la pantalla.
    let rect: CGRect

    var subtitle: String {
        "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))"
    }
}

enum CaptureTarget: Sendable {
    case display(CGDirectDisplayID)
    /// fallbackBundle: si SCK no expone la ventana (p. ej. Chrome), captura la app.
    case window(id: CGWindowID, fallbackBundle: String?)
    /// Captura todas las ventanas de una app (fiable con Chrome).
    case application(bundleIdentifier: String)
    case region(CaptureRegion)
}
