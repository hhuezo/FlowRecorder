import AppKit
import Foundation

/// Samples mouse position and clicks during a recording session.
/// Coordinates are normalized to the capture display/region (top-left origin, 0...1).
final class CursorEventTracker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "hhuezo.FlowRecorder.cursorTracker")
    private var outputURL: URL?
    private var captureRect: CGRect = .zero
    private var startedAt: Date?
    private var pausedElapsed: TimeInterval = 0
    private var pauseStartedAt: Date?
    private var isPaused = false
    private var isRunning = false
    private var sampleTimer: DispatchSourceTimer?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var fileHandle: FileHandle?
    private var lastWritten: CursorEvent?
    private let encoder = JSONEncoder()

    func start(outputURL: URL, captureRect: CGRect) {
        queue.sync {
            stopLocked()
            self.outputURL = outputURL
            self.captureRect = captureRect
            self.startedAt = Date()
            self.pausedElapsed = 0
            self.pauseStartedAt = nil
            self.isPaused = false
            self.isRunning = true
            self.lastWritten = nil

            FileManager.default.createFile(atPath: outputURL.path, contents: nil)
            self.fileHandle = FileHandle(forWritingAtPath: outputURL.path)

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 1.0 / 30.0)
            timer.setEventHandler { [weak self] in
                self?.sampleMove()
            }
            timer.resume()
            sampleTimer = timer
        }

        DispatchQueue.main.async { [weak self] in
            self?.installClickMonitors()
        }
    }

    func setPaused(_ paused: Bool) {
        queue.sync {
            guard isRunning else { return }
            if paused {
                guard !isPaused else { return }
                isPaused = true
                pauseStartedAt = Date()
            } else {
                guard isPaused else { return }
                if let pauseStartedAt {
                    pausedElapsed += Date().timeIntervalSince(pauseStartedAt)
                }
                pauseStartedAt = nil
                isPaused = false
            }
        }
    }

    func stop() {
        DispatchQueue.main.async { [weak self] in
            self?.removeClickMonitors()
        }
        queue.sync {
            stopLocked()
        }
    }

    private func stopLocked() {
        sampleTimer?.cancel()
        sampleTimer = nil
        try? fileHandle?.close()
        fileHandle = nil
        isRunning = false
        startedAt = nil
    }

    private func installClickMonitors() {
        removeClickMonitors()
        let handler: (NSEvent) -> Void = { [weak self] event in
            self?.recordClick(from: event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            handler(event)
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: handler)
    }

    private func removeClickMonitors() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
    }

    private func sampleMove() {
        guard isRunning, !isPaused, let startedAt else { return }
        // CGEvent / NSEvent.mouseLocation: bottom-left global, same as captureRectGlobal.
        let point = CGEvent(source: nil)?.location ?? .zero
        writeNormalized(point: point, kind: .move, startedAt: startedAt)
    }

    private func recordClick(from event: NSEvent) {
        queue.async { [weak self] in
            guard let self, self.isRunning, !self.isPaused, let startedAt = self.startedAt else { return }
            self.writeNormalized(point: NSEvent.mouseLocation, kind: .click, startedAt: startedAt)
        }
    }

    private func writeNormalized(point: CGPoint, kind: CursorEvent.Kind, startedAt: Date) {
        guard captureRect.width > 1, captureRect.height > 1 else { return }

        // NSEvent.mouseLocation / CGEvent: bottom-left origin in global screen space.
        let x = (point.x - captureRect.minX) / captureRect.width
        let yFromBottom = (point.y - captureRect.minY) / captureRect.height
        let y = 1 - yFromBottom // top-left normalized for video overlays

        let clampedX = min(max(x, 0), 1)
        let clampedY = min(max(y, 0), 1)

        var elapsed = Date().timeIntervalSince(startedAt) - pausedElapsed
        if let pauseStartedAt, isPaused {
            elapsed = pauseStartedAt.timeIntervalSince(startedAt) - pausedElapsed
        }
        elapsed = max(0, elapsed)

        if kind == .move, let last = lastWritten, last.kind == .move {
            let dx = abs(last.x - clampedX)
            let dy = abs(last.y - clampedY)
            if dx < 0.002 && dy < 0.002 { return }
        }

        let event = CursorEvent(time: elapsed, x: clampedX, y: clampedY, kind: kind)
        guard let data = try? encoder.encode(event),
              var line = String(data: data, encoding: .utf8)
        else { return }
        line.append("\n")
        if let payload = line.data(using: .utf8) {
            fileHandle?.write(payload)
        }
        lastWritten = event
    }
}
