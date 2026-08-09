import AppKit
import SwiftUI

struct TimelineLanesRepresentable: NSViewRepresentable {
    @Bindable var editor: EditorSessionModel
    var pixelsPerSecond: CGFloat
    var trackHeight: CGFloat
    var trackSpacing: CGFloat
    var timelineWidth: CGFloat

    func makeNSView(context: Context) -> TimelineLanesNSView {
        let view = TimelineLanesNSView()
        configure(view)
        return view
    }

    func updateNSView(_ nsView: TimelineLanesNSView, context: Context) {
        configure(nsView)
        let lanes = CGFloat(max(editor.visibleTracks.count, 1))
        let height = lanes * trackHeight + max(0, lanes - 1) * trackSpacing
        nsView.frame.size = CGSize(width: timelineWidth, height: height)
    }

    private func configure(_ view: TimelineLanesNSView) {
        view.pixelsPerSecond = pixelsPerSecond
        view.trackHeight = trackHeight
        view.trackSpacing = trackSpacing
        view.onSelectClip = { clipID, trackID, time in
            editor.selectedClipID = clipID
            editor.selectedZoomID = nil
            editor.selectedCalloutID = nil
            editor.selectedTransitionID = nil
            editor.selectedTrackID = trackID
            editor.seek(to: time)
            editor.pause()
        }
        view.onRelocateClip = { clipID, trackID, dropTime in
            editor.relocateClip(id: clipID, toTrackID: trackID, timelineStart: dropTime)
        }
        view.onTrimClip = { clipID, edge, delta in
            editor.trimClip(
                id: clipID,
                edge: edge == .leading ? .leading : .trailing,
                deltaSeconds: delta
            )
        }
        view.onSelectCallout = { id, start in
            editor.selectedCalloutID = id
            editor.selectedZoomID = nil
            editor.selectedTransitionID = nil
            editor.selectedClipID = nil
            if let callout = editor.project.callouts.first(where: { $0.id == id }) {
                editor.selectedTrackID = callout.trackID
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
            editor.seek(to: start)
            editor.pause()
        }
        view.onSelectZoom = { id, start in
            editor.selectZoom(id)
            editor.selectedClipID = nil
            editor.selectedTransitionID = nil
            if let zoom = editor.project.zoomKeyframes.first(where: { $0.id == id }) {
                editor.selectedTrackID = zoom.trackID
            }
            editor.seek(to: start)
            editor.pause()
        }
        view.onSelectTransition = { id, cutTime in
            editor.selectTransition(id)
            editor.seek(to: cutTime)
            editor.pause()
        }
        view.onOverlayTimingBegan = { isZoom in
            if isZoom {
                editor.beginZoomTimingEdit()
            } else {
                editor.beginCalloutTimingEdit()
            }
        }
        view.onRelocateCallout = { id, trackID, start, end in
            editor.relocateCallout(id: id, toTrackID: trackID, start: start, end: end)
        }
        view.onRelocateZoom = { id, trackID, start, end in
            editor.relocateZoom(id: id, toTrackID: trackID, start: start, end: end)
        }
        view.onOverlayTimingEnded = { isZoom in
            if isZoom {
                editor.endZoomTimingEdit()
            } else {
                editor.endCalloutTimingEdit()
            }
        }
        guard !view.isDragging else { return }
        view.reload(
            tracks: editor.visibleTracks,
            callouts: editor.project.callouts,
            zooms: editor.project.zoomKeyframes,
            transitions: editor.project.transitions,
            selectedClipID: editor.selectedClipID,
            selectedCalloutID: editor.selectedCalloutID,
            selectedZoomID: editor.selectedZoomID,
            selectedTransitionID: editor.selectedTransitionID,
            selectedTrackID: editor.selectedTrackID
        )
    }
}

final class TimelineLanesNSView: NSView {
    enum DragKind {
        case move
        case trimLeading
        case trimTrailing
    }

    enum TrimEdge {
        case leading
        case trailing
    }

    enum ItemKind {
        case clip
        case callout
        case zoom
        case transition
    }

    var pixelsPerSecond: CGFloat = 80
    var trackHeight: CGFloat = 34
    var trackSpacing: CGFloat = 4

