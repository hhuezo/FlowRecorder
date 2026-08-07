import AppKit
import SwiftUI

/// Overlay centrado 3-2-1 antes de capturar.
@MainActor
final class CountdownOverlayController {
    static let shared = CountdownOverlayController()

    private var panel: NSPanel?

    var excludedWindowNumbers: [CGWindowID] {
        guard let panel, panel.windowNumber > 0 else { return [] }
        return [CGWindowID(panel.windowNumber)]
    }

    func show(value: Int) {
        if panel == nil {
            let hosting = NSHostingView(rootView: CountdownOverlayView(value: value))
            hosting.frame = NSRect(origin: .zero, size: NSSize(width: 200, height: 200))

            let newPanel = NSPanel(
                contentRect: hosting.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            newPanel.isFloatingPanel = true
            newPanel.level = .statusBar
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            newPanel.isOpaque = false
            newPanel.backgroundColor = .clear
            newPanel.hasShadow = false
            newPanel.hidesOnDeactivate = false
            newPanel.becomesKeyOnlyIfNeeded = true
            newPanel.title = "FlowRecorder Countdown"
            newPanel.identifier = NSUserInterfaceItemIdentifier("FlowRecorder.countdown")
            newPanel.sharingType = .none
            newPanel.contentView = hosting
            panel = newPanel
        } else if let hosting = panel?.contentView as? NSHostingView<CountdownOverlayView> {
            hosting.rootView = CountdownOverlayView(value: value)
        }

        guard let panel else { return }
        let size = NSSize(width: 200, height: 200)
        panel.setContentSize(size)
        center(panel, size: size)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func center(_ panel: NSPanel, size: NSSize) {
        let screen = NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let x = frame.midX - size.width / 2
        let y = frame.midY - size.height / 2
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }
}
