import AppKit
import AVFoundation
import CoreImage
import CoreMedia
import Foundation

/// Effect carried by a custom composition instruction.
enum TransitionCompositorEffect: Sendable {
    case passthrough(trackID: CMPersistentTrackID)
    case crossDissolve(from: CMPersistentTrackID, to: CMPersistentTrackID)
    case fadeToBlack(from: CMPersistentTrackID, to: CMPersistentTrackID)
    case fadeFromBlack(from: CMPersistentTrackID, to: CMPersistentTrackID)
    case wipe(from: CMPersistentTrackID, to: CMPersistentTrackID)
    case push(from: CMPersistentTrackID, to: CMPersistentTrackID)
}

/// Normalized privacy blur rect (top-left origin, 0...1), applied with CIGaussianBlur.
struct PrivacyBlurRegion: Sendable {
    let start: TimeInterval
    let end: TimeInterval
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let radius: Double
}

final class TransitionCompositionInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing: Bool
    let containsTweening: Bool
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID
    let effect: TransitionCompositorEffect
    let renderSize: CGSize
    let chromaKeyEnabled: Bool
    let chromaKeyHex: String
    let chromaTolerance: Double
    let blurRegions: [PrivacyBlurRegion]

    init(
        timeRange: CMTimeRange,
        effect: TransitionCompositorEffect,
        renderSize: CGSize,
        enablePostProcessing: Bool = false,
        chromaKeyEnabled: Bool = false,
        chromaKeyHex: String = "#00FF00",
        chromaTolerance: Double = 0.28,
        blurRegions: [PrivacyBlurRegion] = []
    ) {
        self.timeRange = timeRange
        self.effect = effect
        self.renderSize = renderSize
        self.enablePostProcessing = enablePostProcessing
        self.chromaKeyEnabled = chromaKeyEnabled
        self.chromaKeyHex = chromaKeyHex
        self.chromaTolerance = chromaTolerance
        self.blurRegions = blurRegions
        containsTweening = true
        passthroughTrackID = kCMPersistentTrackID_Invalid
        switch effect {
        case .passthrough(let trackID):
            requiredSourceTrackIDs = [NSNumber(value: trackID)]
        case .crossDissolve(let from, let to),
             .fadeToBlack(let from, let to),
             .fadeFromBlack(let from, let to),
             .wipe(let from, let to),
             .push(let from, let to):
            requiredSourceTrackIDs = [NSNumber(value: from), NSNumber(value: to)]
        }
        super.init()
    }
}

final class TransitionVideoCompositor: NSObject, AVVideoCompositing {
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    var sourcePixelBufferAttributes: [String: Any]? = [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        kCVPixelBufferMetalCompatibilityKey as String: true,
        kCVPixelBufferOpenGLCompatibilityKey as String: true
    ]

