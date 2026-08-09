import AVFoundation
import AppKit
import SwiftUI

struct PreviewCanvasView: View {
    @Bindable var editor: EditorSessionModel

    /// Live zoom while editing in the preview (avoids gesture fighting the scaled view).
    @State private var liveZoomPan: (anchorX: Double, anchorY: Double, scale: Double)?
    /// Offset at drag start so pan tracks the pointer 1:1 in screen pixels.
    @State private var panStartOffset: CGSize?
    @State private var pinchBaseScale: Double?
    @State private var scrollCommitTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { geo in
            let render = editor.project.renderSize.cgSize
            let display = displaySize(for: render, in: geo.size)
            let baseZoom = editor.currentZoom
            let zoomScale = max(liveZoomPan?.scale ?? baseZoom.scale, 1)
            let zoomAnchorX = liveZoomPan?.anchorX ?? baseZoom.anchorX
            let zoomAnchorY = liveZoomPan?.anchorY ?? baseZoom.anchorY
            let needsScroll = display.width > geo.size.width + 0.5 || display.height > geo.size.height + 0.5
            let canvasFrame = CGRect(
                x: max((geo.size.width - display.width) / 2, 0),
                y: max((geo.size.height - display.height) / 2, 0),
                width: display.width,
                height: display.height
            )
            let zoomPanActive = editor.selectedTool == .zoom

            ZStack {
                Color(red: 0.06, green: 0.065, blue: 0.08)

                Group {
                    if needsScroll {
                        ScrollView([.horizontal, .vertical], showsIndicators: true) {
                            zoomablePreview(
                                fitted: display,
                                canvasFrame: CGRect(origin: .zero, size: display),
                                zoomScale: zoomScale,
                                zoomAnchorX: zoomAnchorX,
                                zoomAnchorY: zoomAnchorY,
                                zoomPanActive: zoomPanActive
                            )
                            .frame(width: display.width, height: display.height)
                            .frame(
                                minWidth: max(display.width, geo.size.width),
                                minHeight: max(display.height, geo.size.height)
                            )
                        }
                    } else {
                        zoomablePreview(
                            fitted: display,
                            canvasFrame: canvasFrame,
                            zoomScale: zoomScale,
                            zoomAnchorX: zoomAnchorX,
                            zoomAnchorY: zoomAnchorY,
                            zoomPanActive: zoomPanActive
                        )
                    }
                }

                VStack {
                    Spacer()
                    previewScaleBar
                        .padding(.bottom, 10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: editor.selectedTool) { _, tool in
                if tool != .zoom {
                    liveZoomPan = nil
                    panStartOffset = nil
                    pinchBaseScale = nil
                }
            }
        }
    }

    private var previewScaleBar: some View {
        HStack(spacing: 4) {
            scaleChip(
                title: L10n.t("Fit", es: "Ajuste"),
                selected: editor.previewDisplayScale == nil
            ) {
                editor.previewDisplayScale = nil
            }

            ForEach(EditorSessionModel.previewScalePresets, id: \.self) { scale in
                scaleChip(
                    title: "\(Int((scale * 100).rounded()))%",
                    selected: editor.previewDisplayScale.map { abs($0 - scale) < 0.001 } ?? false
                ) {
                    editor.previewDisplayScale = scale
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.72))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                )
        )
    }

    private func scaleChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(selected ? AppTheme.onAccent : AppTheme.onSurface.opacity(0.75))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(selected ? AppTheme.accent : Color.white.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
    }

    /// `nil` scale = fit in the available view; otherwise scale of project resolution.
    private func displaySize(for render: CGSize, in container: CGSize) -> CGSize {
        guard render.width > 0, render.height > 0 else { return container }
        if let scale = editor.previewDisplayScale {
            return CGSize(width: render.width * scale, height: render.height * scale)
        }
        let padded = CGSize(
            width: max(container.width - 16, 1),
            height: max(container.height - 48, 1)
        )
        return fittedSize(content: render, in: padded)
    }

