import AppKit
import Foundation

/// Ajusta el NSWindow del estudio al entrar/salir del editor.
enum StudioWindowController {
    private static weak var window: NSWindow?
    private static var studioFrameBeforeEditor: NSRect?

    static func attach(_ window: NSWindow) {
        self.window = window
    }

    static func applyStudioLayout() {
        guard let window else { return }
        window.styleMask.insert(.resizable)
        window.minSize = NSSize(width: AppTheme.windowWidth, height: AppTheme.windowHeight)
        if let saved = studioFrameBeforeEditor {
            window.setFrame(saved, display: true, animate: true)
            studioFrameBeforeEditor = nil
        } else {
            var frame = window.frame
            frame.size = NSSize(width: AppTheme.windowWidth, height: AppTheme.windowHeight)
            if let screen = window.screen ?? NSScreen.main {
                frame.origin.x = screen.visibleFrame.midX - frame.width / 2
                frame.origin.y = screen.visibleFrame.midY - frame.height / 2
            }
            window.setFrame(frame, display: true, animate: true)
        }
    }

    static func applyEditorLayout(maximize: Bool = true) {
        guard let window else { return }
        window.styleMask.insert(.resizable)
        window.minSize = NSSize(width: AppTheme.editorMinWidth, height: AppTheme.editorMinHeight)

        if studioFrameBeforeEditor == nil {
            studioFrameBeforeEditor = window.frame
        }

        guard maximize else { return }

        if let screen = window.screen ?? NSScreen.main {
            // Fill the visible screen (true maximize without entering macOS fullscreen Space).
            window.setFrame(screen.visibleFrame, display: true, animate: true)
        } else {
            window.zoom(nil)
        }
    }

    static func toggleZoom() {
        guard let window else { return }
        if window.frame == (window.screen ?? NSScreen.main)?.visibleFrame {
            if let saved = studioFrameBeforeEditor {
                // Keep a comfortable editor size, not necessarily the tiny studio frame.
                var frame = saved
                frame.size = NSSize(
                    width: max(saved.width, AppTheme.editorWindowWidth),
                    height: max(saved.height, AppTheme.editorWindowHeight)
                )
                window.setFrame(frame, display: true, animate: true)
            } else {
                window.zoom(nil)
            }
        } else if let screen = window.screen ?? NSScreen.main {
            window.setFrame(screen.visibleFrame, display: true, animate: true)
        } else {
            window.zoom(nil)
        }
    }
}