    var onSelectClip: ((UUID, UUID, TimeInterval) -> Void)?
    var onRelocateClip: ((UUID, UUID, TimeInterval) -> Void)?
    var onTrimClip: ((UUID, TrimEdge, TimeInterval) -> Void)?
    var onSelectCallout: ((UUID, TimeInterval) -> Void)?
    var onSelectZoom: ((UUID, TimeInterval) -> Void)?
    var onSelectTransition: ((UUID, TimeInterval) -> Void)?
    var onOverlayTimingBegan: ((Bool) -> Void)?
    var onRelocateCallout: ((UUID, UUID, TimeInterval, TimeInterval) -> Void)?
    var onRelocateZoom: ((UUID, UUID, TimeInterval, TimeInterval) -> Void)?
    var onOverlayTimingEnded: ((Bool) -> Void)?

    private var tracks: [TimelineTrack] = []
    private var callouts: [Callout] = []
    private var zooms: [ZoomKeyframe] = []
    private var transitions: [ClipTransition] = []
    private var selectedClipID: UUID?
    private var selectedCalloutID: UUID?
    private var selectedZoomID: UUID?
    private var selectedTransitionID: UUID?
    private var selectedTrackID: UUID?

    private var dragItemKind: ItemKind?
    private var dragItemID: UUID?
    private var dragSourceTrackID: UUID?
    private var dragKind: DragKind = .move
    private var dragStartPoint: CGPoint = .zero
    private var dragTranslation: CGPoint = .zero
    private var dropTrackIndex: Int?
    private var originStart: TimeInterval = 0
    private var originEnd: TimeInterval = 0
    private var overlayTimingBegan = false
    private let handleWidth: CGFloat = 8

