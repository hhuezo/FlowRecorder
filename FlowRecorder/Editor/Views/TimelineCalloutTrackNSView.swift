import AppKit
import SwiftUI

enum TimelineOverlayLane: Equatable {
    case text
    case strokes
    case blur

    func includes(_ kind: CalloutKind) -> Bool {
        switch self {
        case .text: kind == .text
        case .strokes: kind.isStrokeStyle
        case .blur: kind == .blur
        }
    }
}

struct TimelineCalloutsRepresentable: NSViewRepresentable {
    @Bindable var editor: EditorSessionModel
    var pixelsPerSecond: CGFloat
    var timelineWidth: CGFloat
    var lane: TimelineOverlayLane

    func makeNSView(context: Context) -> TimelineCalloutsNSView {
        let view = TimelineCalloutsNSView()
        configure(view)
        return view
    }

    func updateNSView(_ nsView: TimelineCalloutsNSView, context: Context) {
        configure(nsView)
        nsView.frame.size = CGSize(width: timelineWidth, height: 28)
    }

    private func configure(_ view: TimelineCalloutsNSView) {
        view.pixelsPerSecond = pixelsPerSecond
        view.laneAccent = lane == .text
            ? NSColor(srgbRed: 0.45, green: 0.55, blue: 0.95, alpha: 1)
            : NSColor(srgbRed: 0.95, green: 0.72, blue: 0.2, alpha: 1)
        view.onSelect = { id, start in
            editor.selectedCalloutID = id
            editor.selectedZoomID = nil
            editor.seek(to: start)
            editor.pause()
            if let callout = editor.project.callouts.first(where: { $0.id == id }) {
                switch callout.kind {
                case .text:
                    editor.selectedTool = .text
                case .blur:
                    editor.selectedTool = .blur
                case .rectangle, .rounded, .circle, .arrow, .speechBubble:
                    editor.selectedTool = .shapes
                    editor.pendingCalloutKind = callout.kind
                }
            }
        }
        view.onTimingBegan = {
            editor.beginCalloutTimingEdit()
        }
        view.onTimingChanged = { id, start, end in
            editor.setCalloutTiming(id: id, start: start, end: end)
        }
        view.onTimingEnded = {
            editor.endCalloutTimingEdit()
        }
        // Avoid rewriting chip positions mid-drag (causes vibration).
        guard !view.isDragging else { return }
        let items = editor.project.callouts.filter { lane.includes($0.kind) }
        view.reload(callouts: items, selectedCalloutID: editor.selectedCalloutID)
    }
}

final class TimelineCalloutsNSView: NSView {
    enum DragKind {
        case move
        case trimLeading
        case trimTrailing
    }

    var pixelsPerSecond: CGFloat = 80
    var laneAccent: NSColor = NSColor(srgbRed: 0.95, green: 0.72, blue: 0.2, alpha: 1)
    var onSelect: ((UUID, TimeInterval) -> Void)?
    var onTimingBegan: (() -> Void)?
    var onTimingChanged: ((UUID, TimeInterval, TimeInterval) -> Void)?
    var onTimingEnded: (() -> Void)?

    private var callouts: [Callout] = []
    private var selectedCalloutID: UUID?
    private var dragID: UUID?
    private var dragKind: DragKind = .move
    private var dragStartPoint: CGPoint = .zero
    private var originStart: TimeInterval = 0
    private var originEnd: TimeInterval = 0
    private let handleWidth: CGFloat = 7
    private let chipHeight: CGFloat = 18

    var isDragging: Bool { dragID != nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func reload(callouts: [Callout], selectedCalloutID: UUID?) {
        guard dragID == nil else { return }
        self.callouts = callouts
        self.selectedCalloutID = selectedCalloutID
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 28)
    }

    override func resetCursorRects() {
        for callout in callouts {
            let rect = chipRect(callout)
            addCursorRect(rect, cursor: .openHand)
            addCursorRect(leadingHandle(rect), cursor: .resizeLeftRight)
            addCursorRect(trailingHandle(rect), cursor: .resizeLeftRight)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let lane = NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 2), xRadius: 4, yRadius: 4)
        NSColor(calibratedWhite: 0.16, alpha: 0.7).setFill()
        lane.fill()