    private func zoomablePreview(
        fitted: CGSize,
        canvasFrame: CGRect,
        zoomScale: Double,
        zoomAnchorX: Double,
        zoomAnchorY: Double,
        zoomPanActive: Bool
    ) -> some View {
        // Match CompositionBuilder.zoomTransform: focus point stays centered in the viewport.
        let offset = zoomContentOffset(
            canvasSize: fitted,
            scale: zoomScale,
            anchorX: zoomAnchorX,
            anchorY: zoomAnchorY
        )

        return ZStack {
            ZStack {
                PlayerView(player: editor.player)
                    .frame(width: fitted.width, height: fitted.height)

                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        handleCanvasTap(
                            location: CGPoint(
                                x: canvasFrame.minX + location.x,
                                y: canvasFrame.minY + location.y
                            ),
                            canvasFrame: CGRect(origin: .zero, size: fitted)
                        )
                    }
                    .allowsHitTesting(!zoomPanActive)

                CalloutOverlayView(editor: editor, canvasSize: fitted)
                    .allowsHitTesting(!zoomPanActive)

                if editor.project.cursorEffect.enabled && editor.hasCursorData {
                    CursorOverlayView(editor: editor, canvasSize: fitted)
                }
            }
            .frame(width: fitted.width, height: fitted.height)
            .scaleEffect(zoomScale, anchor: .topLeading)
            .offset(offset)
            .frame(width: fitted.width, height: fitted.height, alignment: .topLeading)
            .clipped()

            // Gesture over the clipped viewport so pan/zoom deltas match screen pixels.
            if zoomPanActive {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(zoomPanGesture(canvasSize: fitted))
                    .simultaneousGesture(zoomPinchGesture())
                    .background {
                        ZoomScrollMonitor { deltaY in
                            applyScrollZoom(deltaY: deltaY)
                        }
                    }
            }
        }
        .frame(width: fitted.width, height: fitted.height)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(AppTheme.outlineStrong, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35), radius: 10, y: 2)
    }

    /// Same math as `CompositionBuilder.zoomTransform`, in preview points.
    private func zoomContentOffset(
        canvasSize: CGSize,
        scale: Double,
        anchorX: Double,
        anchorY: Double
    ) -> CGSize {
        let s = max(scale, 1)
        return CGSize(
            width: canvasSize.width * (0.5 - anchorX * s),
            height: canvasSize.height * (0.5 - anchorY * s)
        )
    }

    /// Keep the viewport filled (no empty letterbox while panning).
    private func clampedAnchor(scale: Double, anchorX: Double, anchorY: Double) -> (Double, Double) {
        let s = max(scale, 1)
        if s <= 1.001 {
            return (0.5, 0.5)
        }
        let pad = 0.5 / s
        return (
            min(max(anchorX, pad), 1 - pad),
            min(max(anchorY, pad), 1 - pad)
        )
    }

    private func ensureLiveZoom() -> (anchorX: Double, anchorY: Double, scale: Double)? {
        if let live = liveZoomPan { return live }
        guard let prepared = editor.beginZoomPanInteraction() else { return nil }
        let clamped = clampedAnchor(scale: prepared.scale, anchorX: prepared.anchorX, anchorY: prepared.anchorY)
        let live = (clamped.0, clamped.1, max(prepared.scale, 1))
        liveZoomPan = live
        return live
    }

    private func zoomPanGesture(canvasSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard let live = ensureLiveZoom() else { return }
                let scale = max(live.scale, 1)
                if panStartOffset == nil {
                    panStartOffset = zoomContentOffset(
                        canvasSize: canvasSize,
                        scale: scale,
                        anchorX: live.anchorX,
                        anchorY: live.anchorY
                    )
                }
                guard let start = panStartOffset else { return }

                // 1:1 with the pointer: grab the image and drag it.
                let ox = start.width + value.translation.width
                let oy = start.height + value.translation.height
                var nextX = (0.5 - Double(ox / max(canvasSize.width, 1))) / scale
                var nextY = (0.5 - Double(oy / max(canvasSize.height, 1))) / scale
                let clamped = clampedAnchor(scale: scale, anchorX: nextX, anchorY: nextY)
                nextX = clamped.0
                nextY = clamped.1

                liveZoomPan = (nextX, nextY, scale)
                editor.updateZoomPanAnchors(anchorX: nextX, anchorY: nextY)
            }
            .onEnded { _ in
                editor.endZoomPanInteraction()
                panStartOffset = nil
                liveZoomPan = nil
                pinchBaseScale = nil
            }
    }

    private func zoomPinchGesture() -> some Gesture {
        MagnificationGesture()
            .onChanged { magnification in
                guard let live = ensureLiveZoom() else { return }
                if pinchBaseScale == nil {
                    pinchBaseScale = live.scale
                }
                let base = pinchBaseScale ?? live.scale
                let nextScale = min(max(base * magnification, 1), 4)
                let clamped = clampedAnchor(scale: nextScale, anchorX: live.anchorX, anchorY: live.anchorY)
                liveZoomPan = (clamped.0, clamped.1, nextScale)
                editor.updateZoomPanScale(nextScale)
                editor.updateZoomPanAnchors(anchorX: clamped.0, anchorY: clamped.1)
                panStartOffset = nil
            }
            .onEnded { _ in
                editor.endZoomPanInteraction()
                pinchBaseScale = nil
                panStartOffset = nil
                liveZoomPan = nil
            }
    }

    private func applyScrollZoom(deltaY: CGFloat) {
        guard let live = ensureLiveZoom() else { return }
        let factor = exp(Double(deltaY) * 0.01)
        let nextScale = min(max(live.scale * factor, 1), 4)
        let clamped = clampedAnchor(scale: nextScale, anchorX: live.anchorX, anchorY: live.anchorY)
        liveZoomPan = (clamped.0, clamped.1, nextScale)
        editor.updateZoomPanScale(nextScale)
        editor.updateZoomPanAnchors(anchorX: clamped.0, anchorY: clamped.1)
        panStartOffset = nil
        scrollCommitTask?.cancel()
        scrollCommitTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            editor.endZoomPanInteraction()
            panStartOffset = nil
            liveZoomPan = nil
            pinchBaseScale = nil
        }
    }

    private func fittedSize(content: CGSize, in container: CGSize) -> CGSize {
        guard content.width > 0, content.height > 0,
              container.width > 0, container.height > 0
        else { return container }
        let scale = min(container.width / content.width, container.height / content.height)
        return CGSize(width: content.width * scale, height: content.height * scale)
    }

    private func handleCanvasTap(location: CGPoint, canvasFrame: CGRect) {
        guard canvasFrame.contains(location) else { return }
        let kind: CalloutKind?
        switch editor.selectedTool {
        case .shapes: kind = editor.pendingCalloutKind
        case .text: kind = .text
        case .blur: kind = .blur
        case .select, .zoom, .speed, .volume, .titles, .markers, .transitions, .captions: kind = nil
        }
        guard let kind else { return }

        let nx = (location.x - canvasFrame.minX) / canvasFrame.width
        let ny = (location.y - canvasFrame.minY) / canvasFrame.height
        editor.addCallout(kind)
        editor.updateSelectedCallout { callout in
            callout.x = min(max(nx - callout.width / 2, 0), 1 - callout.width)
            callout.y = min(max(ny - callout.height / 2, 0), 1 - callout.height)
        }
    }
}

