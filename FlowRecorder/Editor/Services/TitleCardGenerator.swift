import AppKit
import AVFoundation
import Foundation

/// Renders title backgrounds to silent H.264 MOV clips for the timeline.
/// Title/subtitle text is added separately as editable callouts.
enum TitleCardGenerator {
    /// Solid (or accent-bar) background without baked-in text.
    static func generateBackground(
        size: CGSize,
        duration: TimeInterval,
        backgroundHex: String = "#0F1115",
        accentHex: String = "#2563EB",
        showAccentBar: Bool = true,
        into folder: URL
    ) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let output = folder.appendingPathComponent("TitleBG-\(stamp).mov")
        if FileManager.default.fileExists(atPath: output.path) {
            try FileManager.default.removeItem(at: output)
        }
        let even = evenSize(size)
        let image = renderBackgroundImage(
            size: even,
            backgroundHex: backgroundHex,
            accentHex: accentHex,
            showAccentBar: showAccentBar
        )
        try writeSilentVideo(image: image, size: even, duration: max(duration, 0.5), to: output)
        return output
    }

    /// Legacy helper: baked title card (prefer background + callouts for editability).
    static func generate(
        title: String,
        subtitle: String?,
        size: CGSize,
        duration: TimeInterval,
        backgroundHex: String = "#0F1115",
        accentHex: String = "#2563EB",
        into folder: URL
    ) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let output = folder.appendingPathComponent("Title-\(stamp).mov")
        if FileManager.default.fileExists(atPath: output.path) {
            try FileManager.default.removeItem(at: output)
        }

        let even = evenSize(size)
        let image = renderImage(
            title: title,
            subtitle: subtitle,
            size: even,
            backgroundHex: backgroundHex,
            accentHex: accentHex
        )
        try writeSilentVideo(image: image, size: even, duration: max(duration, 0.5), to: output)
        return output
    }

    static func writeSilentVideo(image: CGImage, size: CGSize, duration: TimeInterval, to url: URL) throws {
        try writeSilentVideoImpl(image: image, size: evenSize(size), duration: duration, to: url)
    }

    private static func evenSize(_ size: CGSize) -> CGSize {
        CGSize(
            width: max(floor(size.width / 2) * 2, 2),
            height: max(floor(size.height / 2) * 2, 2)
        )
    }

    private static func renderBackgroundImage(
        size: CGSize,
        backgroundHex: String,
        accentHex: String,
        showAccentBar: Bool
    ) -> CGImage {
        let width = Int(max(size.width, 2).rounded())
        let height = Int(max(size.height, 2).rounded())
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            fatalError("TitleCardGenerator: cannot create context")
        }
        ctx.setFillColor(EditorColor.cgColor(hex: backgroundHex))
        ctx.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        if showAccentBar {
            ctx.setFillColor(EditorColor.cgColor(hex: accentHex, alpha: 0.85))
            ctx.fill(CGRect(x: 0, y: CGFloat(height) * 0.42, width: CGFloat(width), height: 4))
        }
        return ctx.makeImage()!
    }

    private static func renderImage(
        title: String,
        subtitle: String?,
        size: CGSize,
        backgroundHex: String,
        accentHex: String
    ) -> CGImage {
        let width = Int(max(size.width, 2).rounded())
        let height = Int(max(size.height, 2).rounded())
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            fatalError("TitleCardGenerator: cannot create context")
        }

        ctx.setFillColor(EditorColor.cgColor(hex: backgroundHex))
        ctx.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        ctx.setFillColor(EditorColor.cgColor(hex: accentHex, alpha: 0.85))
        ctx.fill(CGRect(x: 0, y: CGFloat(height) * 0.42, width: CGFloat(width), height: 4))

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: min(size.width * 0.055, 64), weight: .bold),
            .foregroundColor: NSColor.white
        ]
        let titleStr = NSAttributedString(string: title, attributes: titleAttrs)
        let titleSize = titleStr.size()
        let titlePoint = CGPoint(
            x: (CGFloat(width) - titleSize.width) * 0.5,
            y: CGFloat(height) * 0.48
        )
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        titleStr.draw(at: titlePoint)
        if let subtitle, !subtitle.isEmpty {
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: min(size.width * 0.028, 28), weight: .medium),
                .foregroundColor: NSColor.white.withAlphaComponent(0.7)
            ]
            let subStr = NSAttributedString(string: subtitle, attributes: subAttrs)
            let subSize = subStr.size()
            subStr.draw(at: CGPoint(
                x: (CGFloat(width) - subSize.width) * 0.5,
                y: CGFloat(height) * 0.38
            ))
        }
        NSGraphicsContext.restoreGraphicsState()

        return ctx.makeImage()!
    }

    private static func writeSilentVideoImpl(image: CGImage, size: CGSize, duration: TimeInterval, to url: URL) throws {
        // Run off the main thread so `finishWriting` cannot deadlock the UI.
        let box = WriteResultBox()
        let sem = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try writeSilentVideoSync(image: image, size: size, duration: duration, to: url)
            } catch {
                box.error = error
            }
            sem.signal()
        }
        sem.wait()
        if let error = box.error { throw error }
    }

    private static func writeSilentVideoSync(image: CGImage, size: CGSize, duration: TimeInterval, to url: URL) throws {
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        guard width >= 2, height >= 2, width % 2 == 0, height % 2 == 0 else {
            throw NSError(domain: "TitleCardGenerator", code: 10, userInfo: [
                NSLocalizedDescriptionKey: L10n.t(
                    "Invalid title card size.",
                    es: "Tamaño de título no válido."
                )
            ])
        }

        let writer = try AVAssetWriter(url: url, fileType: .mov)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: width * height * 4,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: 30
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )
        guard writer.canAdd(input) else {
            throw NSError(domain: "TitleCardGenerator", code: 1, userInfo: [
                NSLocalizedDescriptionKey: L10n.t(
                    "Could not create the title video track.",
                    es: "No se pudo crear la pista de vídeo del título."
                )
            ])
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? NSError(domain: "TitleCardGenerator", code: 5, userInfo: [
                NSLocalizedDescriptionKey: L10n.t(
                    "Could not start writing the title card.",
                    es: "No se pudo empezar a escribir la tarjeta de título."
                )
            ])
        }
        writer.startSession(atSourceTime: .zero)

        // Still image: few frames are enough (stretched by presentation timestamps).
        let fps: Int32 = 30
        let frameCount = max(Int((duration * Double(fps)).rounded()), 1)
        let timescale: CMTimeScale = fps

        for index in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                Thread.sleep(forTimeInterval: 0.002)
            }
            guard let buffer = makePixelBuffer(from: image, width: width, height: height) else {
                throw NSError(domain: "TitleCardGenerator", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: L10n.t(
                        "Could not create a title frame.",
                        es: "No se pudo crear un fotograma del título."
                    )
                ])
            }
            let time = CMTime(value: CMTimeValue(index), timescale: timescale)
            guard adaptor.append(buffer, withPresentationTime: time) else {
                throw writer.error ?? NSError(domain: "TitleCardGenerator", code: 6, userInfo: [
                    NSLocalizedDescriptionKey: L10n.t(
                        "Could not write a title frame.",
                        es: "No se pudo escribir un fotograma del título."
                    )
                ])
            }
        }

        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frameCount), timescale: timescale))

        let finishSem = DispatchSemaphore(value: 0)
        writer.finishWriting { finishSem.signal() }
        finishSem.wait()

        guard writer.status == .completed else {
            throw writer.error ?? NSError(domain: "TitleCardGenerator", code: 4, userInfo: [
                NSLocalizedDescriptionKey: L10n.t(
                    "Could not finish the title card.",
                    es: "No se pudo finalizar la tarjeta de título."
                )
            ])
        }
    }

    private static func makePixelBuffer(from image: CGImage, width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }

        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}

private final class WriteResultBox: @unchecked Sendable {
    var error: Error?
}
