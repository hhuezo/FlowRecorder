import AVFoundation
import Foundation

/// Tiny synthesized click WAV written once into Application Support, used for export mix + preview.
enum ClickSoundSynthesizer {
    static var clickURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("FlowRecorder", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("click.wav")
    }

    @discardableResult
    static func ensureClickFile() -> URL {
        let url = clickURL
        if FileManager.default.fileExists(atPath: url.path) { return url }
        writeClickWAV(to: url)
        return url
    }

    private static func writeClickWAV(to url: URL) {
        let sampleRate: Double = 44_100
        let duration = 0.045
        let n = Int(sampleRate * duration)
        var samples = [Int16](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / sampleRate
            let env = exp(-t * 55)
            let tone = sin(2 * .pi * 1_800 * t) * 0.55 + sin(2 * .pi * 3_200 * t) * 0.25
            samples[i] = Int16(max(-1, min(1, tone * env)) * Double(Int16.max - 1))
        }

        var header = Data()
        func appendU32(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { header.append(contentsOf: $0) }
        }
        func appendU16(_ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { header.append(contentsOf: $0) }
        }

        let dataSize = UInt32(samples.count * 2)
        header.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // RIFF
        appendU32(36 + dataSize)
        header.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // WAVE
        header.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // fmt
        appendU32(16)
        appendU16(1) // PCM
        appendU16(1) // mono
        appendU32(UInt32(sampleRate))
        appendU32(UInt32(sampleRate * 2))
        appendU16(2)
        appendU16(16)
        header.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // data
        appendU32(dataSize)
        var body = header
        samples.withUnsafeBufferPointer { buf in
            body.append(UnsafeBufferPointer(start: UnsafeRawPointer(buf.baseAddress!).assumingMemoryBound(to: UInt8.self), count: samples.count * 2))
        }
        // Safer sample append:
        body = header
        for s in samples {
            var le = s.littleEndian
            withUnsafeBytes(of: &le) { body.append(contentsOf: $0) }
        }
        try? body.write(to: url)
    }
}