/// Scroll-wheel / trackpad zoom without stealing drag/pinch hits from SwiftUI.
private struct ZoomScrollMonitor: NSViewRepresentable {
    var onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.onScroll = onScroll
    }

    final class MonitorView: NSView {
        var onScroll: ((CGFloat) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                install()
            } else {
                remove()
            }
        }

        deinit { remove() }

        private func install() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window else { return event }
                let loc = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(loc) else { return event }
                let delta = event.scrollingDeltaY
                guard abs(delta) > 0.01 else { return event }
                self.onScroll?(delta)
                return nil
            }
        }

        private func remove() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }
}

/// Layer-backed player — `AVPlayerView` often stays black with custom `AVVideoCompositing`.
private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> PlayerLayerNSView {
        let view = PlayerLayerNSView()
        view.player = player
        return view
    }

    func updateNSView(_ nsView: PlayerLayerNSView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}

private final class PlayerLayerNSView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        playerLayer.videoGravity = .resizeAspect
        playerLayer.backgroundColor = NSColor.black.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer {
        AVPlayerLayer()
    }

    var player: AVPlayer? {
        get { playerLayer.player }
        set { playerLayer.player = newValue }
    }

    private var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }

    override func layout() {
        super.layout()
        playerLayer.frame = bounds
    }
}