    var requiredPixelBufferAttributesForRenderContext: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        kCVPixelBufferMetalCompatibilityKey as String: true,
        kCVPixelBufferOpenGLCompatibilityKey as String: true
    ]

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}
    func cancelAllPendingVideoCompositionRequests() {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        autoreleasepool { render(request) }
    }

    private func render(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? TransitionCompositionInstruction,
              let output = request.renderContext.newPixelBuffer()
        else {
            if let output = request.renderContext.newPixelBuffer() {
                if let id = (request.sourceTrackIDs.first as? NSNumber)?.int32Value,
                   let buffer = request.sourceFrame(byTrackID: id) {
                    blit(buffer, to: output)
                    request.finish(withComposedVideoFrame: output)
                    return
                }
                clear(output)
                request.finish(withComposedVideoFrame: output)
                return
            }
            request.finish(with: TransitionCompositorError.missingBuffer)
            return
        }

        let extent = CGRect(origin: .zero, size: instruction.renderSize)
        let black = CIImage(color: .black).cropped(to: extent)
        let progress = Self.progress(at: request.compositionTime, in: instruction.timeRange)

        func keyed(_ image: CIImage?) -> CIImage? {
            guard var image else { return nil }
            if instruction.chromaKeyEnabled {
                image = image.applyingChromaKey(
                    hex: instruction.chromaKeyHex,
                    tolerance: instruction.chromaTolerance
                )
            }
            return image
        }

        let result: CIImage
        switch instruction.effect {
        case .passthrough(let trackID):
            let img = keyed(fitted(trackID, request: request, extent: extent)) ?? black
            result = img.composited(over: black)

        case .crossDissolve(let fromID, let toID):
            let fromImg = fitted(fromID, request: request, extent: extent) ?? black
            let toImg = keyed(fitted(toID, request: request, extent: extent)) ?? black
            result = Self.withOpacity(toImg, progress, extent: extent)
                .composited(over: Self.withOpacity(fromImg, 1 - progress, extent: extent).composited(over: black))

        case .fadeToBlack(let fromID, let toID):
            if progress < 0.5 {
                let local = progress * 2
                let fromImg = fitted(fromID, request: request, extent: extent) ?? black
                result = Self.withOpacity(fromImg, 1 - local, extent: extent).composited(over: black)
            } else {
                let local = (progress - 0.5) * 2
                let toImg = keyed(fitted(toID, request: request, extent: extent)) ?? black
                result = Self.withOpacity(toImg, local, extent: extent).composited(over: black)
            }

        case .fadeFromBlack(let fromID, let toID):
            // Inverse feel: hold incoming under a rising black veil then reveal.
            if progress < 0.5 {
                let local = progress * 2
                let toImg = keyed(fitted(toID, request: request, extent: extent)) ?? black
                result = Self.withOpacity(toImg, local, extent: extent).composited(over: black)
            } else {
                let local = (progress - 0.5) * 2
                let fromImg = fitted(fromID, request: request, extent: extent) ?? black
                let toImg = keyed(fitted(toID, request: request, extent: extent)) ?? black
                result = Self.withOpacity(toImg, 1, extent: extent)
                    .composited(over: Self.withOpacity(fromImg, 1 - local, extent: extent).composited(over: black))
            }

        case .wipe(let fromID, let toID):
            let fromImg = fitted(fromID, request: request, extent: extent) ?? black
            let toImg = keyed(fitted(toID, request: request, extent: extent)) ?? black
            let cut = extent.width * progress
            let left = toImg.cropped(to: CGRect(x: 0, y: 0, width: cut, height: extent.height))
            let right = fromImg.cropped(to: CGRect(x: cut, y: 0, width: extent.width - cut, height: extent.height))
            result = left.composited(over: right.composited(over: black)).cropped(to: extent)

        case .push(let fromID, let toID):
            let fromImg = fitted(fromID, request: request, extent: extent) ?? black
            let toImg = keyed(fitted(toID, request: request, extent: extent)) ?? black
            let dx = extent.width * progress
            let movedFrom = fromImg.transformed(by: CGAffineTransform(translationX: -dx, y: 0))
            let movedTo = toImg.transformed(by: CGAffineTransform(translationX: extent.width - dx, y: 0))
            result = movedTo.composited(over: movedFrom.composited(over: black)).cropped(to: extent)
        }

        let blurred = Self.applyPrivacyBlurs(
            result,
            regions: instruction.blurRegions,
            at: request.compositionTime.seconds,
            extent: extent
        )
        ciContext.render(blurred, to: output, bounds: extent, colorSpace: CGColorSpaceCreateDeviceRGB())
        request.finish(withComposedVideoFrame: output)
    }

    /// Gaussian-blur normalized rects (top-left UI coords → CI bottom-left).
    private static func applyPrivacyBlurs(
        _ image: CIImage,
        regions: [PrivacyBlurRegion],
        at time: TimeInterval,
        extent: CGRect
    ) -> CIImage {
        guard !regions.isEmpty else { return image }
        var output = image
        for region in regions where time >= region.start && time <= region.end {
            let w = max(region.width * extent.width, 1)
            let h = max(region.height * extent.height, 1)
            let x = region.x * extent.width
            // Callouts use top-left; CI uses bottom-left.
            let y = extent.height - (region.y * extent.height) - h
            let rect = CGRect(x: x, y: y, width: w, height: h).integral
                .intersection(extent)
            guard rect.width > 1, rect.height > 1 else { continue }

            // CIGaussianBlur softens edges; clamp + crop keeps the patch in place.
            let sigma = max(region.radius * 0.55, 2)
            let patch = image
                .cropped(to: rect)
                .clampedToExtent()
                .applyingGaussianBlur(sigma: sigma)
                .cropped(to: rect)
            output = patch.composited(over: output)
        }
        return output.cropped(to: extent)
    }

    private func fitted(
        _ trackID: CMPersistentTrackID,
        request: AVAsynchronousVideoCompositionRequest,
        extent: CGRect
    ) -> CIImage? {
        guard let buffer = request.sourceFrame(byTrackID: trackID) else { return nil }
        var image = CIImage(cvPixelBuffer: buffer)
        let iw = max(image.extent.width, 1)
        let ih = max(image.extent.height, 1)
        let scale = min(extent.width / iw, extent.height / ih)
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let tx = (extent.width - iw * scale) * 0.5
        let ty = (extent.height - ih * scale) * 0.5
        return image
            .transformed(by: CGAffineTransform(translationX: tx, y: ty))
            .cropped(to: extent)
    }

    private func blit(_ source: CVPixelBuffer, to destination: CVPixelBuffer) {
        let w = CVPixelBufferGetWidth(destination)
        let h = CVPixelBufferGetHeight(destination)
        let extent = CGRect(x: 0, y: 0, width: w, height: h)
        ciContext.render(CIImage(cvPixelBuffer: source), to: destination, bounds: extent, colorSpace: CGColorSpaceCreateDeviceRGB())
    }

    private func clear(_ buffer: CVPixelBuffer) {
        let w = CVPixelBufferGetWidth(buffer)
        let h = CVPixelBufferGetHeight(buffer)
        let extent = CGRect(x: 0, y: 0, width: w, height: h)
        ciContext.render(CIImage(color: .black).cropped(to: extent), to: buffer, bounds: extent, colorSpace: CGColorSpaceCreateDeviceRGB())
    }

    private static func progress(at time: CMTime, in range: CMTimeRange) -> CGFloat {
        let start = range.start.seconds
        let duration = max(range.duration.seconds, 0.0001)
        return CGFloat(min(max((time.seconds - start) / duration, 0), 1))
    }

    private static func withOpacity(_ image: CIImage, _ opacity: CGFloat, extent: CGRect) -> CIImage {
        let clamped = min(max(opacity, 0), 1)
        if clamped >= 0.999 { return image.cropped(to: extent) }
        if clamped <= 0.001 { return CIImage(color: .clear).cropped(to: extent) }
        return image
            .applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: clamped)
            ])
            .cropped(to: extent)
    }
}

