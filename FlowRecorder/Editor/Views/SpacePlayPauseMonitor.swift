import AppKit
import SwiftUI

/// Handles Space for play/pause in the editor, ignoring it while typing in text fields.
struct SpacePlayPauseMonitor: NSViewRepresentable {
    var onSpace: () -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.onSpace = onSpace
        context.coordinator.install()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onSpace = onSpace
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        var onSpace: (() -> Void)?
        private var monitor: Any?

        func install() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                // Space key
                guard event.keyCode == 49 else { return event }
                if event.modifierFlags.contains(.command)
                    || event.modifierFlags.contains(.option)
                    || event.modifierFlags.contains(.control)
                {
                    return event
                }
                if self.isEditingText {
                    return event
                }
                self.onSpace?()
                return nil // consume
            }
        }

        func remove() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private var isEditingText: Bool {
            guard let responder = NSApp.keyWindow?.firstResponder else { return false }
            if responder is NSTextView || responder is NSTextField { return true }
            if let view = responder as? NSView {
                return view is NSTextView || view is NSTextField
            }
            // Field editor used by SwiftUI TextField
            let name = String(describing: type(of: responder))
            return name.contains("Text") || name.contains("FieldEditor")
        }

        deinit {
            remove()
        }
    }
}