private struct CalloutOverlayView: View {
    @Bindable var editor: EditorSessionModel
    let canvasSize: CGSize

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(editor.project.callouts) { callout in
                if editor.currentTime >= callout.start && editor.currentTime <= callout.end {
                    InteractiveCalloutView(
                        editor: editor,
                        callout: callout,
                        canvasSize: canvasSize
                    )
                }
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .coordinateSpace(name: "overlayCanvas")
        .allowsHitTesting(true)
    }
}

private enum CalloutHandle {
    case move
    case topLeading
    case topTrailing
    case bottomLeading
    case bottomTrailing
}

private struct InteractiveCalloutView: View {
    @Bindable var editor: EditorSessionModel
    let callout: Callout
    let canvasSize: CGSize

    @State private var activeHandle: CalloutHandle?
    @State private var dragOrigin: (x: Double, y: Double, w: Double, h: Double)?
    /// Local geometry while dragging — avoids feedback when the view moves under the gesture.
    @State private var liveGeometry: (x: Double, y: Double, w: Double, h: Double)?

    private var selected: Bool { editor.selectedCalloutID == callout.id }
    private var drawX: Double { liveGeometry?.x ?? callout.x }
    private var drawY: Double { liveGeometry?.y ?? callout.y }
    private var drawW: Double { liveGeometry?.w ?? callout.width }
    private var drawH: Double { liveGeometry?.h ?? callout.height }
    private var frameWidth: CGFloat { max(drawW * canvasSize.width, 12) }
    private var frameHeight: CGFloat { max(drawH * canvasSize.height, 12) }

    var body: some View {
        ZStack {
            calloutStroke
                .frame(width: frameWidth, height: frameHeight)
                .contentShape(Rectangle())
                .gesture(dragGesture(for: .move))

            if selected {
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(AppTheme.accent, lineWidth: 1)
                    .frame(width: frameWidth + 4, height: frameHeight + 4)
                    .allowsHitTesting(false)

                handle(.topLeading)
                handle(.topTrailing)
                handle(.bottomLeading)
                handle(.bottomTrailing)
            }
        }
        .position(
            x: (drawX + drawW / 2) * canvasSize.width,
            y: (drawY + drawH / 2) * canvasSize.height
        )
        .onTapGesture {
            guard liveGeometry == nil else { return }
            editor.selectedCalloutID = callout.id
            if callout.kind.isStrokeStyle {
                editor.selectedTool = .shapes
                editor.pendingCalloutKind = callout.kind
            } else if callout.kind == .text {
                editor.selectedTool = .text
            } else if callout.kind == .blur {
                editor.selectedTool = .blur
            }
        }
    }

    @ViewBuilder
    private var calloutStroke: some View {
        switch callout.kind {
        case .text:
            let scale = canvasSize.height / max(editor.project.renderSize.height, 1)
            let size = max(12, callout.fontSize * scale)
            OutlinedTextView(
                text: callout.text,
                fontStyle: callout.fontStyle,
                fontSize: size,
                fillHex: callout.colorHex,
                strokeEnabled: callout.strokeEnabled,
                strokeHex: callout.strokeColorHex,
                alignment: callout.textAlignment
            )
            .frame(width: frameWidth, height: frameHeight)
            .clipped()
        case .blur:
            // Real blur is applied in the video compositor; this is only the editable frame.
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.white.opacity(selected ? 0.06 : 0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(
                            Color.white.opacity(selected ? 0.85 : 0.45),
                            style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                        )
                )
                .frame(width: frameWidth, height: frameHeight)
        case .rectangle, .rounded, .circle, .arrow, .speechBubble:
            shapeAnnotationContent
        }
    }

