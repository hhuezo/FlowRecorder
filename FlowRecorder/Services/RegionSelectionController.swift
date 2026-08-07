import AppKit
import CoreGraphics

/// Overlay multi-monitor: una sola superficie para mover la región entre pantallas.
@MainActor
final class RegionSelectionController {
    static let shared = RegionSelectionController()

    private var panel: NSPanel?
    private var escapeMonitor: Any?
    private var completion: ((CaptureRegion?) -> Void)?
    private weak var selectionView: RegionSelectionView?

    func beginSelection(
        initial: CaptureRegion? = nil,
        completion: @escaping (CaptureRegion?) -> Void
    ) {
        tearDown(invokeCompletion: false)
        self.completion = completion

        let desktop = Self.desktopFrame()
        let view = RegionSelectionView(frame: CGRect(origin: .zero, size: desktop.size))
        view.desktopFrame = desktop

        let initialSelection: CGRect
        if let initial, let screenRect = Self.screenRect(from: initial) {
            initialSelection = CGRect(
                x: screenRect.minX - desktop.minX,
                y: screenRect.minY - desktop.minY,
                width: screenRect.width,
                height: screenRect.height
            ).integral
        } else {
            initialSelection = Self.defaultSelection(in: CGRect(origin: .zero, size: desktop.size), desktop: desktop)
        }
        view.applySelection(initialSelection)

        view.onComplete = { [weak self] selectionInView in
            guard let self else { return }
            let screenRect = selectionInView.offsetBy(dx: desktop.minX, dy: desktop.minY)
            guard let region = Self.region(fromScreenRect: screenRect) else {
                self.finish(nil)
                return
            }
            self.finish(region)
        }
        view.onCancel = { [weak self] in
            self?.finish(nil)
        }

        let newPanel = NSPanel(
            contentRect: desktop,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.setFrame(desktop, display: true)
        newPanel.isFloatingPanel = true
        newPanel.level = .screenSaver
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = false
        newPanel.hidesOnDeactivate = false
        newPanel.ignoresMouseEvents = false
        newPanel.acceptsMouseMovedEvents = true
        newPanel.title = "FlowRecorder Region"
        newPanel.identifier = NSUserInterfaceItemIdentifier("FlowRecorder.region.desktop")
        newPanel.sharingType = .none
        newPanel.contentView = view

        // Tras asignar contentView, AppKit puede ajustar bounds: reaplicar región visible.
        view.frame = CGRect(origin: .zero, size: desktop.size)
        view.applySelection(initialSelection)

        panel = newPanel
        selectionView = view
        newPanel.orderFrontRegardless()
        newPanel.display()
        view.needsDisplay = true

        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 { // Esc
                Task { @MainActor in self.finish(nil) }
                return nil
            }
            if event.keyCode == 36 || event.keyCode == 76 { // Return / keypad Enter
                Task { @MainActor in self.selectionView?.confirm() }
                return nil
            }
            return event
        }

        view.installTracking()

        NSApp.activate(ignoringOtherApps: true)
        newPanel.makeKeyAndOrderFront(nil)
        newPanel.makeFirstResponder(view)

        // Un frame después: garantiza que el marco por defecto se pinte sin clic.
        DispatchQueue.main.async {
            view.ensureVisibleSelection()
            newPanel.displayIfNeeded()
        }
    }

    func cancel() {
        finish(nil)
    }

    private func finish(_ region: CaptureRegion?) {
        let callback = completion
        tearDown(invokeCompletion: false)
        callback?(region)
    }

    private func tearDown(invokeCompletion: Bool) {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
        selectionView?.removeTracking()
        panel?.orderOut(nil)
        panel = nil
        selectionView = nil
        if invokeCompletion {
            let callback = completion
            completion = nil
            callback?(nil)
        } else {
            completion = nil
        }
    }

    // MARK: Geometry helpers

    private static func desktopFrame() -> CGRect {
        var union = CGRect.null
        for screen in NSScreen.screens {
            union = union.union(screen.frame)
        }
        return union.isNull ? (NSScreen.main?.frame ?? .zero) : union
    }

    fileprivate static func defaultSelection(in bounds: CGRect, desktop: CGRect) -> CGRect {
        // Preferir el monitor principal centrado dentro del escritorio virtual.
        let main = NSScreen.main?.frame ?? desktop
        let localMain = CGRect(
            x: main.minX - desktop.minX,
            y: main.minY - desktop.minY,
            width: main.width,
            height: main.height
        )
        let area = localMain.intersection(bounds)
        let base = area.isNull || area.isEmpty ? bounds : area
        let width = min(max(base.width * 0.55, 480), max(base.width - 80, 80))
        let height = min(max(base.height * 0.45, 320), max(base.height - 80, 80))
        return CGRect(
            x: base.midX - width / 2,
            y: base.midY - height / 2,
            width: width,
            height: height
        ).integral
    }

