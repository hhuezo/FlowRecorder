import AVFoundation
import Foundation
import Speech

enum CaptionGenerator {
    static func generate(from audioURL: URL, localeIdentifier: String) async throws -> [CaptionCue] {
        let authorized = await requestAuth()
        guard authorized else {
            throw NSError(domain: "CaptionGenerator", code: 1, userInfo: [
                NSLocalizedDescriptionKey: L10n.t(
                    "Speech recognition permission is required.",
                    es: "Se necesita permiso de reconocimiento de voz."
                )
            ])
        }

        let locale = Locale(identifier: localeIdentifier)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw NSError(domain: "CaptionGenerator", code: 2, userInfo: [
                NSLocalizedDescriptionKey: L10n.t(
                    "Speech recognition is not available for this language.",
                    es: "El reconocimiento de voz no está disponible para este idioma."
                )
            ])
        }

        let request = SFSpeechURLRecognitionRequest(url: audioURL)
        request.shouldReportPartialResults = false
        request.requiresOnDeviceRecognition = true

        return try await withCheckedThrowingContinuation { cont in
            recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    cont.resume(throwing: error)
                    return
                }
                guard let result, result.isFinal else { return }
                var cues: [CaptionCue] = []
                for segment in result.bestTranscription.segments {
                    let start = TimeInterval(segment.timestamp)
                    let end = start + max(TimeInterval(segment.duration), 0.4)
                    let text = segment.substring.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    cues.append(CaptionCue(id: UUID(), start: start, end: end, text: text))
                }
                if cues.isEmpty {
                    let full = result.bestTranscription.formattedString
                    if !full.isEmpty {
                        cues = [CaptionCue(id: UUID(), start: 0, end: 3, text: full)]
                    }
                }
                cont.resume(returning: mergeCues(cues))
            }
        }
    }

    static func srt(from cues: [CaptionCue]) -> String {
        var lines: [String] = []
        for (index, cue) in cues.enumerated() {
            lines.append("\(index + 1)")
            lines.append("\(formatSRT(cue.start)) --> \(formatSRT(cue.end))")
            lines.append(cue.text)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func requestAuth() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
    }

    private static func mergeCues(_ cues: [CaptionCue]) -> [CaptionCue] {
        guard !cues.isEmpty else { return [] }
        var merged: [CaptionCue] = []
        var current = cues[0]
        for next in cues.dropFirst() {
            if next.start - current.end < 0.35, (current.text + " " + next.text).count < 72 {
                current.end = next.end
                current.text += " " + next.text
            } else {
                merged.append(current)
                current = next
            }
        }
        merged.append(current)
        return merged
    }

    private static func formatSRT(_ time: TimeInterval) -> String {
        let totalMs = Int((time * 1000).rounded())
        let ms = totalMs % 1000
        let totalSec = totalMs / 1000
        let s = totalSec % 60
        let m = (totalSec / 60) % 60
        let h = totalSec / 3600
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
    }
}