    private var shapeAnnotationContent: some View {
        let fill = Color(cgColor: EditorColor.cgColor(hex: callout.colorHex))
        let stroke = Color(cgColor: EditorColor.cgColor(hex: callout.strokeColorHex))
        let scale = canvasSize.height / max(editor.project.renderSize.height, 1)
        let labelSize = max(10, callout.fontSize * scale)
        let insetX: CGFloat = callout.kind == .arrow ? frameWidth * 0.08 : 6
        let insetY: CGFloat = callout.kind == .speechBubble ? frameHeight * 0.08 : 4

        return ZStack {
            Canvas { context, size in
                let rect = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
                let path = Path(CalloutShapePath.cgPath(for: callout.kind, in: rect))
                if callout.fillEnabled {
                    context.fill(path, with: .color(fill))
                }
                if callout.strokeEnabled {
                    context.stroke(path, with: .color(stroke), lineWidth: callout.lineWidth)
                } else if !callout.fillEnabled {
                    // Always show something for empty legacy-style shapes.
                    context.stroke(path, with: .color(fill), lineWidth: max(callout.lineWidth, 2))
                }
            }

            if !callout.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                OutlinedTextView(
                    text: callout.text,
                    fontStyle: callout.fontStyle,
                    fontSize: labelSize,
                    fillHex: callout.textColorHex,
                    strokeEnabled: false,
                    strokeHex: "#000000",
                    alignment: callout.textAlignment
                )
                .padding(.horizontal, insetX)
                .padding(.vertical, insetY)
                .padding(.bottom, callout.kind == .speechBubble ? frameHeight * 0.12 : 0)
            }
        }
        .rotationEffect(callout.kind == .arrow ? .degrees(callout.rotationDegrees) : .zero)
    }

    private func handle(_ corner: CalloutHandle) -> some View {
        let size: CGFloat = 10
        let x: CGFloat
        let y: CGFloat
        switch corner {
        case .topLeading:
            x = -frameWidth / 2
            y = -frameHeight / 2
        case .topTrailing:
            x = frameWidth / 2
            y = -frameHeight / 2
        case .bottomLeading:
            x = -frameWidth / 2
            y = frameHeight / 2
        case .bottomTrailing:
            x = frameWidth / 2
            y = frameHeight / 2
        case .move:
            x = 0
            y = 0
        }

        return Circle()
            .fill(AppTheme.accent)
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(Color.white.opacity(0.8), lineWidth: 1))
            .offset(x: x, y: y)
            .highPriorityGesture(dragGesture(for: corner))
    }

    private func dragGesture(for handle: CalloutHandle) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("overlayCanvas"))
            .onChanged { value in
                if activeHandle == nil {
                    activeHandle = handle
                    let origin = (x: callout.x, y: callout.y, w: callout.width, h: callout.height)
                    dragOrigin = origin
                    liveGeometry = origin
                    editor.selectedCalloutID = callout.id
                    editor.beginCalloutTransform()
                }
                guard let origin = dragOrigin else { return }
                let dx = Double(value.translation.width / canvasSize.width)
                let dy = Double(value.translation.height / canvasSize.height)

                let proposed: (x: Double, y: Double, w: Double, h: Double)
                switch handle {
                case .move:
                    proposed = (origin.x + dx, origin.y + dy, origin.w, origin.h)
                case .topLeading:
                    proposed = (origin.x + dx, origin.y + dy, origin.w - dx, origin.h - dy)
                case .topTrailing:
                    proposed = (origin.x, origin.y + dy, origin.w + dx, origin.h - dy)
                case .bottomLeading:
                    proposed = (origin.x + dx, origin.y, origin.w - dx, origin.h + dy)
                case .bottomTrailing:
                    proposed = (origin.x, origin.y, origin.w + dx, origin.h + dy)
                }

                let clamped = EditorSessionModel.clampedCalloutGeometry(
                    x: proposed.x, y: proposed.y, width: proposed.w, height: proposed.h,
                    kind: callout.kind
                )
                liveGeometry = (clamped.x, clamped.y, clamped.width, clamped.height)
            }
            .onEnded { _ in
                if let live = liveGeometry {
                    editor.setCalloutGeometry(
                        id: callout.id,
                        x: live.x, y: live.y, width: live.w, height: live.h
                    )
                }
                activeHandle = nil
                dragOrigin = nil
                liveGeometry = nil
                editor.endCalloutTransform()
            }
    }
}

/// Draws outlined text wrapped and clipped inside the callout frame.
private struct OutlinedTextView: NSViewRepresentable {
    var text: String
    var fontStyle: OverlayTextFont
    var fontSize: CGFloat
    var fillHex: String
    var strokeEnabled: Bool
    var strokeHex: String
    var alignment: OverlayTextAlignment

    func makeNSView(context: Context) -> OverlayTextNSView {
        let view = OverlayTextNSView()
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        configure(view)
        return view
    }

    func updateNSView(_ view: OverlayTextNSView, context: Context) {
        configure(view)
        view.needsDisplay = true
    }

