import AVFoundation
import Foundation

/// Records webcam to a MOV alongside screen capture when enabled.
@MainActor
final class CameraCaptureService: NSObject {
    private var session: AVCaptureSession?
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var outputURL: URL?
    private var startTime: CMTime?

    var isRunning: Bool { session?.isRunning == true }

    func start(to url: URL, device: AVCaptureDevice?) throws {
        stop()
        outputURL = url
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }

        let session = AVCaptureSession()
        session.beginConfiguration()
        session.sessionPreset = .high
        let cam = device ?? AVCaptureDevice.default(for: .video)
        guard let cam,
              let camInput = try? AVCaptureDeviceInput(device: cam),
              session.canAddInput(camInput)
        else {
            throw NSError(domain: "CameraCaptureService", code: 1, userInfo: [
                NSLocalizedDescriptionKey: L10n.t("No camera available.", es: "No hay cámara disponible.")
            ])
        }
        session.addInput(camInput)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ]
        output.setSampleBufferDelegate(self, queue: DispatchQueue(label: "flowrecorder.camera"))
        guard session.canAddOutput(output) else {
            throw NSError(domain: "CameraCaptureService", code: 2)
        }
        session.addOutput(output)
        session.commitConfiguration()

        let writer = try AVAssetWriter(url: url, fileType: .mov)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 1280,
            AVVideoHeightKey: 720
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: nil
        )
        guard writer.canAdd(input) else { throw NSError(domain: "CameraCaptureService", code: 3) }
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        self.session = session
        self.writer = writer
        self.input = input
        self.adaptor = adaptor
        session.startRunning()
    }

    func stop() -> URL? {
        session?.stopRunning()
        session = nil
        input?.markAsFinished()
        let url = outputURL
        if let writer {
            let group = DispatchGroup()
            group.enter()
            writer.finishWriting { group.leave() }
            group.wait()
        }
        writer = nil
        input = nil
        adaptor = nil
        startTime = nil
        outputURL = nil
        return url
    }
}

extension CameraCaptureService: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixel = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        Task { @MainActor in
            guard let input = self.input, input.isReadyForMoreMediaData,
                  let adaptor = self.adaptor
            else { return }
            if self.startTime == nil {
                self.startTime = pts
                self.writer?.startSession(atSourceTime: .zero)
            }
            let start = self.startTime ?? pts
            let relative = CMTimeSubtract(pts, start)
            adaptor.append(pixel, withPresentationTime: relative)
        }
    }
}
