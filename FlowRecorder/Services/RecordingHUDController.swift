import AppKit
import SwiftUI

/// Panel flotante de grabación, fuera de la captura de pantalla.
@MainActor
final class RecordingHUDController {
    static let shared = RecordingHUDController()

    private var panel: NSPanel?
    private(set) weak var studioWindow: NSWindow?

    var excludedWindowNumbers: [CGWindowID] {
        var ids: [CGWindowID] = []
        if let panel, panel.windowNumber > 0 {
            ids.append(CGWindowID(panel.windowNumber))
        }
        if let studioWindow, studioWindow.windowNumber > 0 {
            ids.append(CGWindowID(studioWindow.windowNumber))
        }
        return ids
    }

    func attachStudioWindow(_ window: NSWindow) {
        studioWindow = window
        window.identifier = NSUserInterfaceItemIdentifier("FlowRecorder.studio")
    }

    func show(session: AppSessionModel) {
        if panel == nil {
            let hosting = NSHostingView(rootView: RecordingHUDView(session: session))
            hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)

            let newPanel = NSPanel(
                contentRect: hosting.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            newPanel.isFloatingPanel = true
            newPanel.level = .floating
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            newPanel.isOpaque = false
            newPanel.backgroundColor = .clear
            newPanel.hasShadow = false
            newPanel.hidesOnDeactivate = false
            newPanel.becomesKeyOnlyIfNeeded = true
            newPanel.title = "FlowRecorder HUD"
            newPanel.identifier = NSUserInterfaceItemIdentifier("FlowRecorder.hud")
            // Evita que APIs de captura compartan esta ventana.
            newPanel.sharingType = .none
            newPanel.contentView = hosting
            panel = newPanel
        } else if let hosting = panel?.contentView as? NSHostingView<RecordingHUDView> {
            hosting.rootView = RecordingHUDView(session: session)
        }

        guard let panel else { return }

        let size = (panel.contentView as? NSHostingView<RecordingHUDView>)?.fittingSize
            ?? NSSize(width: 560, height: 56)
        panel.setContentSize(size)
        position(panel, size: size)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    func minimizeStudio() {
        studioWindow?.miniaturize(nil)
    }

    func restoreStudio() {
        guard let studioWindow else {
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        if studioWindow.isMiniaturized {
            studioWindow.deminiaturize(nil)
        }
        studioWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func position(_ panel: NSPanel, size: NSSize) {
        let screen = studioWindow?.screen ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let x = visible.midX - size.width / 2
        let y = visible.minY + 28
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }
}