private enum TransitionCompositorError: Error {
    case missingBuffer
}

extension CIImage {
    /// Simple green-screen style key using a color cube.
    func applyingChromaKey(hex: String, tolerance: Double) -> CIImage {
        let color = NSColor(chromaHex: hex)
        var r: CGFloat = 0, g: CGFloat = 1, b: CGFloat = 0, a: CGFloat = 1
        color.usingColorSpace(.deviceRGB)?.getRed(&r, green: &g, blue: &b, alpha: &a)
        let tol = CGFloat(min(max(tolerance, 0.05), 0.8))
        return chromaKeyedImage(keyRed: r, keyGreen: g, keyBlue: b, tolerance: tol)
    }

    private func chromaKeyedImage(keyRed: CGFloat, keyGreen: CGFloat, keyBlue: CGFloat, tolerance: CGFloat) -> CIImage {
        let size = 64
        var cube = [Float](repeating: 0, count: size * size * size * 4)
        let inv = 1.0 / Float(size - 1)
        let kr = Float(keyRed), kg = Float(keyGreen), kb = Float(keyBlue)
        let tol = Float(tolerance)
        for bIdx in 0..<size {
            for gIdx in 0..<size {
                for rIdx in 0..<size {
                    let rf = Float(rIdx) * inv
                    let gf = Float(gIdx) * inv
                    let bf = Float(bIdx) * inv
                    let dist = sqrt(pow(rf - kr, 2) + pow(gf - kg, 2) + pow(bf - kb, 2))
                    let alpha: Float
                    if dist < tol * 0.55 {
                        alpha = 0
                    } else if dist < tol {
                        alpha = (dist - tol * 0.55) / max(tol * 0.45, 0.001)
                    } else {
                        alpha = 1
                    }
                    let idx = ((bIdx * size + gIdx) * size + rIdx) * 4
                    cube[idx] = rf
                    cube[idx + 1] = gf
                    cube[idx + 2] = bf
                    cube[idx + 3] = min(max(alpha, 0), 1)
                }
            }
        }
        let data = cube.withUnsafeBufferPointer { Data(buffer: $0) }
        return applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": size,
            "inputCubeData": data
        ])
    }
}

private extension NSColor {
    convenience init(chromaHex: String) {
        var hex = chromaHex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if hex.hasPrefix("#") { hex.removeFirst() }
        var value: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&value)
        let r = CGFloat((value & 0xFF0000) >> 16) / 255
        let g = CGFloat((value & 0x00FF00) >> 8) / 255
        let b = CGFloat(value & 0x0000FF) / 255
        self.init(calibratedRed: r, green: g, blue: b, alpha: 1)
    }
}
