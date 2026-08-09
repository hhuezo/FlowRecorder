import AppKit
import AVFoundation
import CoreMedia
import CoreText
import Foundation
import QuartzCore

enum CompositionBuilderError: LocalizedError {
    case emptyTimeline
    case buildFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyTimeline:
            return L10n.t("The timeline is empty.", es: "La línea de tiempo está vacía.")
        case .buildFailed(let message):
            return L10n.tf("Could not build the composition: %@", es: "No se pudo crear la composición: %@", message)
        }
    }
}

struct BuiltComposition {
    let composition: AVMutableComposition
    let videoComposition: AVMutableVideoComposition?
    let audioMix: AVAudioMix?
    let duration: CMTime
    let renderSize: CGSize
}

enum CompositionBuilder {
    @MainActor
    static func build(
        project: EditorProject,
        cursorEvents: [CursorEvent] = [],
        applyZoomInComposition: Bool = true,
        includeOverlayLayers: Bool = false
    ) throws -> BuiltComposition {
        let videoTracks = project.tracks.filter { $0.kind == .video && !$0.clips.isEmpty }
        let audioTracks = project.tracks.filter { $0.kind == .audio }
        guard !videoTracks.isEmpty || audioTracks.contains(where: { !$0.clips.isEmpty }) else {
            throw CompositionBuilderError.emptyTimeline
        }

        let composition = AVMutableComposition()
        var naturalSize = project.renderSize.cgSize
        var endTime: CMTime = .zero

        var videoCompTracks: [VideoCompTrack] = []
        var transitionWindows: [TransitionWindow] = []

        // Opaque stacking without transitions: one flattened track (avoids black preview).
        // With transitions: contiguous A/B lanes + custom CI compositor. Empty mid-track
        // gaps on any video lane make AVFoundation fail with -12135 (black preview).
        let needsAlphaCompositing =
            !project.transitions.isEmpty
            || videoTracks.contains { $0.effectiveOpacity < 0.999 }
            || videoTracks.contains { $0.clips.contains(where: \.hasCustomLayout) }
            || videoTracks.contains { $0.clips.contains(where: \.chromaKeyEnabled) }

        if !needsAlphaCompositing {
            videoCompTracks = buildTopmostFlattenedVideoCompTrack(
                from: videoTracks,
                into: composition,
                naturalSize: &naturalSize,
                endTime: &endTime
            )
        } else {
            for (index, timelineTrack) in videoTracks.enumerated() {
                let trackTransitions = project.transitions.filter { $0.trackID == timelineTrack.id }
                let built = buildVideoCompTracks(
                    for: timelineTrack,
                    transitions: trackTransitions,
                    into: composition,
                    isBaseTrack: index == 0,
                    naturalSize: &naturalSize,
                    endTime: &endTime,
                    transitionWindows: &transitionWindows
                )
                videoCompTracks.append(contentsOf: built)
            }
        }

        var mixParams: [AVMutableAudioMixInputParameters] = []

        if project.audioSeparated {
            let voiceBusy = voiceOccupiedRanges(project: project)
            for timelineTrack in audioTracks {
                guard !timelineTrack.clips.isEmpty,
                      let compTrack = composition.addMutableTrack(
                        withMediaType: .audio,
                        preferredTrackID: kCMPersistentTrackID_Invalid
                      )
                else { continue }

                let clips = timelineTrack.clips.sorted(by: { $0.timelineStart < $1.timelineStart })
                for clip in clips {
                    insertAudioClip(clip, into: compTrack, endTime: &endTime)
                }

                var trackGain = timelineTrack.effectiveVolume
                trackGain *= micProcessingGain(
                    isMicrophone: timelineTrack.name.localizedCaseInsensitiveContains("mic")
                        || timelineTrack.name.localizedCaseInsensitiveContains("micrófono"),
                    settings: project.audioProcessing
                )
                let params = AVMutableAudioMixInputParameters(track: compTrack)
                let duck = (timelineTrack.isMusicTrack && project.musicDucking.enabled)
                    ? Float(project.musicDucking.amount)
                    : 1
                if timelineTrack.isMusicTrack, project.musicDucking.enabled, !voiceBusy.isEmpty {
                    applyDuckedVolumes(
                        clips,
                        trackGain: trackGain,
                        duckAmount: duck,
                        voiceRanges: voiceBusy,
                        ducking: project.musicDucking,
                        to: params
                    )
                } else {
                    applyClipVolumes(
                        clips,
                        trackGain: trackGain,
                        to: params
                    )
                }
                applyTransitionAudioCrossfades(
                    clips: clips,
                    transitions: project.transitions,
                    trackGain: trackGain,
                    to: params
                )
                mixParams.append(params)
            }
        } else {
            // Joined mode: audio follows every video clip (same in/out/start).
            let streamCount = max(project.mediaAudioStreamCount, 0)
            for streamIndex in 0..<streamCount {
                guard let compTrack = composition.addMutableTrack(
                    withMediaType: .audio,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ) else { continue }

                var placed: [TimelineClip] = []
                for timelineTrack in videoTracks {
                    for clip in timelineTrack.clips.sorted(by: { $0.timelineStart < $1.timelineStart }) {
                        var audioClip = clip
                        audioClip.mediaTrackIndex = streamIndex
                        if insertAudioClip(audioClip, into: compTrack, endTime: &endTime) {
                            placed.append(clip)
                        }
                    }
                }
                guard !placed.isEmpty else { continue }

                let muted = streamIndex < project.attachedAudioMuted.count
                    ? project.attachedAudioMuted[streamIndex]
                    : false
                var streamGain: Float = muted
                    ? 0
                    : Float(
                        streamIndex < project.attachedAudioVolumes.count
                            ? min(max(project.attachedAudioVolumes[streamIndex], 0), 1.5)
                            : 1
                    )
                // Stream 1 is typically the microphone when both system + mic are recorded.
                streamGain *= micProcessingGain(
                    isMicrophone: streamIndex == 1,
                    settings: project.audioProcessing
                )
                let params = AVMutableAudioMixInputParameters(track: compTrack)
                applyClipVolumes(placed, trackGain: streamGain, to: params)
                applyTransitionAudioCrossfades(
                    clips: placed,
                    transitions: project.transitions,
                    trackGain: streamGain,
                    to: params
                )
                mixParams.append(params)
            }
        }

        // Keep a stable canvas size from the project so a second imported clip with a
        // different resolution does not invalidate the preview / composition.
        // Video composition render sizes must be even or some decoders output black frames.
        let projectSize = project.renderSize.cgSize
        let rawRenderSize = (projectSize.width > 0 && projectSize.height > 0)
            ? projectSize
            : (naturalSize.width > 0 ? naturalSize : CGSize(width: 1920, height: 1080))
        let renderSize = evenPixelSize(rawRenderSize)
        let duration = max(endTime, CMTime(seconds: 0.01, preferredTimescale: 600))
        let fps = max(project.frameRate, 1)

        let hasPrivacyBlur = project.callouts.contains(where: { $0.kind == .blur })
        let needsVideoComposition =
            applyZoomInComposition
            || includeOverlayLayers
            || videoCompTracks.count > 1
            || videoCompTracks.contains(where: { $0.opacity < 0.999 })
            || videoCompTracks.contains(where: { !$0.opacityRamps.isEmpty })
            || videoCompTracks.contains(where: { $0.layout != nil })
            || !transitionWindows.isEmpty
            || hasPrivacyBlur
            || (includeOverlayLayers && project.exportSettings.burnInCaptions && !project.captions.isEmpty)

        let videoComposition: AVMutableVideoComposition?
        if needsVideoComposition, !videoCompTracks.isEmpty {
            // Privacy blur needs the CI compositor (Gaussian), same path as transitions.
            if !transitionWindows.isEmpty || hasPrivacyBlur {
                videoComposition = try makeTransitionVideoComposition(
                    videoCompTracks: videoCompTracks,
                    transitionWindows: transitionWindows,
                    project: project,
                    renderSize: renderSize,
                    duration: duration,
                    frameRate: fps,
                    cursorEvents: cursorEvents,
                    applyZoomInComposition: applyZoomInComposition,
                    includeOverlayLayers: includeOverlayLayers
                )
            } else {
                videoComposition = try makeVideoComposition(
                    videoCompTracks: videoCompTracks,
                    project: project,
                    renderSize: renderSize,
                    duration: duration,
                    frameRate: fps,
                    cursorEvents: cursorEvents,
                    applyZoomInComposition: applyZoomInComposition,
                    includeOverlayLayers: includeOverlayLayers
                )
            }
        } else {
            videoComposition = nil
        }

        // Click sounds on cursor clicks.
        if project.cursorEffect.enabled, project.cursorEffect.playClickSound, !cursorEvents.isEmpty {
            let clickURL = ClickSoundSynthesizer.ensureClickFile()
            let clickAsset = AVURLAsset(url: clickURL)
            if let clickTrack = clickAsset.tracks(withMediaType: .audio).first,
               let compTrack = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
               ) {
                let clickDur = clickAsset.duration
                for event in cursorEvents where event.kind == .click {
                    let at = CMTime(seconds: max(0, event.time), preferredTimescale: 60_000)
                    try? compTrack.insertTimeRange(CMTimeRange(start: .zero, duration: clickDur), of: clickTrack, at: at)
                }
                let params = AVMutableAudioMixInputParameters(track: compTrack)
                params.setVolume(0.7, at: .zero)
                mixParams.append(params)
            }
        }

