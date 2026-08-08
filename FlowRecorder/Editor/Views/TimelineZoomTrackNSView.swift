import AppKit
import SwiftUI

struct TimelineZoomsRepresentable: NSViewRepresentable {
    @Bindable var editor: EditorSessionModel
    var pixelsPerSecond: CGFloat
    var timelineWidth: CGFloat

    func makeNSView(context: Context) -> TimelineZoomsNSView {
        let view = TimelineZoomsNSView()
        configure(view)
        return view
    }

    func updateNSView(_ nsView: TimelineZoomsNSView, context: Context) {
        configure(nsView)
        nsView.frame.size = CGSize(width: timelineWidth, height: 28)
    }

    private func configure(_ view: TimelineZoomsNSView) {
        view.pixelsPerSecond = pixelsPerSecond
        view.onSelect = { id, start in
            editor.selectZoom(id)
            editor.seek(to: start)
            editor.pause()
        }
        view.onTimingBegan = {
            editor.beginZoomTimingEdit()
        }
        view.onTimingChanged = { id, start, end in
            editor.setZoomTiming(id: id, start: start, end: end)
        }
        view.onTimingEnded = {
            editor.endZoomTimingEdit()
        }
        guard !view.isDragging else { return }
        view.reload(zooms: editor.project.zoomKeyframes, selectedZoomID: editor.selectedZoomID)
    }
}

final class TimelineZoomsNSView: NSView {
    enum DragKind {
        case move
        case trimLeading
        case trimTrailing
    }

    var pixelsPerSecond: CGFloat = 80
    var onSelect: ((UUID, TimeInterval) -> Void)?
    var onTimingBegan: (() -> Void)?
    var onTimingChanged: ((UUID, TimeInterval, TimeInterval) -> Void)?
    var onTimingEnded: (() -> Void)?

    private var zooms: [ZoomKeyframe] = []
    private var selectedZoomID: UUID?
    private var dragID: UUID?
    private var dragKind: DragKind = .move
    private var dragStartPoint: CGPoint = .zero
    private var originStart: TimeInterval = 0
    private var originEnd: TimeInterval = 0
    private let handleWidth: CGFloat = 7
    private let chipHeight: CGFloat = 18
    private let accent = NSColor(srgbRed: 0.95, green: 0.62, blue: 0.18, alpha: 1)

    var isDragging: Bool { dragID != nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func reload(zooms: [ZoomKeyframe], selectedZoomID: UUID?) {
        guard dragID == nil else { return }
        self.zooms = zooms
        self.selectedZoomID = selectedZoomID
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 28)
    }

    override func resetCursorRects() {
        for zoom in zooms {
            let rect = chipRect(zoom)
            addCursorRect(rect, cursor: .openHand)
            addCursorRect(leadingHandle(rect), cursor: .resizeLeftRight)
            addCursorRect(trailingHandle(rect), cursor: .resizeLeftRight)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let lane = NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 2), xRadius: 4, yRadius: 4)
        NSColor(calibratedWhite: 0.16, alpha: 0.7).setFill()
        lane.fill()

        for zoom in zooms.sorted(by: { $0.start < $1.start }) {
            drawChip(zoom)
        }
    }

    private func drawChip(_ zoom: ZoomKeyframe) {
        let rect = chipRect(zoom)
        let selected = selectedZoomID == zoom.id || dragID == zoom.id
        let fill = accent.withAlphaComponent(selected ? 0.95 : 0.7)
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
            let mark: NSString = "Z"
            mark.draw(
                at: NSPoint(x: rect.midX - 5, y: rect.midY - 7),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .bold),
                    .foregroundColor: NSColor.white
                ]
            )
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = hitTest(at: point) else {
            dragID = nil
            return
        }

        // Mark dragging before onSelect so SwiftUI reload won't stomp local chip state.
        dragID = hit.zoom.id
        dragKind = hit.kind
        dragStartPoint = point
        originStart = hit.zoom.start
        originEnd = hit.zoom.end
        selectedZoomID = hit.zoom.id
        onSelect?(hit.zoom.id, hit.zoom.start)
        needsDisplay = true

        if hit.kind == .move {
            NSCursor.closedHand.push()
        } else {
            NSCursor.resizeLeftRight.push()
        }

        var didDrag = false
        var timingBegan = false
        var keepTracking = true
        while keepTracking {
            guard let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) else { break }
            switch next.type {
            case .leftMouseDragged:
                let p = convert(next.locationInWindow, from: nil)
                let delta = TimeInterval((p.x - dragStartPoint.x) / pixelsPerSecond)
                if abs(delta) < 0.001, !didDrag { continue }
                if !timingBegan {
                    onTimingBegan?()
                    timingBegan = true
                }
                didDrag = true
                if let index = zooms.firstIndex(where: { $0.id == hit.zoom.id }) {
                    let minDuration: TimeInterval = 0.15
                    switch dragKind {
                    case .move:
                        let duration = originEnd - originStart
                        let newStart = max(0, originStart + delta)
                        zooms[index].start = newStart
                        zooms[index].end = newStart + duration
                    case .trimLeading:
                        zooms[index].start = min(max(0, originStart + delta), originEnd - minDuration)
                        zooms[index].end = originEnd
                    case .trimTrailing:
                        zooms[index].start = originStart
                        zooms[index].end = max(originStart + minDuration, originEnd + delta)
                    }
                }
                needsDisplay = true
            case .leftMouseUp:
                if didDrag, let index = zooms.firstIndex(where: { $0.id == hit.zoom.id }) {
                    let item = zooms[index]
                    onTimingChanged?(item.id, item.start, item.end)
                    onTimingEnded?()
                }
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
        var zoom: ZoomKeyframe
        var kind: DragKind
    }

    private func hitTest(at point: CGPoint) -> Hit? {
        for zoom in zooms.sorted(by: { $0.start < $1.start }).reversed() {
            let rect = chipRect(zoom)
            if trailingHandle(rect).insetBy(dx: -2, dy: 0).contains(point) {
                return Hit(zoom: zoom, kind: .trimTrailing)
            }
            if leadingHandle(rect).insetBy(dx: -2, dy: 0).contains(point) {
                return Hit(zoom: zoom, kind: .trimLeading)
            }
            if rect.contains(point) {
                return Hit(zoom: zoom, kind: .move)
            }
        }
        return nil
    }

    private func chipRect(_ zoom: ZoomKeyframe) -> NSRect {
        let x = CGFloat(zoom.start) * pixelsPerSecond
        let w = max(CGFloat(zoom.duration) * pixelsPerSecond, 20)
        let y = (bounds.height - chipHeight) / 2
        return NSRect(x: x, y: y, width: w, height: chipHeight)
    }

    private func leadingHandle(_ rect: NSRect) -> NSRect {
        NSRect(x: rect.minX, y: rect.minY + 2, width: handleWidth, height: rect.height - 4)
    }

    private func trailingHandle(_ rect: NSRect) -> NSRect {
        NSRect(x: rect.maxX - handleWidth, y: rect.minY + 2, width: handleWidth, height: rect.height - 4)
    }
}