        for callout in callouts.sorted(by: { $0.start < $1.start }) {
            drawChip(callout)
        }
    }

    private func drawChip(_ callout: Callout) {
        var rect = chipRect(callout)
        let isDragging = dragID == callout.id
        if isDragging {
            let dx = convert(window?.currentEvent?.locationInWindow ?? .zero, from: nil).x - dragStartPoint.x
            // Visual feedback uses live model values already updated during drag.
            _ = dx
            rect = chipRect(callout)
        }

        let selected = selectedCalloutID == callout.id || isDragging
        let fill = callout.kind == .text
            ? laneAccent.withAlphaComponent(selected ? 0.95 : 0.7)
            : nsColor(hex: callout.colorHex, alpha: selected ? 0.92 : 0.7)
        let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
        fill.setFill()
        path.fill()
        if selected {
            NSColor(srgbRed: 0.145, green: 0.388, blue: 0.922, alpha: 1).setStroke()
            path.lineWidth = 1.5
            path.stroke()
        }

        NSColor.white.withAlphaComponent(selected ? 0.95 : 0.55).setFill()
        NSBezierPath(roundedRect: leadingHandle(rect), xRadius: 2, yRadius: 2).fill()
        NSBezierPath(roundedRect: trailingHandle(rect), xRadius: 2, yRadius: 2).fill()

        if rect.width > 22 {
            let symbol = symbolName(for: callout.kind) as NSString
            // Fallback text mark when SF Symbol drawing is inconvenient in AppKit draw.
            let mark: NSString = {
                switch callout.kind {
                case .text: return "T"
                case .rectangle: return "□"
                case .rounded: return "▢"
                case .circle: return "○"
                case .arrow: return "→"
                case .speechBubble: return "B"
                case .blur: return "◌"
                }
            }()
            mark.draw(
                at: NSPoint(x: rect.midX - 5, y: rect.midY - 7),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .bold),
                    .foregroundColor: NSColor.white
                ]
            )
            _ = symbol
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = hitTest(at: point) else {
            dragID = nil
            return
        }

        selectedCalloutID = hit.callout.id
        onSelect?(hit.callout.id, hit.callout.start)

        dragID = hit.callout.id
        dragKind = hit.kind
        dragStartPoint = point
        originStart = hit.callout.start
        originEnd = hit.callout.end
        onTimingBegan?()

        if hit.kind == .move {
            NSCursor.closedHand.push()
        } else {
            NSCursor.resizeLeftRight.push()
        }
        needsDisplay = true

        var keepTracking = true
        while keepTracking {
            guard let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) else { break }
            switch next.type {
            case .leftMouseDragged:
                let p = convert(next.locationInWindow, from: nil)
                let delta = TimeInterval((p.x - dragStartPoint.x) / pixelsPerSecond)
                // Update only the local chip during drag (commit to model on mouse up).
                if let index = callouts.firstIndex(where: { $0.id == hit.callout.id }) {
                    let minDuration: TimeInterval = 0.15
                    switch dragKind {
                    case .move:
                        let duration = originEnd - originStart
                        let newStart = max(0, originStart + delta)
                        callouts[index].start = newStart
                        callouts[index].end = newStart + duration
                    case .trimLeading:
                        callouts[index].start = min(max(0, originStart + delta), originEnd - minDuration)
                        callouts[index].end = originEnd
                    case .trimTrailing:
                        callouts[index].start = originStart
                        callouts[index].end = max(originStart + minDuration, originEnd + delta)
                    }
                }
                needsDisplay = true
            case .leftMouseUp:
                if let index = callouts.firstIndex(where: { $0.id == hit.callout.id }) {
                    let item = callouts[index]
                    onTimingChanged?(item.id, item.start, item.end)
                }
                onTimingEnded?()
                keepTracking = false
            default:
                keepTracking = false
            }
        }

        NSCursor.pop()
        dragID = nil
        needsDisplay = true
    }

    private struct Hit {
        var callout: Callout
        var kind: DragKind
    }

    private func hitTest(at point: CGPoint) -> Hit? {
        for callout in callouts.sorted(by: { $0.start < $1.start }).reversed() {
            let rect = chipRect(callout)
            if trailingHandle(rect).insetBy(dx: -2, dy: 0).contains(point) {
                return Hit(callout: callout, kind: .trimTrailing)
            }
            if leadingHandle(rect).insetBy(dx: -2, dy: 0).contains(point) {
                return Hit(callout: callout, kind: .trimLeading)
            }
            if rect.contains(point) {
                return Hit(callout: callout, kind: .move)
            }
        }
        return nil
    }

    private func chipRect(_ callout: Callout) -> NSRect {
        let x = CGFloat(callout.start) * pixelsPerSecond
        let w = max(CGFloat(callout.duration) * pixelsPerSecond, 20)
        let y = (bounds.height - chipHeight) / 2
        return NSRect(x: x, y: y, width: w, height: chipHeight)
    }

    private func leadingHandle(_ rect: NSRect) -> NSRect {
        NSRect(x: rect.minX, y: rect.minY + 2, width: handleWidth, height: rect.height - 4)
    }

    private func trailingHandle(_ rect: NSRect) -> NSRect {
        NSRect(x: rect.maxX - handleWidth, y: rect.minY + 2, width: handleWidth, height: rect.height - 4)
    }

    private func symbolName(for kind: CalloutKind) -> String {
        kind.systemImage
    }

    private func nsColor(hex: String, alpha: CGFloat) -> NSColor {
        let cg = EditorColor.cgColor(hex: hex, alpha: Double(alpha))
        return NSColor(cgColor: cg) ?? .systemYellow
    }
}
