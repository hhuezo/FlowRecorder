import SwiftUI

enum AppTheme {
    // Estudio oscuro + acento azul
    static let background = Color(red: 0.059, green: 0.067, blue: 0.082) // #0F1115
    static let surface = Color(red: 0.067, green: 0.075, blue: 0.090) // #111317
    static let sidebar = Color(red: 0.035, green: 0.039, blue: 0.047) // #090A0C
    static let surfaceLowest = Color(red: 0.047, green: 0.055, blue: 0.071) // #0c0e12
    static let surfaceLow = Color(red: 0.102, green: 0.110, blue: 0.125) // #1a1c20
    static let surfaceContainer = Color(red: 0.118, green: 0.125, blue: 0.141) // #1e2024
    static let card = Color(red: 0.110, green: 0.110, blue: 0.118) // #1C1C1E
    static let surfaceHigh = Color(red: 0.157, green: 0.165, blue: 0.180) // #282a2e
    static let surfaceHighest = Color(red: 0.200, green: 0.208, blue: 0.224) // #333539
    static let surfaceBright = Color(red: 0.216, green: 0.224, blue: 0.243) // #37393e

    static let onSurface = Color(red: 0.886, green: 0.886, blue: 0.910) // #e2e2e8
    static let onSurfaceVariant = Color(red: 0.70, green: 0.72, blue: 0.76) // neutro, sin tinte violeta
    static let outline = Color.white.opacity(0.10)
    static let outlineStrong = Color.white.opacity(0.20)
    static let hairline = Color.white.opacity(0.05)

    /// Acento azul de la interfaz (#2563EB)
    static let accent = Color(red: 0.145, green: 0.388, blue: 0.922)
    static let accentSoft = Color(red: 0.145, green: 0.388, blue: 0.922).opacity(0.15)
    static let accentGlow = Color(red: 0.145, green: 0.388, blue: 0.922).opacity(0.22)
    static let onAccent = Color.white

    /// Alias de marca: todo el UI interactivo usa el mismo azul.
    static let primary = accent
    static let onPrimary = onAccent
    static let primaryContainer = accent
    static let onPrimaryContainer = onAccent
    static let primaryMuted = accentSoft
    static let primaryGlow = accentGlow

    static let secondary = Color(red: 0.784, green: 0.776, blue: 0.784) // #c8c6c8
    static let secondaryContainer = Color(red: 0.020, green: 0.690, blue: 0.275) // toggle ON verde sistema
    static let tertiaryContainer = accent
    static let onTertiaryContainer = onAccent

    static let recordingRed = Color(red: 0.937, green: 0.267, blue: 0.267) // #ef4444
    static let success = Color(red: 0.153, green: 0.788, blue: 0.247) // #27C93F
    static let warning = Color(red: 1.0, green: 0.741, blue: 0.180)

    static let radius: CGFloat = 12
    static let radiusSm: CGFloat = 8
    static let sidebarWidth: CGFloat = 260
    static let studioContentMaxWidth: CGFloat = 900
    static let windowWidth: CGFloat = 1020
    static let windowHeight: CGFloat = 700
    static let editorWindowWidth: CGFloat = 1180
    static let editorWindowHeight: CGFloat = 780
    static let editorMinWidth: CGFloat = 1100
    static let editorMinHeight: CGFloat = 640
    static let headerHeight: CGFloat = 56
    static let footerHeight: CGFloat = 72
}