    var isDragging: Bool { dragItemID != nil }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    func reload(
        tracks: [TimelineTrack],
        callouts: [Callout],
        zooms: [ZoomKeyframe],
        transitions: [ClipTransition],
        selectedClipID: UUID?,
        selectedCalloutID: UUID?,
        selectedZoomID: UUID?,
        selectedTransitionID: UUID?,
        selectedTrackID: UUID?
    ) {
        guard dragItemID == nil else { return }
        self.tracks = tracks
        self.callouts = callouts
        self.zooms = zooms
        self.transitions = transitions
        self.selectedClipID = selectedClipID
        self.selectedCalloutID = selectedCalloutID
        self.selectedZoomID = selectedZoomID
        self.selectedTransitionID = selectedTransitionID
        self.selectedTrackID = selectedTrackID
        invalidateIntrinsicContentSize()
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override var intrinsicContentSize: NSSize {
        let lanes = CGFloat(max(tracks.count, 1))
        let height = lanes * trackHeight + max(0, lanes - 1) * trackSpacing
        return NSSize(width: NSView.noIntrinsicMetric, height: height)
    }

    override func resetCursorRects() {
        for (index, track) in tracks.enumerated() {
            for clip in track.clips {
                let rect = clipRect(clip, trackIndex: index)
                addCursorRect(rect, cursor: .openHand)
                addCursorRect(leadingHandle(rect), cursor: .resizeLeftRight)
                addCursorRect(trailingHandle(rect), cursor: .resizeLeftRight)
            }
            for callout in callouts where callout.trackID == track.id {
                let rect = overlayRect(start: callout.start, end: callout.end, trackIndex: index)
                addCursorRect(rect, cursor: .openHand)
                addCursorRect(leadingHandle(rect), cursor: .resizeLeftRight)
                addCursorRect(trailingHandle(rect), cursor: .resizeLeftRight)
            }
            for zoom in zooms where zoom.trackID == track.id {
                let rect = overlayRect(start: zoom.start, end: zoom.end, trackIndex: index)
                addCursorRect(rect, cursor: .openHand)
                addCursorRect(leadingHandle(rect), cursor: .resizeLeftRight)
                addCursorRect(trailingHandle(rect), cursor: .resizeLeftRight)
            }
            for transition in transitions where transition.trackID == track.id {
                if let rect = transitionRect(transition, trackIndex: index) {
                    addCursorRect(rect, cursor: .pointingHand)
                }
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // Transparent — grid is drawn by SwiftUI behind this view.
        NSColor.clear.setFill()
        dirtyRect.fill()

        for (index, track) in tracks.enumerated() {
            let lane = laneRect(index)
            let path = NSBezierPath(roundedRect: lane.insetBy(dx: 0, dy: 1), xRadius: 8, yRadius: 8)
            let highlighted = dropTrackIndex == index && dragKind == .move
            let base = track.kind == .audio
                ? NSColor(srgbRed: 0.10, green: 0.14, blue: 0.12, alpha: track.isMuted ? 0.45 : 0.95)
                : NSColor(srgbRed: 0.12, green: 0.125, blue: 0.145, alpha: track.isMuted ? 0.45 : 0.95)
            (highlighted ? NSColor(srgbRed: 0.16, green: 0.20, blue: 0.30, alpha: 1) : base).setFill()
            path.fill()
            NSColor.white.withAlphaComponent(highlighted ? 0.18 : 0.05).setStroke()
            path.lineWidth = 1
            path.stroke()
            if highlighted {
                NSColor(srgbRed: 0.145, green: 0.388, blue: 0.922, alpha: 0.85).setStroke()
                path.lineWidth = 1.5
                path.stroke()
            }

            for clip in track.clips.sorted(by: { $0.timelineStart < $1.timelineStart }) {
                drawClip(clip, track: track, trackIndex: index)
            }

            if track.kind == .video {
                for transition in transitions.filter({ $0.trackID == track.id }) {
                    drawTransitionChip(transition, trackIndex: index)
                }
                for zoom in zooms.filter({ $0.trackID == track.id }).sorted(by: { $0.start < $1.start }) {
                    drawZoomArrowChip(
                        id: zoom.id,
                        start: zoom.start,
                        end: zoom.end,
                        trackIndex: index,
                        selected: selectedZoomID == zoom.id,
                        zoomOut: zoom.isZoomOutArrow
                    )
                }
                for callout in callouts.filter({ $0.trackID == track.id }).sorted(by: { $0.start < $1.start }) {
                    let fill = callout.kind == .text
                        ? NSColor(srgbRed: 0.45, green: 0.55, blue: 0.95, alpha: 1)
                        : (NSColor(cgColor: EditorColor.cgColor(hex: callout.colorHex))
                            ?? NSColor(srgbRed: 0.95, green: 0.72, blue: 0.2, alpha: 1))
                    drawOverlayChip(
                        id: callout.id,
                        start: callout.start,
                        end: callout.end,
                        trackIndex: index,
                        selected: selectedCalloutID == callout.id,
                        fill: fill,
                        mark: calloutMark(callout.kind)
                    )
                }
            }
        }
    }

    private func drawClip(_ clip: TimelineClip, track: TimelineTrack, trackIndex: Int) {
        var rect = clipRect(clip, trackIndex: trackIndex)
        let isDragging = dragItemKind == .clip && dragItemID == clip.id

        if isDragging, dragKind == .move {
            rect.origin.x = max(0, rect.origin.x + dragTranslation.x)
            if let dropTrackIndex {
                let targetLane = laneRect(dropTrackIndex)
                rect.origin.y = targetLane.minY + 3
            } else {
                rect.origin.y += dragTranslation.y
            }
        } else if isDragging, dragKind == .trimLeading {
            let dx = dragTranslation.x
            rect.origin.x += dx
            rect.size.width = max(12, rect.size.width - dx)
        } else if isDragging, dragKind == .trimTrailing {
            rect.size.width = max(12, rect.size.width + dragTranslation.x)
        }

        let selected = selectedClipID == clip.id || isDragging
        let fill: NSColor
        if track.kind == .audio {
            fill = NSColor(srgbRed: 0.14, green: 0.42, blue: 0.30, alpha: track.isMuted ? 0.35 : 0.88)
        } else {
            fill = selected
                ? NSColor(srgbRed: 0.16, green: 0.22, blue: 0.38, alpha: 1)
                : NSColor(srgbRed: 0.20, green: 0.21, blue: 0.24, alpha: 0.95)
        }

        let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)
        fill.setFill()
        path.fill()

        if selected {
            NSColor(srgbRed: 0.25, green: 0.52, blue: 1.0, alpha: 1).setStroke()
            path.lineWidth = 2
            path.stroke()
        } else {
            NSColor.white.withAlphaComponent(0.10).setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        drawPillHandle(in: leadingHandle(rect), selected: selected)
        drawPillHandle(in: trailingHandle(rect), selected: selected)

        if rect.width > 40 {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
                .foregroundColor: NSColor.white.withAlphaComponent(0.92)
            ]
            // Flipped coords: minY is the visual top of the clip.
            let startLabel = timeLabel(clip.duration) as NSString
            startLabel.draw(at: NSPoint(x: rect.minX + 10, y: rect.minY + 5), withAttributes: attrs)

            if abs(clip.speed - 1) > 0.001, rect.width > 70 {
                let speed = speedLabel(clip.speed) as NSString
                let size = speed.size(withAttributes: attrs)
                speed.draw(
                    at: NSPoint(x: rect.maxX - size.width - 10, y: rect.minY + 5),
                    withAttributes: [
                        .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold),
                        .foregroundColor: NSColor(srgbRed: 1.0, green: 0.70, blue: 0.45, alpha: 1)
                    ]
                )
            }
        }
    }

    private func drawPillHandle(in rect: NSRect, selected: Bool) {
        let pillW: CGFloat = 4
        let pillH = max(rect.height * 0.42, 12)
        let pill = NSRect(
            x: rect.midX - pillW / 2,
            y: rect.midY - pillH / 2,
            width: pillW,
            height: pillH
        )
        let path = NSBezierPath(roundedRect: pill, xRadius: 2, yRadius: 2)
        NSColor.white.withAlphaComponent(selected ? 0.95 : 0.55).setFill()
        path.fill()
    }

    private func drawOverlayChip(
        id: UUID,
        start: TimeInterval,
        end: TimeInterval,
        trackIndex: Int,
        selected: Bool,
        fill: NSColor,
        mark: String
    ) {
        var rect = overlayRect(start: start, end: end, trackIndex: trackIndex)
        let isDragging = dragItemID == id && (dragItemKind == .callout || dragItemKind == .zoom)
        if isDragging, dragKind == .move {
            let duration = end - start
            let newStart = max(0, originStart + TimeInterval(dragTranslation.x / pixelsPerSecond))
            rect = overlayRect(start: newStart, end: newStart + duration, trackIndex: dropTrackIndex ?? trackIndex)
        } else if isDragging, dragKind == .trimLeading {
            let newStart = min(max(0, originStart + TimeInterval(dragTranslation.x / pixelsPerSecond)), originEnd - 0.15)
            rect = overlayRect(start: newStart, end: originEnd, trackIndex: trackIndex)
        } else if isDragging, dragKind == .trimTrailing {
            let newEnd = max(originStart + 0.15, originEnd + TimeInterval(dragTranslation.x / pixelsPerSecond))
            rect = overlayRect(start: originStart, end: newEnd, trackIndex: trackIndex)
        }

        let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)
        fill.withAlphaComponent(selected || isDragging ? 0.95 : 0.78).setFill()
        path.fill()
        if selected || isDragging {
            NSColor.white.withAlphaComponent(0.9).setStroke()
            path.lineWidth = 1.5
            path.stroke()
        } else {
            NSColor.white.withAlphaComponent(0.12).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
        drawPillHandle(in: leadingHandle(rect), selected: selected || isDragging)
        drawPillHandle(in: trailingHandle(rect), selected: selected || isDragging)
        if rect.width > 22 {
            (mark as NSString).draw(
                at: NSPoint(x: rect.midX - 4, y: rect.midY - 7),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 10, weight: .bold),
                    .foregroundColor: NSColor.white
                ]
            )
        }
    }