    /// Convierte CaptureRegion (top-left del display) → rect en coords AppKit globales.
    private static func screenRect(from region: CaptureRegion) -> CGRect? {
        guard let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                == region.displayID
        }) else { return nil }

        let x = screen.frame.minX + region.rect.minX
        let y = screen.frame.maxY - region.rect.maxY
        return CGRect(x: x, y: y, width: region.rect.width, height: region.rect.height)
    }

    /// Rect AppKit global → CaptureRegion en el monitor que más intersecta.
    private static func region(fromScreenRect screenRect: CGRect) -> CaptureRegion? {
        guard let screen = NSScreen.screens.max(by: {
            $0.frame.intersection(screenRect).area < $1.frame.intersection(screenRect).area
        }) else { return nil }

        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            ?? CGMainDisplayID()

        // Si la región cae entre monitores, la recortamos al monitor dominante.
        let clipped = screenRect.intersection(screen.frame)
        guard clipped.width >= 80, clipped.height >= 80 else {
            // Si el recorte quedó muy pequeño, usamos el rect completo anclado a ese monitor.
            let anchored = CGRect(
                x: min(max(screenRect.minX, screen.frame.minX), screen.frame.maxX - 80),
                y: min(max(screenRect.minY, screen.frame.minY), screen.frame.maxY - 80),
                width: min(screenRect.width, screen.frame.width),
                height: min(screenRect.height, screen.frame.height)
            )
            return regionOnScreen(displayID: displayID, screenFrame: screen.frame, selection: anchored)
        }

        return regionOnScreen(displayID: displayID, screenFrame: screen.frame, selection: clipped)
    }

    private static func regionOnScreen(
        displayID: CGDirectDisplayID,
        screenFrame: CGRect,
        selection: CGRect
    ) -> CaptureRegion {
        let localX = selection.minX - screenFrame.minX
        let localYFromTop = screenFrame.maxY - selection.maxY
        let rect = CGRect(
            x: localX,
            y: localYFromTop,
            width: selection.width,
            height: selection.height
        )
        return CaptureRegion(displayID: displayID, rect: rect.integral)
    }
}

private extension CGRect {
    var area: CGFloat { max(0, width) * max(0, height) }
}

// MARK: - View

private enum RegionDragMode {
    case move
    case resize(Handle)
}

private enum Handle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    var cursor: NSCursor {
        switch self {
        case .top, .bottom: return .resizeUpDown
        case .left, .right: return .resizeLeftRight
        case .topLeft, .bottomRight, .topRight, .bottomLeft: return .crosshair
        }
    }
}

private final class RegionSelectionView: NSView {
    var onComplete: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    /// Frame global del escritorio (unión de monitores), para referencia.
    var desktopFrame: CGRect = .zero
    var selection: CGRect = .zero

    private var dragMode: RegionDragMode?
    private var dragStartPoint: CGPoint = .zero
    private var dragStartSelection: CGRect = .zero
    private var globalMonitor: Any?
    private var localMonitor: Any?

