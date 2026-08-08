import AVFoundation
import CoreImage
import CoreMedia
import Foundation

/// Effect carried by a custom composition instruction.
enum TransitionCompositorEffect: Sendable {
    case passthrough(trackID: CMPersistentTrackID)
    case crossDissolve(from: CMPersistentTrackID, to: CMPersistentTrackID)
    case fadeToBlack(from: CMPersistentTrackID, to: CMPersistentTrackID)
}

/// Custom instruction for dissolve / fade / passthrough rendering.
///
/// Built-in `AVMutableVideoComposition` layer instructions fail (black / -12780) when
/// adjacent clips use different codecs (e.g. H.264 + HEVC). A custom compositor receives
/// already-decoded BGRA frames, so mixed codecs work.
final class TransitionCompositionInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing: Bool
    let containsTweening: Bool
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID
    let effect: TransitionCompositorEffect
    let renderSize: CGSize

    init(
        timeRange: CMTimeRange,
        effect: TransitionCompositorEffect,
        renderSize: CGSize,
        enablePostProcessing: Bool = false
    ) {
        self.timeRange = timeRange
        self.effect = effect
        self.renderSize = renderSize
        self.enablePostProcessing = enablePostProcessing

        // Always tween through the custom compositor. Passthrough shortcuts have left
        // AVPlayer/AVPlayerView stuck on a black frame with mixed-codec compositions.
        containsTweening = true
        passthroughTrackID = kCMPersistentTrackID_Invalid
        switch effect {
        case .passthrough(let trackID):
            requiredSourceTrackIDs = [NSNumber(value: trackID)]
        case .crossDissolve(let from, let to), .fadeToBlack(let from, let to):
            requiredSourceTrackIDs = [NSNumber(value: from), NSNumber(value: to)]
        }

        super.init()
    }
}

/// Core Image compositor — validated to render H.264 + HEVC dissolves in AVPlayer.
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

    /// Render synchronously — async hops were leaving the player without frames.
    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        autoreleasepool { render(request) }
    }

    private func render(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? TransitionCompositionInstruction,
              let output = request.renderContext.newPixelBuffer()
        else {
            // Last-resort blit so preview never stays permanently black.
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

        let result: CIImage
        switch instruction.effect {
        case .passthrough(let trackID):
            result = (fitted(trackID, request: request, extent: extent) ?? black).composited(over: black)

        case .crossDissolve(let fromID, let toID):
            let fromImg = fitted(fromID, request: request, extent: extent) ?? black
            let toImg = fitted(toID, request: request, extent: extent) ?? black
            let fromFaded = Self.withOpacity(fromImg, 1 - progress, extent: extent)
            let toFaded = Self.withOpacity(toImg, progress, extent: extent)
            result = toFaded.composited(over: fromFaded.composited(over: black))

        case .fadeToBlack(let fromID, let toID):
            if progress < 0.5 {
                let local = progress * 2
                let fromImg = fitted(fromID, request: request, extent: extent) ?? black
                result = Self.withOpacity(fromImg, 1 - local, extent: extent).composited(over: black)
            } else {
                let local = (progress - 0.5) * 2
                let toImg = fitted(toID, request: request, extent: extent) ?? black
                result = Self.withOpacity(toImg, local, extent: extent).composited(over: black)
            }
        }

        ciContext.render(
            result,
            to: output,
            bounds: extent,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        request.finish(withComposedVideoFrame: output)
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
        let image = CIImage(cvPixelBuffer: source)
        ciContext.render(image, to: destination, bounds: extent, colorSpace: CGColorSpaceCreateDeviceRGB())
    }

    private func clear(_ buffer: CVPixelBuffer) {
        let w = CVPixelBufferGetWidth(buffer)
        let h = CVPixelBufferGetHeight(buffer)
        let extent = CGRect(x: 0, y: 0, width: w, height: h)
        let black = CIImage(color: .black).cropped(to: extent)
        ciContext.render(black, to: buffer, bounds: extent, colorSpace: CGColorSpaceCreateDeviceRGB())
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
