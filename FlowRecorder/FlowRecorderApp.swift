//
//  FlowRecorderApp.swift
//  FlowRecorder
//

import AppKit
import SwiftUI

@main
struct FlowRecorderApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: AppTheme.windowWidth, height: AppTheme.windowHeight)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .help) {
                Button(L10n.t("Permissions guide…", es: "Guía de permisos…")) {
                    showPermissionsGuide()
                }
                Button(L10n.t("Open recordings folder", es: "Abrir carpeta de grabaciones")) {
                    let folder = PreferencesStore.shared.outputFolderURL
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(folder)
                }
            }
        }
    }

    private func showPermissionsGuide() {
        let alert = NSAlert()
        alert.messageText = L10n.t("FlowRecorder Permissions", es: "Permisos de FlowRecorder")
        alert.informativeText = L10n.t(
            """
            1. Settings → Privacy & Security → Screen Recording → enable FlowRecorder.
            2. Quit the app completely and open it again (in Xcode: Stop, then Run).
            3. Microphone: grant when recording, or in Settings → Microphone.

            Sign with Apple Development (not ad-hoc) so the permission persists across builds.
            """,
            es: """
            1. Ajustes → Privacidad y seguridad → Grabación de pantalla → activa FlowRecorder.
            2. Cierra la app y vuelve a abrirla (en Xcode: Stop y luego Run).
            3. Micrófono: concédelo al grabar o en Ajustes → Micrófono.

            Firma con Apple Development (no ad-hoc) para que el permiso se conserve entre builds.
            """
        )
        alert.alertStyle = .informational
        alert.addButton(withTitle: L10n.t("Open Screen Recording Settings", es: "Abrir Ajustes de pantalla"))
        alert.addButton(withTitle: L10n.t("Close", es: "Cerrar"))
        if alert.runModal() == .alertFirstButtonReturn {
            PermissionManager().openScreenRecordingSettings()
        }
    }
}