    private func transitionCutTime(_ transition: ClipTransition) -> TimeInterval? {
        guard let track = tracks.first(where: { $0.id == transition.trackID }),
              let outgoing = track.clips.first(where: { $0.id == transition.outgoingClipID })
        else { return nil }
        return outgoing.timelineEnd
    }

    private func transitionRect(_ transition: ClipTransition, trackIndex: Int) -> NSRect? {
        guard let cut = transitionCutTime(transition) else { return nil }
        let w = max(CGFloat(transition.duration) * pixelsPerSecond, 34)
        let x = CGFloat(cut) * pixelsPerSecond - w / 2
        let lane = laneRect(trackIndex)
        let h = min(lane.height - 12, 26)
        return NSRect(x: x, y: lane.midY - h / 2, width: w, height: h)
    }

    private func drawTransitionChip(_ transition: ClipTransition, trackIndex: Int) {
        guard let rect = transitionRect(transition, trackIndex: trackIndex) else { return }
        let selected = selectedTransitionID == transition.id
        let isFade = transition.kind == .fadeToBlack

        // Capsule chip — matches redesigned clip / zoom language.
        let fill = isFade
            ? NSColor(srgbRed: 0.16, green: 0.17, blue: 0.20, alpha: 1)
            : NSColor(srgbRed: 0.42, green: 0.36, blue: 0.92, alpha: 1)
        let accent = isFade
            ? NSColor(srgbRed: 1.0, green: 0.55, blue: 0.48, alpha: 1)
            : NSColor(srgbRed: 0.72, green: 0.78, blue: 1.0, alpha: 1)

        let capsule = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        fill.withAlphaComponent(selected ? 0.98 : 0.9).setFill()
        capsule.fill()

        if selected {
            accent.setStroke()
            capsule.lineWidth = 2
            capsule.stroke()
        } else {
            NSColor.white.withAlphaComponent(isFade ? 0.16 : 0.18).setStroke()
            capsule.lineWidth = 1
            capsule.stroke()
        }

        // Soft sheen at the top for depth.
        let sheen = NSBezierPath(
            roundedRect: NSRect(x: rect.minX + 1, y: rect.minY + 1, width: rect.width - 2, height: rect.height * 0.42),
            xRadius: rect.height / 3,
            yRadius: rect.height / 3
        )
        NSColor.white.withAlphaComponent(0.08).setFill()
        sheen.fill()

        let iconBox = NSRect(
            x: rect.midX - 8,
            y: rect.midY - 7,
            width: 16,
            height: 14
        )
        if isFade {
            drawFadeTransitionIcon(in: iconBox, color: accent)
        } else {
            drawDissolveTransitionIcon(in: iconBox, color: .white)
        }

        if rect.width > 52 {
            let label = String(format: "%.1fs", transition.duration) as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold),
                .foregroundColor: NSColor.white.withAlphaComponent(0.85)
            ]
            let size = label.size(withAttributes: attrs)
            label.draw(
                at: NSPoint(x: rect.maxX - size.width - 8, y: rect.midY - size.height / 2),
                withAttributes: attrs
            )
        }
    }

    /// Two overlapping rounded squares — cross-dissolve metaphor.
    private func drawDissolveTransitionIcon(in box: NSRect, color: NSColor) {
        let a = NSRect(x: box.minX, y: box.minY + 2, width: 9, height: 9)
        let b = NSRect(x: box.minX + 5, y: box.minY + 3, width: 9, height: 9)
        let pathA = NSBezierPath(roundedRect: a, xRadius: 2.2, yRadius: 2.2)
        let pathB = NSBezierPath(roundedRect: b, xRadius: 2.2, yRadius: 2.2)
        color.withAlphaComponent(0.45).setFill()
        pathA.fill()
        color.withAlphaComponent(0.95).setFill()
        pathB.fill()
        color.withAlphaComponent(0.55).setStroke()
        pathA.lineWidth = 1
        pathA.stroke()
    }

    /// Circle fading into a dark half — fade-to-black metaphor.
    private func drawFadeTransitionIcon(in box: NSRect, color: NSColor) {
        let circle = NSBezierPath(ovalIn: box.insetBy(dx: 1, dy: 0))
        NSColor.white.withAlphaComponent(0.2).setFill()
        circle.fill()
        color.setStroke()
        circle.lineWidth = 1.4
        circle.stroke()

        let half = NSBezierPath()
        half.appendArc(
            withCenter: NSPoint(x: box.midX, y: box.midY),
            radius: min(box.width, box.height) / 2 - 1.5,
            startAngle: -90,
            endAngle: 90,
            clockwise: false
        )
        half.line(to: NSPoint(x: box.midX, y: box.midY))
        half.close()
        color.withAlphaComponent(0.95).setFill()
        half.fill()
    }

    /// Camtasia-style: → zoom-in, ← zoom-out to 100%. Arrow width = animation duration.
    private func drawZoomArrowChip(
        id: UUID,
        start: TimeInterval,
        end: TimeInterval,
        trackIndex: Int,
        selected: Bool,
        zoomOut: Bool
    ) {
        var rect = overlayRect(start: start, end: end, trackIndex: trackIndex)
        let isDragging = dragItemID == id && dragItemKind == .zoom
        if isDragging, dragKind == .move {
            let duration = end - start
            let newStart = max(0, originStart + TimeInterval(dragTranslation.x / pixelsPerSecond))
            rect = overlayRect(start: newStart, end: newStart + duration, trackIndex: dropTrackIndex ?? trackIndex)
        } else if isDragging, dragKind == .trimLeading {
            let newStart = min(max(0, originStart + TimeInterval(dragTranslation.x / pixelsPerSecond)), originEnd - 0.15)
            rect = overlayRect(start: newStart, end: originEnd, trackIndex: trackIndex)
        } else if isDragging, dragKind == .trimTrailing {
            let newEnd = max(originStart + 0.15, originEnd + TimeInterval(dragTranslation.x / pixelsPerSecond))
            rect = overlayRect(start: originStart, end: newEnd, trackIndex: trackIndex)
        }

        rect.size.width = max(rect.width, 28)

        let fill = zoomOut
            ? NSColor(srgbRed: 0.95, green: 0.52, blue: 0.22, alpha: 1)
            : NSColor(srgbRed: 0.22, green: 0.55, blue: 0.98, alpha: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)
        fill.withAlphaComponent(selected || isDragging ? 0.95 : 0.82).setFill()
        path.fill()
        if selected || isDragging {
            NSColor.white.withAlphaComponent(0.9).setStroke()
            path.lineWidth = 1.5
            path.stroke()
        } else {
            NSColor.white.withAlphaComponent(0.14).setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        drawPillHandle(in: leadingHandle(rect), selected: selected || isDragging)
        drawPillHandle(in: trailingHandle(rect), selected: selected || isDragging)

        let mark = (zoomOut ? "Out" : "In") as NSString
        if rect.width > 30 {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .bold),
                .foregroundColor: NSColor.white
            ]
            let size = mark.size(withAttributes: attrs)
            mark.draw(
                at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
                withAttributes: attrs
            )
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = hitTest(at: point) else {
            dragItemID = nil
            return
        }

        dragItemKind = hit.item
        dragItemID = hit.id
        dragSourceTrackID = hit.trackID
        dragKind = hit.kind
        dragStartPoint = point
        dragTranslation = .zero
        dropTrackIndex = hit.trackIndex
        originStart = hit.start
        originEnd = hit.end
        overlayTimingBegan = false
        selectedTrackID = hit.trackID

        switch hit.item {
        case .clip:
            selectedClipID = hit.id
            selectedTransitionID = nil
            onSelectClip?(hit.id, hit.trackID, hit.start)
        case .callout:
            selectedCalloutID = hit.id
            selectedClipID = nil
            selectedZoomID = nil
            selectedTransitionID = nil
            onSelectCallout?(hit.id, hit.start)
        case .zoom:
            selectedZoomID = hit.id
            selectedClipID = nil
            selectedCalloutID = nil
            selectedTransitionID = nil
            onSelectZoom?(hit.id, hit.start)
        case .transition:
            selectedTransitionID = hit.id
            selectedClipID = nil
            selectedCalloutID = nil
            selectedZoomID = nil
            onSelectTransition?(hit.id, hit.start)
            needsDisplay = true
            dragItemID = nil
            dragItemKind = nil
            return
        }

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
                dragTranslation = CGPoint(x: p.x - dragStartPoint.x, y: p.y - dragStartPoint.y)
                if dragKind == .move {
                    let kind: TrackKind = hit.item == .clip
                        ? (tracks.first(where: { $0.id == hit.trackID })?.kind ?? .video)
                        : .video
                    dropTrackIndex = targetTrackIndex(forY: p.y, kind: kind) ?? hit.trackIndex
                }
                if hit.item == .callout || hit.item == .zoom,
                   !overlayTimingBegan,
                   (abs(dragTranslation.x) >= 2 || abs(dragTranslation.y) >= 6 || dragKind != .move) {
                    onOverlayTimingBegan?(hit.item == .zoom)
                    overlayTimingBegan = true
                }
                needsDisplay = true
            case .leftMouseUp:
                finishDrag(hit: hit)
                keepTracking = false
            default:
                keepTracking = false
            }
        }

        NSCursor.pop()
        dragItemID = nil
        dragItemKind = nil
        dragSourceTrackID = nil
        dropTrackIndex = nil
        dragTranslation = .zero
        overlayTimingBegan = false
        needsDisplay = true
    }

    private struct Hit {
        var item: ItemKind
        var id: UUID
        var trackID: UUID
        var trackIndex: Int
        var start: TimeInterval
        var end: TimeInterval
        var kind: DragKind
    }

    private func finishDrag(hit: Hit) {
        let dx = dragTranslation.x
        let dy = dragTranslation.y
        let deltaSeconds = Double(dx / pixelsPerSecond)

        switch hit.item {
        case .clip:
            switch dragKind {
            case .trimLeading:
                guard abs(dx) >= 2 else { return }
                onTrimClip?(hit.id, .leading, deltaSeconds)
            case .trimTrailing:
                guard abs(dx) >= 2 else { return }
                onTrimClip?(hit.id, .trailing, deltaSeconds)
            case .move:
                guard abs(dx) >= 2 || abs(dy) >= 6 else { return }
                let dropTime = max(0, hit.start + deltaSeconds)
                let destIndex = dropTrackIndex ?? hit.trackIndex
                let destTrackID = tracks.indices.contains(destIndex) ? tracks[destIndex].id : hit.trackID
                onRelocateClip?(hit.id, destTrackID, dropTime)
            }
        case .callout, .zoom:
            switch dragKind {
            case .move:
                guard abs(dx) >= 2 || abs(dy) >= 6 else { return }
            case .trimLeading, .trimTrailing:
                guard abs(dx) >= 2 else { return }
            }
            let minDuration: TimeInterval = 0.15
            var start = originStart
            var end = originEnd
            switch dragKind {
            case .move:
                let duration = originEnd - originStart
                start = max(0, originStart + deltaSeconds)
                end = start + duration
            case .trimLeading:
                start = min(max(0, originStart + deltaSeconds), originEnd - minDuration)
                end = originEnd
            case .trimTrailing:
                start = originStart
                end = max(originStart + minDuration, originEnd + deltaSeconds)
            }
            let destIndex = dropTrackIndex ?? hit.trackIndex
            let destTrackID = tracks.indices.contains(destIndex) ? tracks[destIndex].id : hit.trackID
            // Overlays only live on video tracks.
            let finalTrackID: UUID
            if let track = tracks.first(where: { $0.id == destTrackID }), track.kind == .video {
                finalTrackID = destTrackID
            } else {
                finalTrackID = tracks.first(where: { $0.kind == .video })?.id ?? hit.trackID
            }
            if hit.item == .callout {
                onRelocateCallout?(hit.id, finalTrackID, start, end)
            } else if hit.item == .zoom {
                onRelocateZoom?(hit.id, finalTrackID, start, end)
            }
            if overlayTimingBegan {
                onOverlayTimingEnded?(hit.item == .zoom)
            }
        case .transition:
            break
        }
    }

    private func hitTest(at point: CGPoint) -> Hit? {
        // Prefer overlays / transitions (on top), then media clips.
        for (index, track) in tracks.enumerated().reversed() where track.kind == .video {
            for transition in transitions.filter({ $0.trackID == track.id }) {
                guard let rect = transitionRect(transition, trackIndex: index),
                      let cut = transitionCutTime(transition),
                      rect.contains(point)
                else { continue }
                return Hit(
                    item: .transition, id: transition.id, trackID: track.id, trackIndex: index,
                    start: cut, end: cut + transition.duration, kind: .move
                )
            }
            for callout in callouts.filter({ $0.trackID == track.id }).sorted(by: { $0.start < $1.start }).reversed() {
                if let kind = handleKind(at: point, rect: overlayRect(start: callout.start, end: callout.end, trackIndex: index)) {
                    return Hit(
                        item: .callout, id: callout.id, trackID: track.id, trackIndex: index,
                        start: callout.start, end: callout.end, kind: kind
                    )
                }
            }
            for zoom in zooms.filter({ $0.trackID == track.id }).sorted(by: { $0.start < $1.start }).reversed() {
                if let kind = handleKind(at: point, rect: overlayRect(start: zoom.start, end: zoom.end, trackIndex: index)) {
                    return Hit(
                        item: .zoom, id: zoom.id, trackID: track.id, trackIndex: index,
                        start: zoom.start, end: zoom.end, kind: kind
                    )
                }
            }
        }
        for (index, track) in tracks.enumerated().reversed() {
            for clip in track.clips.sorted(by: { $0.timelineStart < $1.timelineStart }).reversed() {
                let rect = clipRect(clip, trackIndex: index)
                if let kind = handleKind(at: point, rect: rect) {
                    return Hit(
                        item: .clip, id: clip.id, trackID: track.id, trackIndex: index,
                        start: clip.timelineStart, end: clip.timelineEnd, kind: kind
                    )
                }
            }
        }
        return nil
    }

    private func handleKind(at point: CGPoint, rect: NSRect) -> DragKind? {
        if trailingHandle(rect).insetBy(dx: -2, dy: 0).contains(point) { return .trimTrailing }
        if leadingHandle(rect).insetBy(dx: -2, dy: 0).contains(point) { return .trimLeading }
        if rect.contains(point) { return .move }
        return nil
    }

    private func targetTrackIndex(forY y: CGFloat, kind: TrackKind) -> Int? {
        var best: (Int, CGFloat)?
        for (index, track) in tracks.enumerated() where track.kind == kind {
            let lane = laneRect(index)
            let distance = abs(lane.midY - y)
            if lane.insetBy(dx: 0, dy: -trackSpacing).contains(CGPoint(x: bounds.midX, y: y)) {
                return index
            }
            if best == nil || distance < best!.1 {
                best = (index, distance)
            }
        }
        if let best, abs(dragTranslation.y) >= 8 {
            return best.0
        }
        return nil
    }

    private func laneRect(_ index: Int) -> NSRect {
        let y = CGFloat(index) * (trackHeight + trackSpacing)
        return NSRect(x: 0, y: y, width: bounds.width, height: trackHeight)
    }

    private func clipRect(_ clip: TimelineClip, trackIndex: Int) -> NSRect {
        chipRect(start: clip.timelineStart, duration: clip.duration, trackIndex: trackIndex, minWidth: 14)
    }

    private func overlayRect(start: TimeInterval, end: TimeInterval, trackIndex: Int) -> NSRect {
        chipRect(start: start, duration: max(0, end - start), trackIndex: trackIndex, minWidth: 20)
    }

    /// Near-full track height chips with a small vertical inset.
    private func chipRect(start: TimeInterval, duration: TimeInterval, trackIndex: Int, minWidth: CGFloat) -> NSRect {
        let lane = laneRect(trackIndex)
        let inset: CGFloat = 5
        let x = CGFloat(start) * pixelsPerSecond
        let w = max(CGFloat(duration) * pixelsPerSecond, minWidth)
        let h = max(lane.height - inset * 2, 14)
        return NSRect(x: x, y: lane.minY + inset, width: w, height: h)
    }

    private func leadingHandle(_ rect: NSRect) -> NSRect {
        NSRect(x: rect.minX + 2, y: rect.minY, width: handleWidth, height: rect.height)
    }

    private func trailingHandle(_ rect: NSRect) -> NSRect {
        NSRect(x: rect.maxX - handleWidth - 2, y: rect.minY, width: handleWidth, height: rect.height)
    }

    private func timeLabel(_ time: TimeInterval) -> String {
        let total = max(0, Int(time.rounded(.down)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func speedLabel(_ speed: Double) -> String {
        if abs(speed - speed.rounded()) < 0.001 {
            return "\(Int(speed.rounded()))×"
        }
        return String(format: "%.2g×", speed)
    }

    private func calloutMark(_ kind: CalloutKind) -> String {
        switch kind {
        case .text: return "T"
        case .rectangle: return "□"
        case .rounded: return "▢"
        case .circle: return "○"
        case .arrow: return "→"
        case .speechBubble: return "B"
        case .blur: return "◌"
        }
    }
}