    private func configure(_ view: OverlayTextNSView) {
        view.text = text
        view.fontStyle = fontStyle
        view.preferredFontSize = fontSize
        view.fillHex = fillHex
        view.strokeEnabled = strokeEnabled
        view.strokeHex = strokeHex
        view.alignment = alignment
    }
}

private final class OverlayTextNSView: NSView {
    var text: String = ""
    var fontStyle: OverlayTextFont = .system
    var preferredFontSize: CGFloat = 28
    var fillHex: String = "#FFFFFF"
    var strokeEnabled: Bool = false
    var strokeHex: String = "#000000"
    var alignment: OverlayTextAlignment = .center

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard !text.isEmpty, bounds.width > 1, bounds.height > 1 else { return }
        let inset = bounds.insetBy(dx: 4, dy: 2)
        let fontSize = fittingFontSize(in: inset.size)
        let attributed = makeAttributedString(fontSize: fontSize)

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: bounds).addClip()
        attributed.draw(with: inset, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
        NSGraphicsContext.restoreGraphicsState()
    }

    private func fittingFontSize(in size: CGSize) -> CGFloat {
        var candidate = preferredFontSize
        let minSize: CGFloat = 8
        while candidate > minSize {
            let attr = makeAttributedString(fontSize: candidate)
            let rect = attr.boundingRect(
                with: CGSize(width: size.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            )
            if rect.height <= size.height + 0.5 {
                return candidate
            }
            candidate -= 1
        }
        return minSize
    }

    private func makeAttributedString(fontSize: CGFloat) -> NSAttributedString {
        let font = Self.font(style: fontStyle, size: fontSize)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        switch alignment {
        case .leading: paragraph.alignment = .left
        case .center: paragraph.alignment = .center
        case .trailing: paragraph.alignment = .right
        }

        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(cgColor: EditorColor.cgColor(hex: fillHex)) ?? .white,
            .paragraphStyle: paragraph
        ]
        if strokeEnabled {
            let outline = -max(2.0, Double(fontSize) * 0.07)
            attrs[.strokeColor] = NSColor(cgColor: EditorColor.cgColor(hex: strokeHex)) ?? .black
            attrs[.strokeWidth] = outline
        }
        return NSAttributedString(string: text, attributes: attrs)
    }

    private static func font(style: OverlayTextFont, size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: .semibold)
        switch style {
        case .system: return base
        case .mono: return .monospacedSystemFont(ofSize: size, weight: .semibold)
        case .rounded:
            if let d = base.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: d, size: size) { return f }
            return base
        case .serif:
            if let d = base.fontDescriptor.withDesign(.serif), let f = NSFont(descriptor: d, size: size) { return f }
            return base
        }
    }
}

private struct CursorOverlayView: View {
    @Bindable var editor: EditorSessionModel
    let canvasSize: CGSize

    var body: some View {
        let sample = cursorSample(at: editor.currentTime)
        ZStack {
            if let sample {
                let radius = editor.project.cursorEffect.highlightRadius * (canvasSize.width / max(editor.project.renderSize.width, 1))
                Circle()
                    .fill(Color(cgColor: EditorColor.cgColor(
                        hex: editor.project.cursorEffect.highlightColorHex,
                        alpha: editor.project.cursorEffect.highlightOpacity
                    )))
                    .frame(width: radius * 2, height: radius * 2)
                    .position(x: sample.x * canvasSize.width, y: sample.y * canvasSize.height)

                if editor.project.cursorEffect.showClickRipple,
                   editor.cursorEvents.contains(where: { $0.kind == .click && abs($0.time - editor.currentTime) < 0.12 }) {
                    Circle()
                        .strokeBorder(Color(cgColor: EditorColor.cgColor(hex: editor.project.cursorEffect.rippleColorHex)), lineWidth: 3)
                        .frame(width: radius * 1.6, height: radius * 1.6)
                        .position(x: sample.x * canvasSize.width, y: sample.y * canvasSize.height)
                }
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .allowsHitTesting(false)
    }

    private func cursorSample(at time: TimeInterval) -> CursorEvent? {
        let events = editor.cursorEvents
        guard let first = events.first else { return nil }
        if time <= first.time { return first }
        for index in 0..<(events.count - 1) {
            if time >= events[index].time && time <= events[index + 1].time {
                return events[index]
            }
        }
        return events.last
    }
}