        var audioMix: AVAudioMix?
        if !mixParams.isEmpty {
            let mix = AVMutableAudioMix()
            mix.inputParameters = mixParams
            audioMix = mix
        }

        return BuiltComposition(
            composition: composition,
            videoComposition: videoComposition,
            audioMix: audioMix,
            duration: duration,
            renderSize: renderSize
        )
    }

    private static func makeVideoComposition(
        videoCompTracks: [VideoCompTrack],
        project: EditorProject,
        renderSize: CGSize,
        duration: CMTime,
        frameRate: Double,
        cursorEvents: [CursorEvent],
        applyZoomInComposition: Bool,
        includeOverlayLayers: Bool
    ) throws -> AVMutableVideoComposition {
        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(frameRate.rounded(), 1)))

        let keyframes = project.zoomKeyframes.sorted { $0.start < $1.start }
        let totalSeconds = max(duration.seconds, 0.01)

        // Preview builds with applyZoomInComposition=false and previously used one instruction
        // for the whole timeline. That made trackHasMedia() true for any track with media
        // anywhere, so empty overlay segments painted opaque black over the base track.
        // Slice at segment / ramp boundaries so each instruction only includes live layers.
        let boundaries = instructionBoundaries(
            videoCompTracks: videoCompTracks,
            totalSeconds: totalSeconds,
            zoomKeyframes: applyZoomInComposition ? keyframes : [],
            applyZoomInComposition: applyZoomInComposition
        )

        var instructions: [AVMutableVideoCompositionInstruction] = []
        var cursor = CMTime.zero
        let totalCM = CMTime(seconds: totalSeconds, preferredTimescale: 60_000)
        for index in 0..<(boundaries.count - 1) {
            let t = boundaries[index]
            var next = boundaries[index + 1]
            if index == boundaries.count - 2 {
                next = totalSeconds
            }
            let span = next - t
            // Never skip intervals — holes in instruction coverage yield a black player.
            guard span > 0 else { continue }

            let endCM = index == boundaries.count - 2
                ? totalCM
                : CMTime(seconds: next, preferredTimescale: 60_000)
            let timeRange = CMTimeRange(start: cursor, end: endCM)
            guard timeRange.duration.seconds > 0 else { continue }
            cursor = endCM

            let zoom = interpolateZoom(at: t, keyframes: keyframes)
            let zoomT = applyZoomInComposition
                ? zoomTransform(zoom: zoom, renderSize: renderSize)
                : .identity

            // Layer order: first = back, last = front.
            // Only include tracks that have media in this window — empty layers can paint black.
            var layers: [AVMutableVideoCompositionLayerInstruction] = []
            for item in videoCompTracks {
                guard itemHasMedia(item, from: t, to: next) else { continue }
                let layer = layerInstruction(
                    for: item,
                    at: t,
                    opacity: item.opacity,
                    zoomTransform: zoomT,
                    applyZoom: applyZoomInComposition,
                    renderSize: renderSize
                )
                applyOpacity(item, to: layer)
                layers.append(layer)
            }
            // Export fails with -11841 if an instruction has zero layer instructions.
            if layers.isEmpty, let base = videoCompTracks.first(where: \.isBase) ?? videoCompTracks.first {
                let layer = layerInstruction(
                    for: base,
                    at: t,
                    opacity: 0,
                    zoomTransform: zoomT,
                    applyZoom: applyZoomInComposition,
                    renderSize: renderSize
                )
                layer.setOpacity(0, at: .zero)
                layers.append(layer)
            }

            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = timeRange
            instruction.backgroundColor = CGColor(gray: 0, alpha: 1)
            instruction.layerInstructions = layers
            instructions.append(instruction)
        }

        videoComposition.instructions = instructions

        if includeOverlayLayers, needsCoreAnimationOverlays(project: project, cursorEvents: cursorEvents) {
            let parent = CALayer()
            parent.frame = CGRect(origin: .zero, size: renderSize)
            parent.isGeometryFlipped = true
            let videoLayer = CALayer()
            videoLayer.frame = parent.bounds
            let overlay = CALayer()
            overlay.frame = parent.bounds
            addCalloutLayers(
                project.callouts.filter { $0.kind != .blur },
                to: overlay,
                renderSize: renderSize,
                duration: totalSeconds
            )
            if project.exportSettings.burnInCaptions {
                addCaptionLayers(project.captions, to: overlay, renderSize: renderSize, duration: totalSeconds)
            }
            if project.cursorEffect.enabled {
                addCursorLayers(
                    events: cursorEvents,
                    settings: project.cursorEffect,
                    to: overlay,
                    renderSize: renderSize,
                    duration: totalSeconds
                )
            }
            parent.addSublayer(videoLayer)
            parent.addSublayer(overlay)
            videoComposition.animationTool = AVVideoCompositionCoreAnimationTool(
                postProcessingAsVideoLayer: videoLayer,
                in: parent
            )
        }

        return videoComposition
    }

    private static func privacyBlurRegions(from callouts: [Callout]) -> [PrivacyBlurRegion] {
        callouts.compactMap { callout in
            guard callout.kind == .blur else { return nil }
            return PrivacyBlurRegion(
                start: callout.start,
                end: callout.end,
                x: callout.x,
                y: callout.y,
                width: callout.width,
                height: callout.height,
                radius: callout.blurRadius
            )
        }
    }

    /// Transitions via custom CI compositor (required for mixed codecs like H.264 + HEVC).
    private static func makeTransitionVideoComposition(
        videoCompTracks: [VideoCompTrack],
        transitionWindows: [TransitionWindow],
        project: EditorProject,
        renderSize: CGSize,
        duration: CMTime,
        frameRate: Double,
        cursorEvents: [CursorEvent],
        applyZoomInComposition: Bool,
        includeOverlayLayers: Bool
    ) throws -> AVMutableVideoComposition {
        let canvasSize = evenPixelSize(renderSize)

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = canvasSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(frameRate.rounded(), 1)))
        videoComposition.customVideoCompositorClass = TransitionVideoCompositor.self

        let totalSeconds = max(duration.seconds, 0.01)
        let baseTrackID =
            videoCompTracks.first(where: { $0.isBase })?.track.trackID
            ?? videoCompTracks.first?.track.trackID
            ?? kCMPersistentTrackID_Invalid

        // Minimal cut list: only transition edges. Extra media-range points created
        // CMTime holes (timescale 600) that blanked the entire preview.
        var points: Set<TimeInterval> = [0, totalSeconds]
        for window in transitionWindows {
            points.insert(min(max(window.start, 0), totalSeconds))
            points.insert(min(max(window.end, 0), totalSeconds))
        }

        let useOverlays = includeOverlayLayers
            && needsCoreAnimationOverlays(project: project, cursorEvents: cursorEvents)
        let blurRegions = privacyBlurRegions(from: project.callouts)

        // Also cut at blur edges so radius/time changes don't span one huge instruction.
        for region in blurRegions {
            points.insert(min(max(region.start, 0), totalSeconds))
            points.insert(min(max(region.end, 0), totalSeconds))
        }
        let boundaries = points.sorted()

        var instructions: [AVVideoCompositionInstructionProtocol] = []
        var cursor = CMTime.zero
        let totalCM = CMTime(seconds: totalSeconds, preferredTimescale: 60_000)
        for index in 0..<(boundaries.count - 1) {
            let t = boundaries[index]
            var next = boundaries[index + 1]
            if index == boundaries.count - 2 {
                next = totalSeconds
            }
            let span = next - t
            let endCM = index == boundaries.count - 2
                ? totalCM
                : CMTime(seconds: next, preferredTimescale: 60_000)
            if span <= 1.0 / 120.0 {
                cursor = endCM
                continue
            }

            let mid = t + span * 0.5
            // Stitch to previous end so instructions abut with no composition holes.
            let alignedStart = cursor
            let timeRange = CMTimeRange(start: alignedStart, end: endCM)
            guard timeRange.duration.seconds > 0 else {
                cursor = endCM
                continue
            }
            cursor = endCM

            let chromaClip = project.tracks
                .flatMap(\.clips)
                .first(where: \.chromaKeyEnabled)

            let effect: TransitionCompositorEffect
            if let window = transitionWindows.first(where: { mid >= $0.start && mid < $0.end }) {
                switch window.kind {
                case .crossDissolve:
                    effect = .crossDissolve(from: window.outgoingTrackID, to: window.incomingTrackID)
                case .fadeToBlack:
                    effect = .fadeToBlack(from: window.outgoingTrackID, to: window.incomingTrackID)
                case .fadeFromBlack:
                    effect = .fadeFromBlack(from: window.outgoingTrackID, to: window.incomingTrackID)
                case .wipe:
                    effect = .wipe(from: window.outgoingTrackID, to: window.incomingTrackID)
                case .push:
                    effect = .push(from: window.outgoingTrackID, to: window.incomingTrackID)
                }
            } else {
                effect = .passthrough(trackID: baseTrackID)
            }

            instructions.append(
                TransitionCompositionInstruction(
                    timeRange: timeRange,
                    effect: effect,
                    renderSize: canvasSize,
                    enablePostProcessing: useOverlays,
                    chromaKeyEnabled: chromaClip != nil,
                    chromaKeyHex: chromaClip?.chromaKeyHex ?? "#00FF00",
                    chromaTolerance: chromaClip?.chromaTolerance ?? 0.28,
                    blurRegions: blurRegions
                )
            )
        }

        if instructions.isEmpty, baseTrackID != kCMPersistentTrackID_Invalid {
            let chromaClip = project.tracks.flatMap(\.clips).first(where: \.chromaKeyEnabled)
            instructions = [
                TransitionCompositionInstruction(
                    timeRange: CMTimeRange(start: .zero, duration: totalCM),
                    effect: .passthrough(trackID: baseTrackID),
                    renderSize: canvasSize,
                    enablePostProcessing: useOverlays,
                    chromaKeyEnabled: chromaClip != nil,
                    chromaKeyHex: chromaClip?.chromaKeyHex ?? "#00FF00",
                    chromaTolerance: chromaClip?.chromaTolerance ?? 0.28,
                    blurRegions: blurRegions
                )
            ]
        }
        videoComposition.instructions = instructions

        if useOverlays {
            let parent = CALayer()
            parent.frame = CGRect(origin: .zero, size: canvasSize)
            parent.isGeometryFlipped = true
            let videoLayer = CALayer()
            videoLayer.frame = parent.bounds
            let overlay = CALayer()
            overlay.frame = parent.bounds
            // Blur is applied in CI; keep other callouts as CA overlays.
            addCalloutLayers(
                project.callouts.filter { $0.kind != .blur },
                to: overlay,
                renderSize: canvasSize,
                duration: totalSeconds
            )
            if project.exportSettings.burnInCaptions {
                addCaptionLayers(project.captions, to: overlay, renderSize: canvasSize, duration: totalSeconds)
            }
            if project.cursorEffect.enabled {
                addCursorLayers(
                    events: cursorEvents,
                    settings: project.cursorEffect,
                    to: overlay,
                    renderSize: canvasSize,
                    duration: totalSeconds
                )
            }
            parent.addSublayer(videoLayer)
            parent.addSublayer(overlay)
            videoComposition.animationTool = AVVideoCompositionCoreAnimationTool(
                postProcessingAsVideoLayer: videoLayer,
                in: parent
            )
        }

        // Silence unused param (zoom is previewed in the canvas, not baked here).
        _ = applyZoomInComposition

        return videoComposition
    }

    private static func needsCoreAnimationOverlays(
        project: EditorProject,
        cursorEvents: [CursorEvent]
    ) -> Bool {
        if !project.callouts.isEmpty { return true }
        if project.exportSettings.burnInCaptions, !project.captions.isEmpty { return true }
        return project.cursorEffect.enabled && !cursorEvents.isEmpty
    }

    private static func layerInstruction(
        for item: VideoCompTrack,
        at time: TimeInterval,
        opacity: Float,
        zoomTransform: CGAffineTransform,
        applyZoom: Bool,
        renderSize: CGSize
    ) -> AVMutableVideoCompositionLayerInstruction {
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: item.track)
        let preferred = item.sourceSize.width > 1 ? item.sourceTransform : .identity
        let natural = item.sourceSize.width > 1 ? item.sourceSize : renderSize
        var transform: CGAffineTransform
        if let layout = item.layout, layout.width > 0.01, layout.height > 0.01 {
            transform = pipTransform(
                preferred: preferred,
                naturalSize: natural,
                renderSize: renderSize,
                layout: layout
            )
        } else {
            let mapped = CGRect(origin: .zero, size: natural).applying(preferred)
            transform = preferred.concatenating(
                CGAffineTransform(translationX: -mapped.minX, y: -mapped.minY)
            )
        }
        if applyZoom, item.layout == nil {
            transform = transform.concatenating(zoomTransform)
        }
        let atTime = CMTime(seconds: time, preferredTimescale: 600)
        layer.setTransform(transform, at: atTime)
        layer.setOpacity(opacity, at: atTime)
        return layer
    }

    /// Scales media into a normalized rect (top-left UI coords → bottom-left video coords).
    private static func pipTransform(
        preferred: CGAffineTransform,
        naturalSize: CGSize,
        renderSize: CGSize,
        layout: CGRect
    ) -> CGAffineTransform {
        let mapped = CGRect(origin: .zero, size: naturalSize).applying(preferred)
        let upright = CGSize(width: abs(mapped.width), height: abs(mapped.height))
        guard upright.width > 1, upright.height > 1 else { return preferred }

        let targetW = layout.width * renderSize.width
        let targetH = layout.height * renderSize.height
        let scale = min(targetW / upright.width, targetH / upright.height)
        // UI y is top-origin; AVFoundation layer y is bottom-origin.
        let uiX = layout.origin.x * renderSize.width
        let uiY = layout.origin.y * renderSize.height
        let dx = uiX + (targetW - upright.width * scale) * 0.5
        let dy = renderSize.height - uiY - targetH + (targetH - upright.height * scale) * 0.5

        return preferred
            .concatenating(CGAffineTransform(translationX: -mapped.minX, y: -mapped.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: dx, y: dy))
    }

    private static func itemHasMedia(_ item: VideoCompTrack, from start: TimeInterval, to end: TimeInterval) -> Bool {
        if !item.mediaRanges.isEmpty {
            return item.mediaRanges.contains { start < $0.end && end > $0.start }
        }
        return trackHasMedia(item.track, from: start, to: end)
    }

    private static func itemHasMediaAt(_ item: VideoCompTrack, time: TimeInterval) -> Bool {
        if !item.mediaRanges.isEmpty {
            return item.mediaRanges.contains { time >= $0.start && time < $0.end }
        }
        return trackHasMedia(item.track, from: time, to: time + 0.01)
    }

    private static func evenPixelSize(_ size: CGSize) -> CGSize {
        CGSize(
            width: max(floor(size.width / 2) * 2, 2),
            height: max(floor(size.height / 2) * 2, 2)
        )
    }

    private struct FlatVideoPiece {
        var clip: TimelineClip
        var timelineStart: TimeInterval
        var sourceIn: TimeInterval
        var duration: TimeInterval
        var speed: Double
        var zIndex: Int
    }

    /// Single composition track: at each time, the topmost (last) timeline track wins.
    private static func buildTopmostFlattenedVideoCompTrack(
        from timelineTracks: [TimelineTrack],
        into composition: AVMutableComposition,
        naturalSize: inout CGSize,
        endTime: inout CMTime
    ) -> [VideoCompTrack] {
        guard let compTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { return [] }

        var pieces: [FlatVideoPiece] = []
        for (zIndex, track) in timelineTracks.enumerated() {
            for clip in track.clips where clip.duration > 0.0001 {
                pieces.append(
                    FlatVideoPiece(
                        clip: clip,
                        timelineStart: clip.timelineStart,
                        sourceIn: clip.sourceIn,
                        duration: clip.duration,
                        speed: clip.speed,
                        zIndex: zIndex
                    )
                )
            }
        }
        guard !pieces.isEmpty else { return [] }

        var boundaries: Set<TimeInterval> = [0]
        var maxEnd: TimeInterval = 0
        for piece in pieces {
            boundaries.insert(piece.timelineStart)
            let end = piece.timelineStart + piece.duration
            boundaries.insert(end)
            maxEnd = max(maxEnd, end)
        }
        let times = boundaries.sorted()

        var sourceSize = CGSize.zero
        var sourceTransform = CGAffineTransform.identity
        var mediaRanges: [MediaRange] = []

        for index in 0..<(times.count - 1) {
            let t0 = times[index]
            let t1 = times[index + 1]
            let span = t1 - t0
            guard span > 0.0001 else { continue }

            // Highest zIndex covering this interval wins (later timeline track = front).
            let winner = pieces
                .filter { $0.timelineStart < t1 - 0.00005 && ($0.timelineStart + $0.duration) > t0 + 0.00005 }
                .max(by: { $0.zIndex < $1.zIndex })
            guard let winner else { continue }

            let rate = max(winner.speed, TimelineClip.minSpeed)
            let timelineOffset = max(0, t0 - winner.timelineStart)
            let sourceIn = winner.sourceIn + timelineOffset * rate
            if let info = insertVideoClip(
                winner.clip,
                sourceIn: sourceIn,
                sourceDuration: span * rate,
                at: t0,
                timelineDuration: span,
                into: compTrack,
                naturalSize: &naturalSize,
                endTime: &endTime
            ) {
                mediaRanges.append(MediaRange(start: info.timelineStart, end: info.timelineStart + info.timelineDuration))
                if sourceSize.width < 1 {
                    sourceSize = info.size
                    sourceTransform = info.transform
                }
            }
        }

        if endTime.seconds < maxEnd {
            endTime = CMTime(seconds: maxEnd, preferredTimescale: 600)
        }

        return [
            VideoCompTrack(
                track: compTrack,
                opacity: 1,
                isBase: true,
                opacityRamps: [],
                sourceSize: sourceSize,
                sourceTransform: sourceSize.width > 1 ? sourceTransform : .identity,
                mediaRanges: mediaRanges
            )
        ]
    }

    /// Whether a composition track has any segment overlapping `[start, end)`.
    private static func trackHasMedia(_ track: AVCompositionTrack, from start: TimeInterval, to end: TimeInterval) -> Bool {
        let query = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            duration: CMTime(seconds: max(end - start, 0.0001), preferredTimescale: 600)
        )
        for segment in track.segments {
            if segment.isEmpty { continue }
            let intersection = segment.timeMapping.target.intersection(query)
            if intersection.duration.seconds > 0.0001 { return true }
        }
        return false
    }

    /// Time cut points for video composition instructions.
    ///
    /// Important: do **not** cut every frame for export. Thousands of instructions make
    /// `AVAssetExportSession` fail with -11841 ("Operation Stopped" / could not be composed).
    private static func instructionBoundaries(
        videoCompTracks: [VideoCompTrack],
        totalSeconds: TimeInterval,
        zoomKeyframes: [ZoomKeyframe],
        applyZoomInComposition: Bool
    ) -> [TimeInterval] {
        var points: Set<TimeInterval> = [0, totalSeconds]
        for item in videoCompTracks {
            for range in item.mediaRanges {
                if range.start > 0, range.start < totalSeconds { points.insert(range.start) }
                if range.end > 0, range.end < totalSeconds { points.insert(range.end) }
            }
            for segment in item.track.segments where !segment.isEmpty {
                let segStart = segment.timeMapping.target.start.seconds
                let segEnd = segStart + segment.timeMapping.target.duration.seconds
                if segStart > 0, segStart < totalSeconds { points.insert(segStart) }
                if segEnd > 0, segEnd < totalSeconds { points.insert(segEnd) }
            }
            for ramp in item.opacityRamps {
                if ramp.start > 0, ramp.start < totalSeconds { points.insert(ramp.start) }
                if ramp.end > 0, ramp.end < totalSeconds { points.insert(ramp.end) }
            }
        }

        if applyZoomInComposition {
            for zoom in zoomKeyframes {
                let start = min(max(zoom.start, 0), totalSeconds)
                let end = min(max(zoom.end, 0), totalSeconds)
                points.insert(start)
                points.insert(end)
                // Coarse samples only while the zoom animates (easing). Holds stay as one cut.
                let span = end - start
                guard span > 0.02 else { continue }
                let samples = min(max(Int((span * 10).rounded()), 2), 40)
                for i in 1..<samples {
                    points.insert(start + span * Double(i) / Double(samples))
                }
            }
        }

        return points.sorted()
    }

    /// Aspect-fit + center into `renderSize`, honoring preferredTransform.
    private static func displayTransform(
        preferred: CGAffineTransform,
        naturalSize: CGSize,
        renderSize: CGSize
    ) -> CGAffineTransform {
        let mapped = CGRect(origin: .zero, size: naturalSize).applying(preferred)
        let upright = CGSize(width: abs(mapped.width), height: abs(mapped.height))
        guard upright.width > 1, upright.height > 1,
              renderSize.width > 1, renderSize.height > 1
        else { return preferred }

        var transform = preferred
            .concatenating(CGAffineTransform(translationX: -mapped.minX, y: -mapped.minY))
        let scale = min(renderSize.width / upright.width, renderSize.height / upright.height)
        transform = transform.concatenating(CGAffineTransform(scaleX: scale, y: scale))
        let dx = (renderSize.width - upright.width * scale) * 0.5
        let dy = (renderSize.height - upright.height * scale) * 0.5
        transform = transform.concatenating(CGAffineTransform(translationX: dx, y: dy))
        return transform
    }

    private struct OpacityRamp {
        var start: TimeInterval
        var end: TimeInterval
        var from: Float
        var to: Float
    }

    /// Timeline window where two A/B lanes should be blended by `TransitionVideoCompositor`.
    private struct TransitionWindow {
        var start: TimeInterval
        var end: TimeInterval
        var kind: TransitionKind
        var outgoingTrackID: CMPersistentTrackID
        var incomingTrackID: CMPersistentTrackID
    }

    private struct MediaRange {
        var start: TimeInterval
        var end: TimeInterval
    }

    private struct VideoCompTrack {
        let track: AVMutableCompositionTrack
        let opacity: Float
        let isBase: Bool
        var opacityRamps: [OpacityRamp] = []
        /// Untouched asset natural size (before preferredTransform).
        var sourceSize: CGSize
        var sourceTransform: CGAffineTransform
        /// Timeline ranges where this composition track has real video (not empty gaps).
        var mediaRanges: [MediaRange] = []
        /// Optional PIP / overlay layout in normalized top-left coordinates.
        var layout: CGRect? = nil
    }

    private static func layoutRect(from clip: TimelineClip) -> CGRect? {
        guard clip.hasCustomLayout,
              let w = clip.canvasWidth, let h = clip.canvasHeight
        else { return nil }
        return CGRect(
            x: min(max(clip.canvasX ?? 0, 0), 1),
            y: min(max(clip.canvasY ?? 0, 0), 1),
            width: min(max(w, 0.05), 1),
            height: min(max(h, 0.05), 1)
        )
    }

    private static func applyOpacity(_ item: VideoCompTrack, to layer: AVMutableVideoCompositionLayerInstruction) {
        layer.setOpacity(item.opacity, at: .zero)
        let ordered = item.opacityRamps.sorted { $0.start < $1.start }
        for ramp in ordered {
            let range = CMTimeRange(
                start: CMTime(seconds: ramp.start, preferredTimescale: 600),
                duration: CMTime(seconds: max(ramp.end - ramp.start, 0.001), preferredTimescale: 600)
            )
            layer.setOpacityRamp(
                fromStartOpacity: ramp.from * item.opacity,
                toEndOpacity: ramp.to * item.opacity,
                timeRange: range
            )
            // Fade-outs leave opacity at 0; restore after the zero period so later clips on this lane show.
            if ramp.to <= 0.001 {
                let stillZero = ordered.contains { other in
                    other.start <= ramp.end + 0.0001
                        && other.end > ramp.end + 0.0001
                        && other.from <= 0.001
                }
                if !stillZero {
                    layer.setOpacity(item.opacity, at: CMTime(seconds: ramp.end, preferredTimescale: 600))
                }
            }
        }
    }

    /// Builds composition tracks for a timeline video track.
    ///
    /// Transitions use a 2-track layout that keeps **both** lanes free of empty segments
    /// (empty edits → AVFoundation `-12135` / black preview):
    /// - Track A: contiguous hard-cut of every clip
    /// - Track B: clone of A, with each dissolve window replaced by the incoming head
    ///
    /// Passthrough shows A; dissolve blends A→B.
    private static func buildVideoCompTracks(
        for timelineTrack: TimelineTrack,
        transitions: [ClipTransition],
        into composition: AVMutableComposition,
        isBaseTrack: Bool,
        naturalSize: inout CGSize,
        endTime: inout CMTime,
        transitionWindows: inout [TransitionWindow]
    ) -> [VideoCompTrack] {
        let clips = timelineTrack.clips.sorted { $0.timelineStart < $1.timelineStart }
        guard !clips.isEmpty else { return [] }

        let baseOpacity = timelineTrack.effectiveOpacity

        if transitions.isEmpty {
            guard let compTrack = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else { return [] }

            var sourceSize = CGSize.zero
            var sourceTransform = CGAffineTransform.identity
            var mediaRanges: [MediaRange] = []
            var layout: CGRect?
            for clip in clips {
                if layout == nil { layout = layoutRect(from: clip) }
                if let info = appendVideoClip(
                    clip,
                    sourceIn: clip.sourceIn,
                    sourceDuration: clip.sourceDuration,
                    into: compTrack,
                    naturalSize: &naturalSize,
                    endTime: &endTime
                ) {
                    mediaRanges.append(MediaRange(start: info.timelineStart, end: info.timelineStart + info.timelineDuration))
                    if sourceSize.width < 1 {
                        sourceSize = info.size
                        sourceTransform = info.transform
                    }
                }
            }
            return [
                VideoCompTrack(
                    track: compTrack,
                    opacity: baseOpacity,
                    isBase: isBaseTrack,
                    opacityRamps: [],
                    sourceSize: sourceSize,
                    sourceTransform: sourceSize.width > 1 ? sourceTransform : .identity,
                    mediaRanges: mediaRanges,
                    layout: layout
                )
            ]
        }

        guard let trackA = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ),
        let trackB = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { return [] }

        // A + B: identical contiguous hard-cuts (no CMTime micro-gaps between clips).
        var sizeA = CGSize.zero
        var transformA = CGAffineTransform.identity
        var rangesA: [MediaRange] = []
        for clip in clips {
            if let info = appendVideoClip(
                clip,
                sourceIn: clip.sourceIn,
                sourceDuration: clip.sourceDuration,
                into: trackA,
                naturalSize: &naturalSize,
                endTime: &endTime
            ) {
                rangesA.append(MediaRange(start: info.timelineStart, end: info.timelineStart + info.timelineDuration))
                if sizeA.width < 1 {
                    sizeA = info.size
                    transformA = info.transform
                }
            }
            _ = appendVideoClip(
                clip,
                sourceIn: clip.sourceIn,
                sourceDuration: clip.sourceDuration,
                into: trackB,
                naturalSize: &naturalSize,
                endTime: &endTime
            )
        }

        // Replace [cut-overlap, cut) on B with the incoming clip head so dissolve has two pictures.
        // removeTimeRange closes the gap; inserting the same duration restores track length.
        let clipByID = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) })
        for transition in transitions {
            guard let outgoing = clipByID[transition.outgoingClipID],
                  let incoming = clipByID[transition.incomingClipID]
            else { continue }

            let maxD = min(min(outgoing.duration, incoming.duration) * 0.5, 2.0)
            let overlap = min(max(transition.duration, 0.1), maxD)
            guard overlap > 0.001 else { continue }

            // Map the timeline cut onto the contiguous composition clock (sum of prior durations).
            let cut = clips
                .prefix(while: { $0.id != incoming.id })
                .reduce(0.0) { $0 + $1.duration }
            let winStart = max(0, cut - overlap)
            let replace = CMTimeRange(
                start: CMTime(seconds: winStart, preferredTimescale: 60_000),
                duration: CMTime(seconds: overlap, preferredTimescale: 60_000)
            )
            trackB.removeTimeRange(replace)
            let mediaOverlap = overlap * max(incoming.speed, TimelineClip.minSpeed)
            guard insertVideoClip(
                incoming,
                sourceIn: incoming.sourceIn,
                sourceDuration: mediaOverlap,
                at: winStart,
                timelineDuration: overlap,
                into: trackB,
                naturalSize: &naturalSize,
                endTime: &endTime
            ) != nil else { continue }

            transitionWindows.append(
                TransitionWindow(
                    start: winStart,
                    end: cut,
                    kind: transition.kind,
                    outgoingTrackID: trackA.trackID,
                    incomingTrackID: trackB.trackID
                )
            )
        }

        let rangesB: [MediaRange]
        if let first = rangesA.first, let last = rangesA.last {
            rangesB = [MediaRange(start: first.start, end: last.end)]
        } else {
            rangesB = rangesA
        }

        let layout = clips.compactMap(layoutRect(from:)).first
        return [
            VideoCompTrack(
                track: trackA,
                opacity: baseOpacity,
                isBase: isBaseTrack,
                opacityRamps: [],
                sourceSize: sizeA,
                sourceTransform: sizeA.width > 1 ? transformA : .identity,
                mediaRanges: rangesA,
                layout: layout
            ),
            VideoCompTrack(
                track: trackB,
                opacity: baseOpacity,
                isBase: false,
                opacityRamps: [],
                sourceSize: sizeA,
                sourceTransform: sizeA.width > 1 ? transformA : .identity,
                mediaRanges: rangesB,
                layout: layout
            )
        ]
    }

    private struct InsertedVideoInfo {
        var size: CGSize
        var transform: CGAffineTransform
        var timelineStart: TimeInterval
        var timelineDuration: TimeInterval
    }

    private static func resolvedVideoSize(for track: AVAssetTrack) -> CGSize {
        let natural = track.naturalSize
        if natural.width > 1, natural.height > 1 { return natural }
        for format in track.formatDescriptions {
            // formatDescriptions is [Any] / CMFormatDescription
            let desc = format as! CMFormatDescription
            let dims = CMVideoFormatDescriptionGetDimensions(desc)
            if dims.width > 0, dims.height > 0 {
                return CGSize(width: CGFloat(dims.width), height: CGFloat(dims.height))
            }
        }
        return .zero
    }

    /// Appends media at the current end of `compTrack` so clips stay contiguous (no empty edits).
    @discardableResult
    private static func appendVideoClip(
        _ clip: TimelineClip,
        sourceIn: TimeInterval,
        sourceDuration: TimeInterval,
        into compTrack: AVMutableCompositionTrack,
        naturalSize: inout CGSize,
        endTime: inout CMTime
    ) -> InsertedVideoInfo? {
        let at: TimeInterval
        if compTrack.segments.contains(where: { !$0.isEmpty }) {
            at = compTrack.timeRange.end.seconds
        } else {
            at = 0
        }
        return insertVideoClip(
            clip,
            sourceIn: sourceIn,
            sourceDuration: sourceDuration,
            at: at,
            into: compTrack,
            naturalSize: &naturalSize,
            endTime: &endTime
        )
    }

    @discardableResult
    private static func insertVideoClip(
        _ clip: TimelineClip,
        sourceIn: TimeInterval,
        sourceDuration: TimeInterval,
        at timelineStart: TimeInterval,
        timelineDuration: TimeInterval? = nil,
        into compTrack: AVMutableCompositionTrack,
        naturalSize: inout CGSize,
        endTime: inout CMTime
    ) -> InsertedVideoInfo? {
        let asset = AVURLAsset(url: clip.mediaURL)
        let assetVideos = asset.tracks(withMediaType: .video)
        guard clip.mediaTrackIndex < assetVideos.count else { return nil }
        let assetVideo = assetVideos[clip.mediaTrackIndex]

        // Clamp to the video track's available range — asset duration can exceed it.
        let trackStart = assetVideo.timeRange.start.seconds
        let trackEnd = assetVideo.timeRange.end.seconds
        let clampedIn = min(max(sourceIn, trackStart), max(trackEnd - 0.001, trackStart))
        let maxDuration = max(trackEnd - clampedIn, 0.001)
        let clampedDuration = min(max(sourceDuration, 0.001), maxDuration)
        let rate = min(max(clip.speed, TimelineClip.minSpeed), TimelineClip.maxSpeed)
        let targetTimeline = max(timelineDuration ?? (clampedDuration / rate), 0.001)

        // High timescale avoids empty micro-gaps between adjacent inserts (→ -12135).
        let sourceRange = CMTimeRange(
            start: CMTime(seconds: clampedIn, preferredTimescale: 60_000),
            duration: CMTime(seconds: clampedDuration, preferredTimescale: 60_000)
        )
        let insertAt = CMTime(seconds: max(timelineStart, 0), preferredTimescale: 60_000)
        do {
            try compTrack.insertTimeRange(sourceRange, of: assetVideo, at: insertAt)
        } catch {
            return nil
        }

        // Stretch/compress on the composition timeline for non-1x speed.
        var placedDuration = sourceRange.duration
        if abs(targetTimeline - clampedDuration) > 0.0005 {
            let placed = CMTimeRange(start: insertAt, duration: sourceRange.duration)
            let scaled = CMTime(seconds: targetTimeline, preferredTimescale: 60_000)
            compTrack.scaleTimeRange(placed, toDuration: scaled)
            placedDuration = scaled
        }

        let info = InsertedVideoInfo(
            size: resolvedVideoSize(for: assetVideo),
            transform: assetVideo.preferredTransform,
            timelineStart: insertAt.seconds,
            timelineDuration: placedDuration.seconds
        )
        let transformed = info.size.applying(info.transform)
        if transformed.width != 0 {
            naturalSize = CGSize(width: abs(transformed.width), height: abs(transformed.height))
        }
        let end = CMTimeAdd(insertAt, placedDuration)
        if end > endTime { endTime = end }
        return info
    }

    private static func voiceOccupiedRanges(project: EditorProject) -> [(start: TimeInterval, end: TimeInterval)] {
        // Treat non-music audio lanes (or attached mic stream index 1 in joined mode) as voice.
        if project.audioSeparated {
            return project.audioTracks
                .filter { !$0.isMusicTrack && !$0.isMuted }
                .flatMap(\.clips)
                .map { ($0.timelineStart, $0.timelineEnd) }
        }
        // Joined: any video clip implies voice potential when mic stream exists.
        guard project.mediaAudioStreamCount > 1,
              !(project.attachedAudioMuted.indices.contains(1) && project.attachedAudioMuted[1])
        else { return [] }
        return project.videoTracks.flatMap(\.clips).map { ($0.timelineStart, $0.timelineEnd) }
    }

    private static func applyDuckedVolumes(
        _ clips: [TimelineClip],
        trackGain: Float,
        duckAmount: Float,
        voiceRanges: [(start: TimeInterval, end: TimeInterval)],
        ducking: MusicDuckingSettings,
        to params: AVMutableAudioMixInputParameters
    ) {
        applyClipVolumes(clips, trackGain: trackGain, to: params)
        let full = trackGain
        let ducked = trackGain * duckAmount
        for range in voiceRanges {
            let attackStart = CMTime(seconds: max(0, range.start - ducking.attack), preferredTimescale: 60_000)
            let attackEnd = CMTime(seconds: range.start, preferredTimescale: 60_000)
            let releaseStart = CMTime(seconds: range.end, preferredTimescale: 60_000)
            let releaseEnd = CMTime(seconds: range.end + ducking.release, preferredTimescale: 60_000)
            if attackEnd > attackStart {
                params.setVolumeRamp(
                    fromStartVolume: full,
                    toEndVolume: ducked,
                    timeRange: CMTimeRange(start: attackStart, end: attackEnd)
                )
            }
            params.setVolume(ducked, at: attackEnd)
            if releaseEnd > releaseStart {
                params.setVolumeRamp(
                    fromStartVolume: ducked,
                    toEndVolume: full,
                    timeRange: CMTimeRange(start: releaseStart, end: releaseEnd)
                )
            }
        }
    }

    /// Applies trackGain × clip.volume for each clip; silences gaps between clips.
    private static func applyClipVolumes(
        _ clips: [TimelineClip],
        trackGain: Float,
        to params: AVMutableAudioMixInputParameters,
        duckFactor: Float = 1
    ) {
        let sorted = clips.sorted { $0.timelineStart < $1.timelineStart }
        params.setVolume(0, at: .zero)
        guard trackGain > 0.0001 else { return }

        for clip in sorted {
            let startSec = max(clip.timelineStart, 0)
            let endSec = max(clip.timelineEnd, 0)
            let start = CMTime(seconds: startSec, preferredTimescale: 60_000)
            let end = CMTime(seconds: endSec, preferredTimescale: 60_000)
            let gain = trackGain * clip.effectiveVolume * duckFactor
            let fadeIn = min(max(clip.fadeIn, 0), max(clip.duration * 0.45, 0))
            let fadeOut = min(max(clip.fadeOut, 0), max(clip.duration * 0.45, 0))
            if fadeIn > 0.001 {
                params.setVolume(0, at: start)
                let fadeEnd = CMTime(seconds: startSec + fadeIn, preferredTimescale: 60_000)
                params.setVolumeRamp(fromStartVolume: 0, toEndVolume: gain, timeRange: CMTimeRange(start: start, end: fadeEnd))
            } else {
                params.setVolume(gain, at: start)
            }
            if fadeOut > 0.001, end > start {
                let fadeStart = CMTime(seconds: max(endSec - fadeOut, startSec), preferredTimescale: 60_000)
                params.setVolumeRamp(fromStartVolume: gain, toEndVolume: 0, timeRange: CMTimeRange(start: fadeStart, end: end))
            } else if end > start {
                params.setVolume(0, at: end)
            }
        }
    }

    /// Simple mic processing: normalize boost (~1.35–1.4) and light noise reduction gain cut.
    private static func micProcessingGain(isMicrophone: Bool, settings: AudioProcessingSettings) -> Float {
        guard isMicrophone else { return 1 }
        var gain: Float = 1
        if settings.normalizeMicrophone {
            gain *= 1.35
        }
        if settings.reduceNoise {
            gain *= 0.95
        }
        return min(gain, 1.4)
    }

    /// Volume ramps across clip transition windows (outgoing down, incoming up).
    private static func applyTransitionAudioCrossfades(
        clips: [TimelineClip],
        transitions: [ClipTransition],
        trackGain: Float,
        to params: AVMutableAudioMixInputParameters
    ) {
        guard trackGain > 0.0001, !transitions.isEmpty, !clips.isEmpty else { return }
        let byID = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) })
        for transition in transitions {
            guard let outgoing = byID[transition.outgoingClipID],
                  let incoming = byID[transition.incomingClipID]
            else { continue }
            let maxD = min(min(outgoing.duration, incoming.duration) * 0.5, 2.0)
            let overlap = min(max(transition.duration, 0.1), maxD)
            guard overlap > 0.02 else { continue }
            let startSec = max(incoming.timelineStart - overlap, outgoing.timelineStart)
            let endSec = startSec + overlap
            let start = CMTime(seconds: startSec, preferredTimescale: 60_000)
            let end = CMTime(seconds: endSec, preferredTimescale: 60_000)
            let outGain = trackGain * outgoing.effectiveVolume
            let inGain = trackGain * incoming.effectiveVolume
            // Approximate A/B crossfade on a single mix bus: dip then rise.
            params.setVolumeRamp(
                fromStartVolume: outGain,
                toEndVolume: max(outGain, inGain) * 0.55,
                timeRange: CMTimeRange(start: start, duration: CMTime(seconds: overlap * 0.5, preferredTimescale: 60_000))
            )
            let mid = CMTime(seconds: startSec + overlap * 0.5, preferredTimescale: 60_000)
            params.setVolumeRamp(
                fromStartVolume: max(outGain, inGain) * 0.55,
                toEndVolume: inGain,
                timeRange: CMTimeRange(start: mid, end: end)
            )
        }
    }

    @discardableResult
    private static func insertAudioClip(
        _ clip: TimelineClip,
        into compTrack: AVMutableCompositionTrack,
        endTime: inout CMTime
    ) -> Bool {
        let asset = AVURLAsset(url: clip.mediaURL)
        let assetAudios = asset.tracks(withMediaType: .audio)
        guard clip.mediaTrackIndex < assetAudios.count else { return false }
        let assetAudio = assetAudios[clip.mediaTrackIndex]
        let mediaDuration = max(clip.sourceDuration, 0.001)
        let sourceRange = CMTimeRange(
            start: CMTime(seconds: clip.sourceIn, preferredTimescale: 60_000),
            duration: CMTime(seconds: mediaDuration, preferredTimescale: 60_000)
        )
        let insertAt = CMTime(seconds: clip.timelineStart, preferredTimescale: 60_000)
        do {
            try compTrack.insertTimeRange(sourceRange, of: assetAudio, at: insertAt)
            var placed = sourceRange.duration
            let target = max(clip.duration, 0.001)
            if abs(target - mediaDuration) > 0.0005 {
                let range = CMTimeRange(start: insertAt, duration: sourceRange.duration)
                let scaled = CMTime(seconds: target, preferredTimescale: 60_000)
                compTrack.scaleTimeRange(range, toDuration: scaled)
                placed = scaled
            }
            let end = CMTimeAdd(insertAt, placed)
            if end > endTime { endTime = end }
            return true
        } catch {
            return false
        }
    }

    // MARK: - Zoom math

    /// Camtasia-style zoom: each region animates FROM the previous held level TO its target
    /// over its full duration, then holds until the next region.
    static func interpolateZoom(at time: TimeInterval, keyframes: [ZoomKeyframe]) -> ZoomKeyframe {
        let resolved = resolveZoom(at: time, keyframes: keyframes)
        return ZoomKeyframe(
            id: resolved.activeID ?? UUID(),
            trackID: resolved.trackID ?? UUID(),
            start: resolved.segmentStart,
            end: resolved.segmentEnd,
            scale: resolved.scale,
            anchorX: resolved.anchorX,
            anchorY: resolved.anchorY,
            easing: resolved.easing,
            role: resolved.role
        )
    }

    /// Held zoom level just before `time` (end state of the last completed region, or 100%).
    static func zoomSourceState(at time: TimeInterval, keyframes: [ZoomKeyframe]) -> (scale: Double, anchorX: Double, anchorY: Double) {
        let sorted = keyframes.sorted { $0.start < $1.start }
        var scale = 1.0
        var anchorX = 0.5
        var anchorY = 0.5
        for zoom in sorted {
            if zoom.end <= time {
                scale = zoom.scale
                anchorX = zoom.anchorX
                anchorY = zoom.anchorY
            }
        }
        return (scale, anchorX, anchorY)
    }

    /// Source state for a specific zoom region (what it animates from at its start).
    static func zoomSourceState(for zoom: ZoomKeyframe, keyframes: [ZoomKeyframe]) -> (scale: Double, anchorX: Double, anchorY: Double) {
        zoomSourceState(at: zoom.start, keyframes: keyframes.filter { $0.id != zoom.id })
    }

    private struct ResolvedZoom {
        var scale: Double
        var anchorX: Double
        var anchorY: Double
        var easing: ZoomEasing
        var role: ZoomArrowRole
        var activeID: UUID?
        var trackID: UUID?
        var segmentStart: TimeInterval
        var segmentEnd: TimeInterval
    }

    private static func resolveZoom(at time: TimeInterval, keyframes: [ZoomKeyframe]) -> ResolvedZoom {
        let sorted = keyframes.sorted { $0.start < $1.start }
        var fromScale = 1.0
        var fromAnchorX = 0.5
        var fromAnchorY = 0.5

        for zoom in sorted {
            if time < zoom.start {
                break
            }
            if time <= zoom.end {
                let span = max(zoom.duration, 0.0001)
                var u = (time - zoom.start) / span
                u = min(max(u, 0), 1)
                if zoom.easing == .easeInOut {
                    u = u * u * (3 - 2 * u)
                }
                return ResolvedZoom(
                    scale: fromScale + (zoom.scale - fromScale) * u,
                    anchorX: fromAnchorX + (zoom.anchorX - fromAnchorX) * u,
                    anchorY: fromAnchorY + (zoom.anchorY - fromAnchorY) * u,
                    easing: zoom.easing,
                    role: zoom.role,
                    activeID: zoom.id,
                    trackID: zoom.trackID,
                    segmentStart: zoom.start,
                    segmentEnd: zoom.end
                )
            }
            // Past this region — hold its target until the next one.
            fromScale = zoom.scale
            fromAnchorX = zoom.anchorX
            fromAnchorY = zoom.anchorY
        }

        return ResolvedZoom(
            scale: fromScale,
            anchorX: fromAnchorX,
            anchorY: fromAnchorY,
            easing: .easeInOut,
            role: fromScale <= 1.05 ? .zoomOut : .zoomIn,
            activeID: nil,
            trackID: nil,
            segmentStart: time,
            segmentEnd: time + 0.15
        )
    }

    static func zoomTransform(zoom: ZoomKeyframe, renderSize: CGSize) -> CGAffineTransform {
        let scale = max(zoom.scale, 0.1)
        let anchor = CGPoint(x: zoom.anchorX * renderSize.width, y: zoom.anchorY * renderSize.height)
        let tx = renderSize.width * 0.5 - anchor.x * scale
        let ty = renderSize.height * 0.5 - anchor.y * scale
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: tx, ty: ty)
    }

    private static func addCaptionLayers(
        _ captions: [CaptionCue],
        to parent: CALayer,
        renderSize: CGSize,
        duration: TimeInterval
    ) {
        let sorted = captions.sorted { $0.start < $1.start }
        guard !sorted.isEmpty else { return }
        let boxWidth = renderSize.width * 0.84
        let boxHeight = max(renderSize.height * 0.12, 36)
        let boxX = (renderSize.width - boxWidth) * 0.5
        let boxY = renderSize.height * 0.06

        for cue in sorted {
            let end = min(max(cue.end, cue.start + 0.05), max(duration, cue.start + 0.05))
            let textLayer = CATextLayer()
            textLayer.contentsScale = 2
            textLayer.alignmentMode = .center
            textLayer.foregroundColor = NSColor.white.cgColor
            textLayer.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
            textLayer.cornerRadius = 8
            textLayer.font = overlayFont(for: .system, size: max(renderSize.height * 0.035, 18)) as CTFont
            textLayer.fontSize = max(renderSize.height * 0.035, 18)
            textLayer.string = cue.text
            textLayer.frame = CGRect(x: boxX, y: boxY, width: boxWidth, height: boxHeight)
            textLayer.opacity = 0

            let fadeIn = CABasicAnimation(keyPath: "opacity")
            fadeIn.fromValue = 0
            fadeIn.toValue = 1
            fadeIn.beginTime = AVCoreAnimationBeginTimeAtZero + cue.start
            fadeIn.duration = 0.12
            fadeIn.fillMode = .forwards
            fadeIn.isRemovedOnCompletion = false
            let fadeOut = CABasicAnimation(keyPath: "opacity")
            fadeOut.fromValue = 1
            fadeOut.toValue = 0
            fadeOut.beginTime = AVCoreAnimationBeginTimeAtZero + max(end - 0.12, cue.start)
            fadeOut.duration = 0.12
            fadeOut.fillMode = .forwards
            fadeOut.isRemovedOnCompletion = false
            textLayer.add(fadeIn, forKey: "in")
            textLayer.add(fadeOut, forKey: "out")
            parent.addSublayer(textLayer)
        }
    }

    private static func addCalloutLayers(_ callouts: [Callout], to parent: CALayer, renderSize: CGSize, duration: TimeInterval) {
        for callout in callouts {
            let w = max(callout.width * renderSize.width, 1)
            let h = max(callout.height * renderSize.height, 1)
            let frame = CGRect(
                x: callout.x * renderSize.width,
                y: callout.y * renderSize.height,
                width: w,
                height: h
            )

            let layer: CALayer
            switch callout.kind {
            case .text:
                layer = makePlainTextLayer(callout: callout, size: CGSize(width: w, height: h))
            case .blur:
                layer = makeBlurMaskLayer(size: CGSize(width: w, height: h), radius: callout.blurRadius)
            case .rectangle, .rounded, .circle, .arrow, .speechBubble:
                layer = makeShapeAnnotationLayer(callout: callout, size: CGSize(width: w, height: h))
            }

            layer.frame = frame
            if callout.kind == .arrow, abs(callout.rotationDegrees) > 0.01 {
                layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                layer.position = CGPoint(x: frame.midX, y: frame.midY)
                // Negate to match SwiftUI preview in the video composition coordinate space.
                let radians = CGFloat(-callout.rotationDegrees) * .pi / 180
                layer.transform = CATransform3DMakeRotation(radians, 0, 0, 1)
            }
            layer.opacity = 0
            let fadeIn = CABasicAnimation(keyPath: "opacity")
            fadeIn.fromValue = 0
            fadeIn.toValue = 1
            fadeIn.beginTime = AVCoreAnimationBeginTimeAtZero + callout.start
            fadeIn.duration = 0.15
            fadeIn.fillMode = .forwards
            fadeIn.isRemovedOnCompletion = false
            let fadeOut = CABasicAnimation(keyPath: "opacity")
            fadeOut.fromValue = 1
            fadeOut.toValue = 0
            fadeOut.beginTime = AVCoreAnimationBeginTimeAtZero + max(callout.end - 0.15, callout.start)
            fadeOut.duration = 0.15
            fadeOut.fillMode = .forwards
            fadeOut.isRemovedOnCompletion = false
            layer.add(fadeIn, forKey: "in")
            layer.add(fadeOut, forKey: "out")
            parent.addSublayer(layer)
        }
    }

    private static func makeShapeAnnotationLayer(callout: Callout, size: CGSize) -> CALayer {
        let container = CALayer()
        container.bounds = CGRect(origin: .zero, size: size)
        container.masksToBounds = false

        let shape = CAShapeLayer()
        let local = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
        shape.path = CalloutShapePath.cgPath(for: callout.kind, in: local)
        shape.frame = CGRect(origin: .zero, size: size)
        if callout.fillEnabled {
            shape.fillColor = EditorColor.cgColor(hex: callout.colorHex)
        } else {
            shape.fillColor = nil
        }
        if callout.strokeEnabled {
            shape.strokeColor = EditorColor.cgColor(hex: callout.strokeColorHex)
            shape.lineWidth = callout.lineWidth
        } else if !callout.fillEnabled {
            shape.strokeColor = EditorColor.cgColor(hex: callout.colorHex)
            shape.lineWidth = max(callout.lineWidth, 2)
        } else {
            shape.strokeColor = nil
            shape.lineWidth = 0
        }
        shape.lineJoin = .round
        container.addSublayer(shape)

        let label = callout.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !label.isEmpty {
            let padX: CGFloat = callout.kind == .arrow ? size.width * 0.08 : 8
            var padTop: CGFloat = 4
            var padBottom: CGFloat = 4
            if callout.kind == .speechBubble {
                padTop = size.height * 0.06
                padBottom = size.height * 0.2
            }
            let textSize = CGSize(
                width: max(size.width - padX * 2, 8),
                height: max(size.height - padTop - padBottom, 8)
            )
            let textLayer = makeFittedTextLayer(
                text: label,
                fontStyle: callout.fontStyle,
                fontSize: callout.fontSize,
                fillHex: callout.textColorHex,
                strokeEnabled: false,
                strokeHex: "#000000",
                alignment: callout.textAlignment,
                size: textSize
            )
            textLayer.frame = CGRect(
                x: padX,
                y: padTop,
                width: textSize.width,
                height: textSize.height
            )
            container.addSublayer(textLayer)
        }
        return container
    }

    private static func makePlainTextLayer(callout: Callout, size: CGSize) -> CALayer {
        makeFittedTextLayer(
            text: callout.text,
            fontStyle: callout.fontStyle,
            fontSize: callout.fontSize,
            fillHex: callout.colorHex,
            strokeEnabled: callout.strokeEnabled,
            strokeHex: callout.strokeColorHex,
            alignment: callout.textAlignment,
            size: size
        )
    }

    private static func makeFittedTextLayer(
        text: String,
        fontStyle: OverlayTextFont,
        fontSize: Double,
        fillHex: String,
        strokeEnabled: Bool,
        strokeHex: String,
        alignment: OverlayTextAlignment,
        size: CGSize
    ) -> CATextLayer {
        let layer = CATextLayer()
        let paragraph = NSMutableParagraphStyle()
        switch alignment {
        case .leading: paragraph.alignment = .left
        case .center: paragraph.alignment = .center
        case .trailing: paragraph.alignment = .right
        }
        var attrs: [NSAttributedString.Key: Any] = [
            .font: overlayFont(for: fontStyle, size: fontSize) as Any,
            .foregroundColor: NSColor(cgColor: EditorColor.cgColor(hex: fillHex)) as Any,
            .paragraphStyle: paragraph
        ]
        if strokeEnabled {
            attrs[.strokeColor] = NSColor(cgColor: EditorColor.cgColor(hex: strokeHex)) as Any
            attrs[.strokeWidth] = -max(2.0, fontSize * 0.07)
        }

        var fitSize = fontSize
        let maxWidth = max(size.width - 4, 8)
        let maxHeight = max(size.height - 2, 8)
        while fitSize > 8 {
            var trialAttrs = attrs
            trialAttrs[.font] = overlayFont(for: fontStyle, size: fitSize) as Any
            if strokeEnabled {
                trialAttrs[.strokeWidth] = -max(2.0, fitSize * 0.07)
            }
            let trial = NSAttributedString(string: text, attributes: trialAttrs)
            let bounds = trial.boundingRect(
                with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            )
            if bounds.height <= maxHeight { break }
            fitSize -= 1
        }
        attrs[.font] = overlayFont(for: fontStyle, size: fitSize) as Any
        if strokeEnabled {
            attrs[.strokeWidth] = -max(2.0, fitSize * 0.07)
        }
        layer.string = NSAttributedString(string: text, attributes: attrs)
        layer.alignmentMode = {
            switch alignment {
            case .leading: return .left
            case .center: return .center
            case .trailing: return .right
            }
        }()
        layer.isWrapped = true
        layer.masksToBounds = true
        layer.contentsScale = 2
        layer.bounds = CGRect(origin: .zero, size: size)
        return layer
    }

    private static func addCursorLayers(
        events: [CursorEvent],
        settings: CursorEffectSettings,
        to parent: CALayer,
        renderSize: CGSize,
        duration: TimeInterval
    ) {
        guard !events.isEmpty else { return }
        let highlight = CALayer()
        let diameter = settings.highlightRadius * 2
        highlight.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        highlight.cornerRadius = settings.highlightRadius
        highlight.backgroundColor = EditorColor.cgColor(hex: settings.highlightColorHex, alpha: settings.highlightOpacity)
        highlight.position = CGPoint(x: events[0].x * renderSize.width, y: events[0].y * renderSize.height)
        let posAnim = CAKeyframeAnimation(keyPath: "position")
        posAnim.values = events.map { CGPoint(x: $0.x * renderSize.width, y: $0.y * renderSize.height) }
        posAnim.keyTimes = events.map { NSNumber(value: max(0, min(1, $0.time / max(duration, 0.001)))) }
        posAnim.duration = duration
        posAnim.calculationMode = .linear
        posAnim.beginTime = AVCoreAnimationBeginTimeAtZero
        posAnim.isRemovedOnCompletion = false
        posAnim.fillMode = .forwards
        highlight.add(posAnim, forKey: "move")
        parent.addSublayer(highlight)

        guard settings.showClickRipple else { return }
        let rippleDuration = max(settings.rippleDuration, 0.2)
        let rippleScale = max(settings.rippleScale, 2)
        for event in events where event.kind == .click {
            let ripple = CALayer()
            ripple.bounds = CGRect(x: 0, y: 0, width: 12, height: 12)
            ripple.cornerRadius = 6
            ripple.borderWidth = 3
            ripple.borderColor = EditorColor.cgColor(hex: settings.rippleColorHex)
            ripple.backgroundColor = EditorColor.cgColor(hex: settings.rippleColorHex, alpha: 0.25)
            ripple.position = CGPoint(x: event.x * renderSize.width, y: event.y * renderSize.height)
            ripple.opacity = 0
            let show = CABasicAnimation(keyPath: "opacity")
            show.fromValue = 0.95
            show.toValue = 0
            show.beginTime = AVCoreAnimationBeginTimeAtZero + event.time
            show.duration = rippleDuration
            show.fillMode = .forwards
            show.isRemovedOnCompletion = false
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.4
            grow.toValue = rippleScale
            grow.beginTime = AVCoreAnimationBeginTimeAtZero + event.time
            grow.duration = rippleDuration
            grow.fillMode = .forwards
            grow.isRemovedOnCompletion = false
            ripple.add(show, forKey: "opacity")
            ripple.add(grow, forKey: "scale")
            parent.addSublayer(ripple)
        }
    }

    private static func makeBlurMaskLayer(size: CGSize, radius: Double) -> CALayer {
        let layer = CALayer()
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.backgroundColor = CGColor(gray: 1, alpha: 0.18)
        layer.cornerRadius = 8
        // Approximate privacy blur with frosted plate + noise-ish border for export CA path.
        layer.borderWidth = 1
        layer.borderColor = CGColor(gray: 1, alpha: 0.25)
        layer.shadowOpacity = Float(min(radius / 40, 0.6))
        layer.shadowRadius = CGFloat(radius)
        layer.shadowColor = CGColor(gray: 0, alpha: 1)
        return layer
    }

    private static func overlayFont(for style: OverlayTextFont, size: CGFloat) -> CTFont {
        let base = NSFont.systemFont(ofSize: size, weight: .semibold)
        switch style {
        case .system:
            return base as CTFont
        case .mono:
            return NSFont.monospacedSystemFont(ofSize: size, weight: .semibold) as CTFont
        case .rounded:
            if let descriptor = base.fontDescriptor.withDesign(.rounded),
               let font = NSFont(descriptor: descriptor, size: size) {
                return font as CTFont
            }
            return base as CTFont
        case .serif:
            if let descriptor = base.fontDescriptor.withDesign(.serif),
               let font = NSFont(descriptor: descriptor, size: size) {
                return font as CTFont
            }
            return base as CTFont
        }
    }
}