    private let dimColor = NSColor.black.withAlphaComponent(0.45)
    private let borderColor = NSColor(calibratedRed: 0.145, green: 0.388, blue: 0.922, alpha: 1)
    private let handleSize: CGFloat = 10
    private let minSize: CGFloat = 80

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }

    func applySelection(_ rect: CGRect) {
        selection = clampToDesktop(rect)
        needsDisplay = true
    }

    func ensureVisibleSelection() {
        if selection.width < minSize || selection.height < minSize || !bounds.intersects(selection) {
            let desktop = desktopFrame.isEmpty ? bounds : desktopFrame
            let area = bounds.isEmpty ? CGRect(origin: .zero, size: desktop.size) : bounds
            selection = RegionSelectionController.defaultSelection(in: area, desktop: desktop)
        }
        selection = clampToDesktop(selection)
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    func installTracking() {
        removeTracking()
        // Monitor global: permite seguir el drag al cruzar monitores sin perder eventos.
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            Task { @MainActor in
                self?.handleExternal(event)
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            self?.handleExternal(event)
            return event
        }
    }

    func removeTracking() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    func confirm() {
        let clamped = clamp(selection)
        guard clamped.width >= minSize, clamped.height >= minSize else { return }
        selection = clamped
        onComplete?(clamped)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
        ensureVisibleSelection()
    }

    override func resetCursorRects() {
        guard selection.width >= minSize, selection.height >= minSize else { return }
        addCursorRect(selection, cursor: .openHand)
        for handle in Handle.allCases {
            addCursorRect(handleRect(handle), cursor: handle.cursor)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = clamp(selection)

        // Oscurece alrededor del marco (más fiable que blendMode clear).
        dimColor.setFill()
        let top = CGRect(x: bounds.minX, y: rect.maxY, width: bounds.width, height: max(0, bounds.maxY - rect.maxY))
        let bottom = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: max(0, rect.minY - bounds.minY))
        let left = CGRect(x: bounds.minX, y: rect.minY, width: max(0, rect.minX - bounds.minX), height: rect.height)
        let right = CGRect(x: rect.maxX, y: rect.minY, width: max(0, bounds.maxX - rect.maxX), height: rect.height)
        if !top.isEmpty { top.fill() }
        if !bottom.isEmpty { bottom.fill() }
        if !left.isEmpty { left.fill() }
        if !right.isEmpty { right.fill() }

        // Separadores sutiles entre monitores.
        NSColor.white.withAlphaComponent(0.08).setStroke()
        for screen in NSScreen.screens {
            var local = screen.frame.offsetBy(dx: -desktopFrame.minX, dy: -desktopFrame.minY)
            local = local.intersection(bounds)
            guard !local.isNull, !local.isEmpty else { continue }
            let path = NSBezierPath(rect: local.insetBy(dx: 0.5, dy: 0.5))
            path.lineWidth = 1
            path.stroke()
        }

        borderColor.setStroke()
        let path = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
        path.lineWidth = 2
        path.stroke()

        NSColor.white.setFill()
        borderColor.setStroke()
        for handle in Handle.allCases {
            let hr = handleRect(handle, in: rect)
            let handlePath = NSBezierPath(ovalIn: hr)
            handlePath.fill()
            handlePath.lineWidth = 1
            handlePath.stroke()
        }

        let label = "\(Int(rect.width)) × \(Int(rect.height))"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = label.size(withAttributes: attrs)
        let labelOrigin = CGPoint(
            x: rect.midX - size.width / 2,
            y: min(rect.maxY + 10, bounds.maxY - size.height - 44)
        )
        NSColor.black.withAlphaComponent(0.55).setFill()
        NSBezierPath(
            roundedRect: CGRect(origin: labelOrigin, size: size).insetBy(dx: -6, dy: -3),
            xRadius: 6,
            yRadius: 6
        ).fill()
        label.draw(at: labelOrigin, withAttributes: attrs)

        drawConfirmButton()
        drawHint(L10n.t("Drag across displays · Edges to resize · Enter confirms · Esc cancels", es: "Arrastra entre monitores · Bordes para tamaño · Enter confirma · Esc cancela"))
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)

        if confirmButtonRect().contains(point) {
            confirm()
            return
        }

        for handle in Handle.allCases {
            if handleRect(handle).insetBy(dx: -4, dy: -4).contains(point) {
                dragMode = .resize(handle)
                dragStartPoint = point
                dragStartSelection = selection
                return
            }
        }

        if selection.contains(point) {
            dragMode = .move
            dragStartPoint = point
            dragStartSelection = selection
            NSCursor.closedHand.push()
            return
        }

        // Clic fuera: recentra manteniendo tamaño (puede caer en otro monitor).
        let size = selection.size
        selection = clamp(CGRect(
            x: point.x - size.width / 2,
            y: point.y - size.height / 2,
            width: size.width,
            height: size.height
        ))
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        applyDrag(to: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        endDrag()
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    private func handleExternal(_ event: NSEvent) {
        guard dragMode != nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        // locationInWindow de eventos globales puede no mapear bien; usar coords de pantalla.
        let screenPoint = NSEvent.mouseLocation
        let local = CGPoint(
            x: screenPoint.x - desktopFrame.minX,
            y: screenPoint.y - desktopFrame.minY
        )

        if event.type == .leftMouseDragged {
            applyDrag(to: local)
        } else if event.type == .leftMouseUp {
            endDrag()
        }
        _ = point
    }

    private func applyDrag(to point: CGPoint) {
        guard let dragMode else { return }
        let dx = point.x - dragStartPoint.x
        let dy = point.y - dragStartPoint.y

        switch dragMode {
        case .move:
            // Al mover entre monitores no recortamos a un solo screen: solo al escritorio virtual.
            selection = clampToDesktop(dragStartSelection.offsetBy(dx: dx, dy: dy))
        case .resize(let handle):
            selection = clampToDesktop(resized(from: dragStartSelection, handle: handle, dx: dx, dy: dy))
        }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    private func endDrag() {
        if case .move = dragMode {
            NSCursor.pop()
        }
        dragMode = nil
        selection = clampToDesktop(selection)
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    /// Permite que la región cruce monitores; solo limita al escritorio virtual.
    private func clampToDesktop(_ rect: CGRect) -> CGRect {
        var r = rect
        r.size.width = max(minSize, min(r.width, bounds.width))
        r.size.height = max(minSize, min(r.height, bounds.height))
        if r.minX < bounds.minX { r.origin.x = bounds.minX }
        if r.minY < bounds.minY { r.origin.y = bounds.minY }
        if r.maxX > bounds.maxX { r.origin.x = bounds.maxX - r.width }
        if r.maxY > bounds.maxY { r.origin.y = bounds.maxY - r.height }
        return r.integral
    }

    private func clamp(_ rect: CGRect) -> CGRect {
        clampToDesktop(rect)
    }

    private func resized(from start: CGRect, handle: Handle, dx: CGFloat, dy: CGFloat) -> CGRect {
        var r = start
        switch handle {
        case .left, .topLeft, .bottomLeft:
            r.origin.x = start.minX + dx
            r.size.width = start.width - dx
        case .right, .topRight, .bottomRight:
            r.size.width = start.width + dx
        default:
            break
        }
        switch handle {
        case .bottom, .bottomLeft, .bottomRight:
            r.origin.y = start.minY + dy
            r.size.height = start.height - dy
        case .top, .topLeft, .topRight:
            r.size.height = start.height + dy
        default:
            break
        }
        if r.width < minSize {
            if [.left, .topLeft, .bottomLeft].contains(handle) {
                r.origin.x = start.maxX - minSize
            }
            r.size.width = minSize
        }
        if r.height < minSize {
            if [.bottom, .bottomLeft, .bottomRight].contains(handle) {
                r.origin.y = start.maxY - minSize
            }
            r.size.height = minSize
        }
        return r
    }

    private func handleRect(_ handle: Handle, in rect: CGRect? = nil) -> CGRect {
        let r = rect ?? selection
        let s = handleSize
        let midX = r.midX - s / 2
        let midY = r.midY - s / 2
        switch handle {
        case .topLeft: return CGRect(x: r.minX - s / 2, y: r.maxY - s / 2, width: s, height: s)
        case .top: return CGRect(x: midX, y: r.maxY - s / 2, width: s, height: s)
        case .topRight: return CGRect(x: r.maxX - s / 2, y: r.maxY - s / 2, width: s, height: s)
        case .right: return CGRect(x: r.maxX - s / 2, y: midY, width: s, height: s)
        case .bottomRight: return CGRect(x: r.maxX - s / 2, y: r.minY - s / 2, width: s, height: s)
        case .bottom: return CGRect(x: midX, y: r.minY - s / 2, width: s, height: s)
        case .bottomLeft: return CGRect(x: r.minX - s / 2, y: r.minY - s / 2, width: s, height: s)
        case .left: return CGRect(x: r.minX - s / 2, y: midY, width: s, height: s)
        }
    }

    private func confirmButtonRect() -> CGRect {
        let rect = clamp(selection)
        let title = L10n.t("Done", es: "Listo")
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .bold),
        ]
        let size = title.size(withAttributes: attrs)
        let width = size.width + 28
        let height: CGFloat = 30
        return CGRect(
            x: rect.midX - width / 2,
            y: max(bounds.minY + 16, rect.minY - height - 14),
            width: width,
            height: height
        )
    }

    private func drawConfirmButton() {
        let button = confirmButtonRect()
        let fill = NSColor(calibratedRed: 0.15, green: 0.39, blue: 0.92, alpha: 1)
        fill.setFill()
        NSBezierPath(roundedRect: button, xRadius: 8, yRadius: 8).fill()
        let title = L10n.t("Done", es: "Listo")
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .bold),
            .foregroundColor: NSColor.white,
        ]
        let size = title.size(withAttributes: attrs)
        title.draw(
            at: CGPoint(x: button.midX - size.width / 2, y: button.midY - size.height / 2),
            withAttributes: attrs
        )
    }

    private func drawHint(_ text: String) {
        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.85),
        ]
        let hintSize = text.size(withAttributes: hintAttrs)
        // Anclar el hint al monitor principal para que no quede en el hueco entre pantallas.
        let main = NSScreen.main?.frame ?? desktopFrame
        let localMain = main.offsetBy(dx: -desktopFrame.minX, dy: -desktopFrame.minY)
        text.draw(
            at: CGPoint(
                x: localMain.midX - hintSize.width / 2,
                y: localMain.maxY - 48
            ),
            withAttributes: hintAttrs
        )
    }
}
