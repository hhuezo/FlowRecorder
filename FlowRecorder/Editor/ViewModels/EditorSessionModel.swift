import AppKit
import AVFoundation
import Foundation
import Observation

enum EditorTool: String, CaseIterable, Identifiable {
    case select
    case text
    case shapes
    case blur
    case zoom
    case speed
    case volume
    case titles
    case markers
    case transitions
    case captions

    var id: String { rawValue }

    var label: String {
        switch self {
        case .select: L10n.t("Select", es: "Seleccionar")
        case .text: L10n.t("Text", es: "Texto")
        case .shapes: L10n.t("Shapes", es: "Formas")
        case .blur: L10n.t("Blur", es: "Desenfoque")
        case .zoom: L10n.t("Zoom", es: "Zoom")
        case .speed: L10n.t("Speed", es: "Velocidad")
        case .volume: L10n.t("Volume", es: "Volumen")
        case .titles: L10n.t("Titles", es: "Títulos")
        case .markers: L10n.t("Markers", es: "Marcadores")
        case .transitions: L10n.t("Transitions", es: "Transiciones")
        case .captions: L10n.t("Captions", es: "Subtítulos")
        }
    }

    var systemImage: String {
        switch self {
        case .select: "cursorarrow"
        case .text: "textformat"
        case .shapes: "square.dashed"
        case .blur: "eye.trianglebadge.exclamationmark"
        case .zoom: "plus.magnifyingglass"
        case .speed: "gauge.with.dots.needle.33percent"
        case .volume: "speaker.wave.2"
        case .titles: "text.below.photo"
        case .markers: "bookmark"
        case .transitions: "sparkles"
        case .captions: "captions.bubble"
        }
    }

    /// Kind placed on the preview when this tool is active (if any).
    /// Shapes uses `EditorSessionModel.pendingCalloutKind` instead.
    var calloutKind: CalloutKind? {
        switch self {
        case .text: .text
        case .blur: .blur
        case .select, .shapes, .zoom, .speed, .volume, .titles, .markers, .transitions, .captions: nil
        }
    }

    var optionsTitle: String {
        switch self {
        case .select: L10n.t("Selection options", es: "Opciones de selección")
        case .text: L10n.t("Text options", es: "Opciones de texto")
        case .shapes: L10n.t("Shape options", es: "Opciones de formas")
        case .blur: L10n.t("Blur options", es: "Opciones de desenfoque")
        case .zoom: L10n.t("Zoom options", es: "Opciones de zoom")
        case .speed: L10n.t("Speed options", es: "Opciones de velocidad")
        case .volume: L10n.t("Volume options", es: "Opciones de volumen")
        case .titles: L10n.t("Title options", es: "Opciones de títulos")
        case .markers: L10n.t("Marker options", es: "Opciones de marcadores")
        case .transitions: L10n.t("Transition options", es: "Opciones de transición")
        case .captions: L10n.t("Caption options", es: "Opciones de subtítulos")
        }
    }

    /// Tools shown in the inspector rail (Select lives next to Split in the timeline).
    static var paletteTools: [EditorTool] {
        allCases.filter { $0 != .select }
    }
}

@Observable
@MainActor
final class EditorSessionModel {
    var project: EditorProject
    var projectURL: URL
    var cursorEvents: [CursorEvent] = []

    var currentTime: TimeInterval = 0
    var isPlaying = false
    var selectedClipID: TimelineClip.ID?
    var selectedTrackID: TimelineTrack.ID?
    var selectedCalloutID: Callout.ID?
    var selectedZoomID: ZoomKeyframe.ID?
    var selectedTransitionID: ClipTransition.ID?
    var selectedTool: EditorTool = .select
    /// Stroke style used when placing a callout from the Callout tool.
    var pendingCalloutKind: CalloutKind = .rectangle
    private var calloutTransformUndoPushed = false

    /// Draft fields for the Titles tool (editable before insert; text stays editable as callouts).
    var draftTitleText: String = L10n.t("My title", es: "Mi título")
    var draftSubtitleText: String = ""
    var draftTitleBackgroundHex: String = "#0F1115"
    var draftTitleBackgroundImagePath: String?

    var isExporting = false
    var exportProgress: Double = 0
    var lastError: String?
    var lastExportURL: URL?

    /// Horizontal timeline scale (pixels per second).
    var timelinePixelsPerSecond: Double = 80
    static let minTimelineZoom: Double = 20
    static let maxTimelineZoom: Double = 400

    /// Preview canvas size relative to project resolution (`nil` = fit in the view).
    var previewDisplayScale: Double? = nil
    static let previewScalePresets: [Double] = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    /// When enabled, nearby clip edges snap together (no small gaps).
    var magnetSnapEnabled = false
    /// Snap distance ≈ 12px at the current timeline zoom (min 0.1s).
    private var magnetSnapThreshold: TimeInterval {
        max(0.1, 12 / timelinePixelsPerSecond)
    }

    private(set) var player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var undoStack: [EditorProject] = []
    private var redoStack: [EditorProject] = []
    private var autosaveTask: Task<Void, Never>?
    private var isApplyingSnapshot = false

    var duration: TimeInterval { max(project.timelineDuration, 0.01) }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    var selectedClip: TimelineClip? {
        guard let selectedClipID else { return nil }
        return findClip(id: selectedClipID)?.clip
    }

    var selectedTrack: TimelineTrack? {
        if let selectedTrackID {
            return project.tracks.first(where: { $0.id == selectedTrackID })
        }
        if let selectedClipID, let found = findClip(id: selectedClipID) {
            return project.tracks[found.trackIndex]
        }
        return project.tracks.first
    }

    var selectedCallout: Callout? {
        guard let selectedCalloutID else { return nil }
        return project.callouts.first(where: { $0.id == selectedCalloutID })
    }

    var currentZoom: ZoomKeyframe {
        CompositionBuilder.interpolateZoom(at: currentTime, keyframes: project.zoomKeyframes)
    }

    var hasCursorData: Bool { !cursorEvents.isEmpty }

    var visibleTracks: [TimelineTrack] { project.visibleTracks }

    /// Whether a timeline lane currently carries audible media.
    func trackHasAudio(_ track: TimelineTrack) -> Bool {
        switch track.kind {
        case .audio:
            return track.clips.contains { mediaHasAudio(path: $0.mediaPath) }
        case .video:
            // Separated mode: sound lives on audio lanes, not on video.
            guard !project.audioSeparated else { return false }
            return track.clips.contains { mediaHasAudio(path: $0.mediaPath) }
        }
    }

    /// Looks up library metadata; falls back to project stream count for the primary file.
    func mediaHasAudio(path: String) -> Bool {
        if let asset = project.mediaLibrary.first(where: { $0.path == path }) {
            return asset.hasAudio && asset.audioTrackCount > 0
        }
        if path == project.mediaPath {
            return project.mediaAudioStreamCount > 0
        }
        return false
    }

    init(project: EditorProject, projectURL: URL) {
        self.project = project
        self.projectURL = projectURL
        normalizeDefaultJoinedAudio()
        ensureAtLeastOneVideoTrack()
        normalizeOverlayTrackAssignments()
        self.selectedClipID = self.project.videoTracks.flatMap(\.clips).first?.id
            ?? self.project.allClips.first?.id
        self.selectedTrackID = self.project.videoTracks.first?.id ?? self.project.tracks.first?.id
        self.cursorEvents = ProjectStore.loadCursorEvents(from: self.project.cursorLogURL)
        rebuildPlayer()
        installObservers()
    }

    /// Creates a new empty video track (above existing video) for annotations / zoom.
    @discardableResult
    func makeNewOverlayVideoTrack(named name: String) -> UUID {
        let track = TimelineTrack(
            id: UUID(),
            kind: .video,
            name: name,
            volume: 1,
            opacity: 1,
            isMuted: false,
            clips: []
        )
        if let firstVideo = project.tracks.firstIndex(where: { $0.kind == .video }) {
            project.tracks.insert(track, at: firstVideo)
        } else {
            project.tracks.insert(track, at: 0)
        }
        selectedTrackID = track.id
        return track.id
    }

    private func overlayTrackName(for kind: CalloutKind) -> String {
        switch kind {
        case .text: return L10n.t("Text", es: "Texto")
        case .blur: return L10n.t("Blur", es: "Desenfoque")
        case .rectangle, .rounded, .circle, .arrow, .speechBubble:
            return L10n.t("Annotation", es: "Anotación")
        }
    }

    /// Assign orphan/legacy overlays to a valid video track.
    private func normalizeOverlayTrackAssignments() {
        let videoIDs = Set(project.videoTracks.map(\.id))
        guard let fallback = project.videoTracks.first?.id else { return }
        for i in project.callouts.indices {
            if !videoIDs.contains(project.callouts[i].trackID) {
                project.callouts[i].trackID = fallback
            }
        }
        for i in project.zoomKeyframes.indices {
            if !videoIDs.contains(project.zoomKeyframes[i].trackID) {
                project.zoomKeyframes[i].trackID = fallback
            }
        }
    }

    /// Audio+video stay joined unless the user explicitly separated them.
    private func normalizeDefaultJoinedAudio() {
        guard !project.audioSeparated else { return }
        let audioLanes = project.audioTracks
        if !audioLanes.isEmpty {
            var volumes = project.attachedAudioVolumes
            var mutes = project.attachedAudioMuted
            for (index, lane) in audioLanes.enumerated() {
                if index < volumes.count { volumes[index] = lane.volume } else { volumes.append(lane.volume) }
                if index < mutes.count { mutes[index] = lane.isMuted } else { mutes.append(lane.isMuted) }
            }
            project.attachedAudioVolumes = volumes
            project.attachedAudioMuted = mutes
            if project.mediaAudioStreamCount < audioLanes.count {
                project.mediaAudioStreamCount = audioLanes.count
            }
            project.tracks.removeAll { $0.kind == .audio }
        }
        project.audioSeparated = false
    }

    private func ensureAtLeastOneVideoTrack() {
        if project.videoTracks.isEmpty {
            project.tracks.insert(
                TimelineTrack(
                    id: UUID(),
                    kind: .video,
                    name: L10n.t("Main", es: "Principal"),
                    volume: 1,
                    opacity: 1,
                    isMuted: false,
                    clips: []
                ),
                at: 0
            )
        }
    }

    var canDeleteSelectedTrack: Bool {
        guard let id = selectedTrackID else { return false }
        return canDeleteTrack(id)
    }

    func canDeleteTrack(_ trackID: TimelineTrack.ID) -> Bool {
        guard let track = project.tracks.first(where: { $0.id == trackID }) else { return false }
        if track.kind == .video {
            // Always keep at least one video track.
            return project.videoTracks.count > 1
        }
        // Audio lanes only exist when separated; they can be deleted freely.
        return project.audioSeparated
    }

    func deleteTrack(_ trackID: TimelineTrack.ID) {
        guard canDeleteTrack(trackID),
              let index = project.tracks.firstIndex(where: { $0.id == trackID })
        else { return }
        pushUndo()
        let removed = project.tracks.remove(at: index)
        ensureAtLeastOneVideoTrack()
        // Move annotations that lived on the deleted track onto a remaining video track.
        if let fallback = project.videoTracks.first?.id {
            for i in project.callouts.indices where project.callouts[i].trackID == removed.id {
                project.callouts[i].trackID = fallback
            }
            for i in project.zoomKeyframes.indices where project.zoomKeyframes[i].trackID == removed.id {
                project.zoomKeyframes[i].trackID = fallback
            }
        }
        if selectedTrackID == removed.id {
            selectedTrackID = project.videoTracks.first?.id ?? project.tracks.first?.id
        }
        if let selectedClipID,
           findClip(id: selectedClipID) == nil {
            self.selectedClipID = project.visibleTracks.flatMap(\.clips).first?.id
        }
        // If user deleted all audio lanes, treat as joined again.
        if project.audioSeparated, project.audioTracks.isEmpty {
            project.audioSeparated = false
        }
        commitChange(rebuild: true)
    }

    func deleteSelectedTrack() {
        guard let id = selectedTrackID else { return }
        deleteTrack(id)
    }

    func close() {
        pause()
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        autosaveTask?.cancel()
        saveNow()
    }

    // MARK: - Playback

    func togglePlay() {
        if isPlaying { pause() } else { play() }
    }

    func zoomTimeline(by factor: Double) {
        let next = timelinePixelsPerSecond * factor
        timelinePixelsPerSecond = min(Self.maxTimelineZoom, max(Self.minTimelineZoom, next))
    }

    func setTimelineZoom(_ value: Double) {
        timelinePixelsPerSecond = min(Self.maxTimelineZoom, max(Self.minTimelineZoom, value))
    }

    func resetTimelineZoom() {
        timelinePixelsPerSecond = 80
    }

    func play() {
        if currentTime >= duration - 0.05 { seek(to: 0) }
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func seek(to time: TimeInterval) {
        let clamped = min(max(time, 0), duration)
        currentTime = clamped
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // MARK: - Media library

    /// Inspects files and adds them to the project media bin (without placing on the timeline).
    /// Copies into the project `.media` folder so sandboxed playback keeps working.
    @discardableResult
    func importMedia(urls: [URL]) async -> Int {
        var newAssets: [MediaAsset] = []
        for url in urls {
            let localURL: URL
            do {
                localURL = try ProjectStore.importMediaFile(url, intoProjectAt: projectURL)
            } catch {
                continue
            }
            guard let asset = await inspectMedia(url: localURL) else { continue }
            if project.mediaLibrary.contains(where: { $0.path == asset.path }) { continue }
            if newAssets.contains(where: { $0.path == asset.path }) { continue }
            newAssets.append(asset)
        }
        guard !newAssets.isEmpty else {
            if !urls.isEmpty {
                lastError = L10n.t(
                    "Could not import those media files.",
                    es: "No se pudieron importar esos archivos de medios."
                )
            }
            return 0
        }
        pushUndo()
        project.mediaLibrary.append(contentsOf: newAssets)
        lastError = nil
        commitChange(rebuild: false)
        return newAssets.count
    }

    /// Places a library asset on the timeline after the last clip on the target track.
    /// (Appending avoids mid-clip gaps that leave the preview black.)
    func insertMediaAssetOnTimeline(_ assetID: MediaAsset.ID) {
        guard let asset = project.mediaLibrary.first(where: { $0.id == assetID }) else { return }
        guard FileManager.default.fileExists(atPath: asset.path) else {
            lastError = L10n.t("The media file was not found.", es: "No se encontró el archivo de medios.")
            return
        }

        pushUndo()
        let groupID = UUID()

        if asset.hasVideo {
            guard let trackIndex = targetVideoTrackIndex() else { return }
            let start = trackEndTime(trackIndex: trackIndex)
            let clip = TimelineClip(
                id: UUID(),
                mediaPath: asset.path,
                sourceIn: 0,
                sourceOut: asset.duration,
                timelineStart: start,
                mediaTrackIndex: 0,
                linkedGroupID: groupID
            )
            appendClip(clip, toTrackIndex: trackIndex)
            selectedClipID = clip.id
            selectedTrackID = project.tracks[trackIndex].id
            seek(to: start)

            if asset.hasAudio, project.audioSeparated, asset.audioTrackCount > 0 {
                ensureAudioTracks(count: asset.audioTrackCount)
                for stream in 0..<asset.audioTrackCount {
                    guard let audioIndex = audioTrackIndex(forStream: stream) else { continue }
                    let audioClip = TimelineClip(
                        id: UUID(),
                        mediaPath: asset.path,
                        sourceIn: 0,
                        sourceOut: asset.duration,
                        timelineStart: start,
                        mediaTrackIndex: stream,
                        linkedGroupID: groupID
                    )
                    appendClip(audioClip, toTrackIndex: audioIndex)
                }
            }
        } else if asset.hasAudio {
            if !project.audioSeparated {
                if project.mediaAudioStreamCount > 0 {
                    separateAudioFromVideoWithoutUndo()
                } else {
                    project.audioSeparated = true
                }
            }
            ensureAudioTracks(count: max(asset.audioTrackCount, 1))
            guard let audioIndex = audioTrackIndex(forStream: 0) ?? project.tracks.firstIndex(where: { $0.kind == .audio }) else {
                return
            }
            let start = trackEndTime(trackIndex: audioIndex)
            let clip = TimelineClip(
                id: UUID(),
                mediaPath: asset.path,
                sourceIn: 0,
                sourceOut: asset.duration,
                timelineStart: start,
                mediaTrackIndex: 0,
                linkedGroupID: nil
            )
            appendClip(clip, toTrackIndex: audioIndex)
            selectedClipID = clip.id
            selectedTrackID = project.tracks[audioIndex].id
            seek(to: start)
        } else {
            lastError = L10n.t("Unsupported media file.", es: "Archivo de medios no compatible.")
            return
        }

        selectedTransitionID = nil
        selectedZoomID = nil
        selectedCalloutID = nil
        lastError = nil
        commitChange(rebuild: true)
    }

    private func trackEndTime(trackIndex: Int) -> TimeInterval {
        let tracks = project.tracks
        guard tracks.indices.contains(trackIndex) else { return 0 }
        return tracks[trackIndex].clips.map(\.timelineEnd).max() ?? 0
    }

    func removeMediaAssetFromLibrary(_ assetID: MediaAsset.ID) {
        guard let asset = project.mediaLibrary.first(where: { $0.id == assetID }) else { return }
        // Keep the original recording in the bin.
        if asset.path == project.mediaPath { return }
        pushUndo()
        project.mediaLibrary.removeAll { $0.id == assetID }
        commitChange(rebuild: false)
    }

    private static let stillImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "tif", "tiff", "heic", "bmp"
    ]

    private func inspectMedia(url: URL) async -> MediaAsset? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }

        let ext = url.pathExtension.lowercased()
        if Self.stillImageExtensions.contains(ext) {
            return await convertStillImageToMediaAsset(url)
        }

        let asset = AVURLAsset(url: url)
        do {
            let videos = try await asset.loadTracks(withMediaType: .video)
            let audios = try await asset.loadTracks(withMediaType: .audio)
            let hasVideo = !videos.isEmpty
            let hasAudio = !audios.isEmpty
            guard hasVideo || hasAudio else {
                // Some GIFs / images may not expose tracks via AVFoundation.
                if Self.stillImageExtensions.contains(ext) {
                    return await convertStillImageToMediaAsset(url)
                }
                return nil
            }

            // Prefer the video track duration so timeline inserts don't exceed available media.
            let duration: TimeInterval
            if let video = videos.first {
                let range = try await video.load(.timeRange)
                duration = max(range.duration.seconds, 0.01)
            } else if let audio = audios.first {
                let range = try await audio.load(.timeRange)
                duration = max(range.duration.seconds, 0.01)
            } else {
                duration = max(try await asset.load(.duration).seconds, 0.01)
            }

            return MediaAsset(
                id: UUID(),
                path: url.path,
                name: url.deletingPathExtension().lastPathComponent,
                kind: hasVideo ? .video : .audio,
                duration: duration,
                hasVideo: hasVideo,
                hasAudio: hasAudio,
                audioTrackCount: audios.count
            )
        } catch {
            if Self.stillImageExtensions.contains(ext) {
                return await convertStillImageToMediaAsset(url)
            }
            return nil
        }
    }

    /// Converts a still / GIF into a silent MOV in the project media folder (default 3s).
    private func convertStillImageToMediaAsset(_ imageURL: URL) async -> MediaAsset? {
        let folder = ProjectStore.mediaDirectory(forProjectAt: projectURL)
        let size = project.renderSize.cgSize
        let duration: TimeInterval = 3
        do {
            let movURL = try StillMediaFactory.movieURL(
                fromImageURL: imageURL,
                size: size.width > 1 ? size : CGSize(width: 1920, height: 1080),
                duration: duration,
                into: folder
            )
            // Drop the raw image copy when it lived in the project media folder.
            if imageURL.deletingLastPathComponent().path == folder.path,
               imageURL.pathExtension.lowercased() != "mov" {
                try? FileManager.default.removeItem(at: imageURL)
            }
            let kind: MediaAssetKind = imageURL.pathExtension.lowercased() == "gif" ? .video : .image
            return MediaAsset(
                id: UUID(),
                path: movURL.path,
                name: imageURL.deletingPathExtension().lastPathComponent,
                kind: kind,
                duration: duration,
                hasVideo: true,
                hasAudio: false,
                audioTrackCount: 0
            )
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    private func targetVideoTrackIndex() -> Int? {
        if let selectedTrackID,
           let index = project.tracks.firstIndex(where: { $0.id == selectedTrackID && $0.kind == .video }) {
            return index
        }
        return project.tracks.firstIndex(where: { $0.kind == .video })
    }

    private func audioTrackIndex(forStream stream: Int) -> Int? {
        let audioIndices = project.tracks.indices.filter { project.tracks[$0].kind == .audio }
        guard stream < audioIndices.count else { return audioIndices.last }
        return audioIndices[stream]
    }

    private func ensureAudioTracks(count: Int) {
        let needed = max(count, 1)
        var existing = project.audioTracks.count
        while existing < needed {
            let track = TimelineTrack(
                id: UUID(),
                kind: .audio,
                name: L10n.tf("Audio %d", es: "Audio %d", existing + 1),
                volume: 1,
                opacity: 1,
                isMuted: false,
                clips: []
            )
            insertTrackAboveLast(track, kind: .audio)
            existing += 1
        }
    }

    /// Like `separateAudioFromVideo` but assumes undo was already pushed.
    private func separateAudioFromVideoWithoutUndo() {
        guard !project.audioSeparated else { return }
        guard project.mediaAudioStreamCount > 0 else {
            project.audioSeparated = true
            return
        }
        var tracks = project.tracks.filter { $0.kind != .audio }
        for t in tracks.indices where tracks[t].kind == .video {
            for c in tracks[t].clips.indices where tracks[t].clips[c].linkedGroupID == nil {
                tracks[t].clips[c].linkedGroupID = tracks[t].clips[c].id
            }
        }
        let videoClips = tracks.filter { $0.kind == .video }.flatMap(\.clips)
        for streamIndex in 0..<project.mediaAudioStreamCount {
            let volume = streamIndex < project.attachedAudioVolumes.count
                ? project.attachedAudioVolumes[streamIndex]
                : 1
            let muted = streamIndex < project.attachedAudioMuted.count
                ? project.attachedAudioMuted[streamIndex]
                : false
            let name: String
            switch streamIndex {
            case 0: name = L10n.t("System Audio", es: "Audio sistema")
            case 1: name = L10n.t("Microphone", es: "Micrófono")
            default: name = L10n.tf("Audio %d", es: "Audio %d", streamIndex + 1)
            }
            let clips: [TimelineClip] = videoClips.map { video in
                TimelineClip(
                    id: UUID(),
                    mediaPath: video.mediaPath,
                    sourceIn: video.sourceIn,
                    sourceOut: video.sourceOut,
                    timelineStart: video.timelineStart,
                    mediaTrackIndex: streamIndex,
                    linkedGroupID: video.linkedGroupID,
                    speed: video.speed
                )
            }
            tracks.append(
                TimelineTrack(
                    id: UUID(),
                    kind: .audio,
                    name: name,
                    volume: volume,
                    opacity: 1,
                    isMuted: muted,
                    clips: clips
                )
            )
        }
        project.tracks = tracks
        project.audioSeparated = true
    }

    // MARK: - Tracks

    func addVideoTrack() {
        pushUndo()
        let count = project.videoTracks.count + 1
        let track = TimelineTrack(
            id: UUID(),
            kind: .video,
            name: L10n.tf("Video %d", es: "Vídeo %d", count),
            volume: 1,
            opacity: 1,
            isMuted: false,
            clips: []
        )
        insertTrackAboveLast(track, kind: .video)
        selectedTrackID = track.id
        commitChange(rebuild: false)
    }

    func addAudioTrack() {
        guard project.audioSeparated else {
            lastError = L10n.t(
                "Separate audio first to add audio tracks.",
                es: "Primero separa el audio para añadir pistas de audio."
            )
            return
        }
        pushUndo()
        let count = project.audioTracks.count + 1
        let track = TimelineTrack(
            id: UUID(),
            kind: .audio,
            name: L10n.tf("Audio %d", es: "Audio %d", count),
            volume: 1,
            opacity: 1,
            isMuted: false,
            clips: []
        )
        insertTrackAboveLast(track, kind: .audio)
        selectedTrackID = track.id
        commitChange(rebuild: false)
    }

    func toggleAudioSeparation() {
        if project.audioSeparated {
            joinAudioToVideo()
        } else {
            separateAudioFromVideo()
        }
    }

    /// Creates editable audio lanes mirrored from video clips.
    func separateAudioFromVideo() {
        guard !project.audioSeparated else { return }
        guard project.mediaAudioStreamCount > 0 else {
            lastError = L10n.t("This recording has no audio streams to separate.", es: "Esta grabación no tiene pistas de audio para separar.")
            return
        }
        pushUndo()

        // Remove any leftover empty audio lanes first.
        project.tracks.removeAll { $0.kind == .audio }

        // Normalize linked IDs on video clips, then mirror into audio lanes.
        for t in project.tracks.indices where project.tracks[t].kind == .video {
            for c in project.tracks[t].clips.indices {
                if project.tracks[t].clips[c].linkedGroupID == nil {
                    project.tracks[t].clips[c].linkedGroupID = project.tracks[t].clips[c].id
                }
            }
        }

        let videoClips = project.videoTracks.flatMap(\.clips)
        for streamIndex in 0..<project.mediaAudioStreamCount {
            let volume = streamIndex < project.attachedAudioVolumes.count
                ? project.attachedAudioVolumes[streamIndex]
                : 1
            let muted = streamIndex < project.attachedAudioMuted.count
                ? project.attachedAudioMuted[streamIndex]
                : false
            let name: String
            switch streamIndex {
            case 0: name = L10n.t("System Audio", es: "Audio sistema")
            case 1: name = L10n.t("Microphone", es: "Micrófono")
            default: name = L10n.tf("Audio %d", es: "Audio %d", streamIndex + 1)
            }
            let clips: [TimelineClip] = videoClips.map { video in
                TimelineClip(
                    id: UUID(),
                    mediaPath: video.mediaPath,
                    sourceIn: video.sourceIn,
                    sourceOut: video.sourceOut,
                    timelineStart: video.timelineStart,
                    mediaTrackIndex: streamIndex,
                    linkedGroupID: video.linkedGroupID,
                    speed: video.speed
                )
            }
            project.tracks.append(
                TimelineTrack(
                    id: UUID(),
                    kind: .audio,
                    name: name,
                    volume: volume,
                    opacity: 1,
                    isMuted: muted,
                    clips: clips
                )
            )
        }

        project.audioSeparated = true
        selectedTrackID = project.audioTracks.first?.id ?? selectedTrackID
        lastError = nil
        commitChange(rebuild: true)
    }

    /// Removes audio lanes; audio follows video again.
    func joinAudioToVideo() {
        guard project.audioSeparated else { return }
        pushUndo()

        // Persist current audio lane volumes into attached settings.
        let audioLanes = project.audioTracks
        var volumes = project.attachedAudioVolumes
        var mutes = project.attachedAudioMuted
        for (index, lane) in audioLanes.enumerated() {
            if index < volumes.count {
                volumes[index] = lane.volume
            } else {
                volumes.append(lane.volume)
            }
            if index < mutes.count {
                mutes[index] = lane.isMuted
            } else {
                mutes.append(lane.isMuted)
            }
        }
        project.attachedAudioVolumes = volumes
        project.attachedAudioMuted = mutes
        project.tracks.removeAll { $0.kind == .audio }
        project.audioSeparated = false
        selectedTrackID = project.videoTracks.first?.id
        lastError = nil
        commitChange(rebuild: true)
    }

    func setAttachedAudioVolume(streamIndex: Int, volume: Double) {
        guard streamIndex >= 0 else { return }
        pushUndo()
        while project.attachedAudioVolumes.count <= streamIndex {
            project.attachedAudioVolumes.append(1)
        }
        while project.attachedAudioMuted.count <= streamIndex {
            project.attachedAudioMuted.append(false)
        }
        project.attachedAudioVolumes[streamIndex] = min(max(volume, 0), 1.5)
        if volume > 0.001 {
            project.attachedAudioMuted[streamIndex] = false
        }
        commitChange(rebuild: true)
    }

    func setAttachedAudioMuted(streamIndex: Int, muted: Bool) {
        guard streamIndex >= 0 else { return }
        pushUndo()
        while project.attachedAudioMuted.count <= streamIndex {
            project.attachedAudioMuted.append(false)
        }
        project.attachedAudioMuted[streamIndex] = muted
        commitChange(rebuild: true)
    }

    func duplicateSelectedClipToOverlayTrack() {
        guard let clip = selectedClip else { return }
        pushUndo()
        var copy = clip
        copy.id = UUID()
        copy.linkedGroupID = nil
        copy.timelineStart = currentTime

        if let overlayIndex = project.tracks.firstIndex(where: { $0.kind == .video && $0.id != selectedTrackID }) {
            project.tracks[overlayIndex].clips.append(copy)
            selectedTrackID = project.tracks[overlayIndex].id
        } else {
            let track = TimelineTrack(
                id: UUID(),
                kind: .video,
                name: L10n.t("Overlay", es: "Superposición"),
                volume: 1,
                opacity: 0.85,
                isMuted: false,
                clips: [copy]
            )
            insertTrackAboveLast(track, kind: .video)
            selectedTrackID = track.id
        }
        selectedClipID = copy.id
        commitChange(rebuild: true)
    }

    /// Inserts a track above the last track of the same kind (not below).
    private func insertTrackAboveLast(_ track: TimelineTrack, kind: TrackKind) {
        if let lastIndex = project.tracks.lastIndex(where: { $0.kind == kind }) {
            project.tracks.insert(track, at: lastIndex)
        } else if kind == .video {
            project.tracks.insert(track, at: 0)
        } else {
            project.tracks.append(track)
        }
    }

    func setTrackMuted(_ trackID: TimelineTrack.ID, muted: Bool) {
        guard let index = project.tracks.firstIndex(where: { $0.id == trackID }) else { return }
        pushUndo()
        project.tracks[index].isMuted = muted
        commitChange(rebuild: true)
    }

    func setTrackVolume(_ trackID: TimelineTrack.ID, volume: Double) {
        guard let index = project.tracks.firstIndex(where: { $0.id == trackID }) else { return }
        pushUndo()
        project.tracks[index].volume = min(max(volume, 0), 1.5)
        if volume > 0.001 { project.tracks[index].isMuted = false }
        commitChange(rebuild: true)
    }

    func setTrackOpacity(_ trackID: TimelineTrack.ID, opacity: Double) {
        guard let index = project.tracks.firstIndex(where: { $0.id == trackID }) else { return }
        pushUndo()
        project.tracks[index].opacity = min(max(opacity, 0), 1)
        commitChange(rebuild: true)
    }

    // MARK: - Timeline edits

    func splitAtPlayhead() {
        guard let found = clipAtPlayhead() else { return }
        let clip = found.clip
        let originTrackIndex = found.trackIndex
        let local = currentTime - clip.timelineStart
        guard local > 0.05, local < clip.duration - 0.05 else { return }

        pushUndo()
        let rate = max(clip.speed, TimelineClip.minSpeed)
        let sourceSplit = clip.sourceIn + local * rate
        // Right half must not share linkedGroupID with the left — otherwise speed/volume
        // edits sync both pieces and packClipsAfter / syncLinkedTimelineStarts smash the lane.
        let keepCrossTrackLink = clip.linkedGroupID != nil
        let rightGroupID = UUID()
        var selectedRightID: TimelineClip.ID?

        applyToLinkedGroup(of: clip) { target, trackIndex, clipIndex in
            var left = target
            left.sourceOut = sourceSplit
            // Left keeps its original linkedGroupID (video↔audio of this half).

            var right = target
            right.id = UUID()
            right.sourceIn = sourceSplit
            right.timelineStart = currentTime
            right.linkedGroupID = keepCrossTrackLink ? rightGroupID : nil

            project.tracks[trackIndex].clips[clipIndex] = left
            project.tracks[trackIndex].clips.append(right)
            if trackIndex == originTrackIndex {
                selectedRightID = right.id
            }
        }
        selectedClipID = selectedRightID
        commitChange(rebuild: true)
    }

    /// Changes clip speed; timeline duration updates and later clips on the track ripple.
    func setSelectedClipSpeed(_ speed: Double) {
        guard let id = selectedClipID, let found = findClip(id: id) else { return }
        let clamped = (min(max(speed, TimelineClip.minSpeed), TimelineClip.maxSpeed) * 100).rounded() / 100
        guard abs(found.clip.speed - clamped) > 0.001 else { return }

        pushUndo()
        applyToLinkedGroup(of: found.clip) { target, trackIndex, clipIndex in
            var clip = target
            clip.speed = clamped
            project.tracks[trackIndex].clips[clipIndex] = clip
        }

        if let updated = findClip(id: id) {
            packClipsAfter(trackIndex: updated.trackIndex, pivotID: id)
            if let group = updated.clip.linkedGroupID {
                syncLinkedTimelineStarts(groupID: group, primaryID: id)
                for trackIndex in project.tracks.indices {
                    guard let linked = project.tracks[trackIndex].clips.first(where: { $0.linkedGroupID == group })
                    else { continue }
                    packClipsAfter(trackIndex: trackIndex, pivotID: linked.id)
                }
            }
            pruneInvalidTransitions()
        }
        selectedClipID = id
        commitChange(rebuild: true)
    }

    /// Changes audio gain for the selected clip (and its linked audio/video partners).
    func setSelectedClipVolume(_ volume: Double) {
        guard let id = selectedClipID, let found = findClip(id: id) else { return }
        let clamped = (min(max(volume, TimelineClip.minVolume), TimelineClip.maxVolume) * 100).rounded() / 100
        guard abs(found.clip.volume - clamped) > 0.001 else { return }

        pushUndo()
        applyToLinkedGroup(of: found.clip) { target, trackIndex, clipIndex in
            var clip = target
            clip.volume = clamped
            project.tracks[trackIndex].clips[clipIndex] = clip
        }
        selectedClipID = id
        commitChange(rebuild: true)
    }

    /// Display name for a joined-mode audio stream (system / mic / …).
    func attachedAudioStreamName(streamIndex: Int) -> String {
        switch streamIndex {
        case 0: return L10n.t("System Audio", es: "Audio sistema")
        case 1: return L10n.t("Microphone", es: "Micrófono")
        default: return L10n.tf("Audio %d", es: "Audio %d", streamIndex + 1)
        }
    }

    /// Tight-packs every clip that starts at/after the pivot so neighbors follow duration changes.
    private func packClipsAfter(trackIndex: Int, pivotID: TimelineClip.ID) {
        var tracks = project.tracks
        guard tracks.indices.contains(trackIndex),
              let pivot = tracks[trackIndex].clips.first(where: { $0.id == pivotID })
        else { return }

        var before: [TimelineClip] = []
        var after: [TimelineClip] = []
        for clip in tracks[trackIndex].clips where clip.id != pivotID {
            if clip.timelineStart + 0.0001 < pivot.timelineStart {
                before.append(clip)
            } else {
                after.append(clip)
            }
        }
        before.sort { $0.timelineStart < $1.timelineStart }
        after.sort { $0.timelineStart < $1.timelineStart }

        var cursor = pivot.timelineEnd
        for index in after.indices {
            after[index].timelineStart = cursor
            cursor = after[index].timelineEnd
        }
        tracks[trackIndex].clips = before + [pivot] + after
        project.tracks = tracks
    }

    func deleteSelectedClip() {
        guard let id = selectedClipID, let found = findClip(id: id) else { return }
        let clip = found.clip
        let trackKind = found.track.kind
        let trackIndex = found.trackIndex
        // Keep at least one video clip in the project.
        let videoClipCount = project.videoTracks.flatMap(\.clips).count
        if trackKind == .video, videoClipCount <= 1 { return }

        pushUndo()
        var tracks = project.tracks
        if let group = clip.linkedGroupID {
            for t in tracks.indices {
                tracks[t].clips.removeAll { $0.linkedGroupID == group }
            }
        } else if tracks.indices.contains(trackIndex) {
            tracks[trackIndex].clips.removeAll { $0.id == id }
        }
        project.tracks = tracks
        pruneInvalidTransitions()
        selectedClipID = project.allClips.first?.id
        selectedTransitionID = nil
        commitChange(rebuild: true)
        // Jump preview back onto remaining media if we were sitting on a gap.
        if let keep = selectedClipID, let kept = findClip(id: keep) {
            seek(to: kept.clip.timelineStart)
        }
    }

    /// Deletes zoom / callout / transition / clip according to the active tool / selection.
    func deleteSelection() {
        switch selectedTool {
        case .zoom:
            if selectedZoomID != nil {
                deleteSelectedZoom()
                return
            }
        case .text, .shapes, .blur:
            if selectedCalloutID != nil {
                deleteSelectedCallout()
                return
            }
        case .transitions:
            if selectedTransitionID != nil {
                deleteSelectedTransition()
                return
            }
        case .markers:
            break
        case .select, .speed, .volume, .titles, .captions:
            break
        }
        if selectedTransitionID != nil {
            deleteSelectedTransition()
            return
        }
        if selectedZoomID != nil {
            deleteSelectedZoom()
            return
        }
        if selectedCalloutID != nil {
            deleteSelectedCallout()
            return
        }
        deleteSelectedClip()
    }

    func selectZoom(_ id: ZoomKeyframe.ID) {
        selectedZoomID = id
        selectedCalloutID = nil
        selectedTransitionID = nil
        selectedTool = .zoom
    }

    func selectTransition(_ id: ClipTransition.ID) {
        selectedTransitionID = id
        selectedZoomID = nil
        selectedCalloutID = nil
        selectedClipID = nil
        selectedTool = .transitions
        if let t = project.transitions.first(where: { $0.id == id }) {
            selectedTrackID = t.trackID
        }
    }

    /// When opening the Zoom tool, ensure some region is selected if any exist.
    func ensureZoomSelection() {
        guard selectedTool == .zoom else { return }
        if let id = selectedZoomID, project.zoomKeyframes.contains(where: { $0.id == id }) {
            return
        }
        if let active = project.zoomKeyframes.first(where: {
            currentTime >= $0.start && currentTime <= $0.end
        }) {
            selectedZoomID = active.id
        } else {
            selectedZoomID = project.zoomKeyframes.first?.id
        }
    }

    /// Shorten clip from the left edge (in) or right edge (out). Linked audio follows.
    func trimClip(id: TimelineClip.ID, edge: TrimEdge, deltaSeconds: TimeInterval) {
        guard let found = findClip(id: id) else { return }
        pushUndo()
        applyToLinkedGroup(of: found.clip) { target, trackIndex, clipIndex in
            var clip = target
            switch edge {
            case .leading:
                let rate = max(clip.speed, TimelineClip.minSpeed)
                // deltaSeconds is timeline drag; convert to media time.
                let maxIn = clip.sourceOut - 0.05
                let newIn = min(max(clip.sourceIn + deltaSeconds * rate, 0), maxIn)
                let appliedSource = newIn - clip.sourceIn
                clip.sourceIn = newIn
                clip.timelineStart += appliedSource / rate
            case .trailing:
                let rate = max(clip.speed, TimelineClip.minSpeed)
                let minOut = clip.sourceIn + 0.05
                clip.sourceOut = max(clip.sourceOut + deltaSeconds * rate, minOut)
            }
            project.tracks[trackIndex].clips[clipIndex] = clip
        }
        // Expanding a clip must not cover neighbors on the same track.
        if let updated = findClip(id: id) {
            resolveTrackOverlaps(trackIndex: updated.trackIndex, priorityID: id)
            if let group = updated.clip.linkedGroupID {
                resolveLinkedTrackOverlaps(groupID: group, primaryID: id)
            }
        }
        selectedClipID = id
        commitChange(rebuild: true)
    }

    enum TrimEdge {
        case leading
        case trailing
    }

    func moveClip(id: TimelineClip.ID, toTimelineStart dropTime: TimeInterval) {
        relocateClip(id: id, toTrackID: nil, timelineStart: dropTime)
    }

    func nudgeClip(id: TimelineClip.ID, by steps: Int) {
        guard steps != 0, let found = findClip(id: id) else { return }
        var ordered = found.track.clips.sorted { $0.timelineStart < $1.timelineStart }
        guard let fromIndex = ordered.firstIndex(where: { $0.id == id }) else { return }
        let toIndex = min(max(fromIndex + steps, 0), ordered.count - 1)
        guard toIndex != fromIndex else { return }

        pushUndo()
        let a = ordered[fromIndex]
        let b = ordered[toIndex]
        // Place A where B was; B is displaced after A (no stacking).
        let drop = b.timelineStart
        applyTimelineStart(a.id, start: drop)
        applyTimelineStart(b.id, start: drop + a.duration)
        if let group = a.linkedGroupID {
            syncLinkedTimelineStarts(groupID: group, primaryID: a.id)
        }
        resolveTrackOverlaps(trackIndex: found.trackIndex, priorityID: a.id)
        if let group = a.linkedGroupID {
            resolveLinkedTrackOverlaps(groupID: group, primaryID: a.id)
        }
        selectedClipID = id
        commitChange(rebuild: true)
    }

    func moveClipToTrack(clipID: TimelineClip.ID, trackID: TimelineTrack.ID) {
        relocateClip(id: clipID, toTrackID: trackID, timelineStart: nil)
    }

    /// Moves a clip in time and/or to another track of the same kind (video↔video, audio↔audio).
    func relocateClip(id: TimelineClip.ID, toTrackID: TimelineTrack.ID?, timelineStart: TimeInterval?) {
        guard let found = findClip(id: id) else { return }
        let destTrackID = toTrackID ?? found.track.id
        guard let destIndex = project.tracks.firstIndex(where: { $0.id == destTrackID }) else { return }
        guard project.tracks[destIndex].kind == found.track.kind else {
            lastError = L10n.t(
                "Clips can only move between tracks of the same type (video or audio).",
                es: "Los clips solo se pueden mover entre pistas del mismo tipo (vídeo o audio)."
            )
            return
        }

        let proposedStart = max(0, timelineStart ?? found.clip.timelineStart)
        let newStart = snappedTimelineStart(
            movingID: id,
            duration: found.clip.duration,
            proposedStart: proposedStart,
            trackIndex: destIndex
        )
        let changingTrack = destIndex != found.trackIndex
        let changingTime = abs(newStart - found.clip.timelineStart) > 0.001
        guard changingTrack || changingTime else { return }

        pushUndo()

        if changingTrack {
            // Moving across tracks: only this clip (unlink so audio/video lanes stay independent).
            var clip = found.clip
            clip.linkedGroupID = nil
            clip.timelineStart = newStart
            project.tracks[found.trackIndex].clips.removeAll { $0.id == id }
            project.tracks[destIndex].clips.append(clip)
        } else if let group = found.clip.linkedGroupID, found.track.kind == .video {
            // Horizontal move on video keeps linked audio in sync.
            let delta = newStart - found.clip.timelineStart
            applyToLinkedGroup(of: found.clip) { target, trackIndex, clipIndex in
                var clip = target
                clip.timelineStart = max(0, clip.timelineStart + delta)
                project.tracks[trackIndex].clips[clipIndex] = clip
            }
        } else {
            project.tracks[found.trackIndex].clips[found.clipIndex].timelineStart = newStart
        }

        // Winner keeps the drop position; any overlapping clips on that track are pushed away.
        resolveTrackOverlaps(trackIndex: destIndex, priorityID: id)
        if let group = findClip(id: id)?.clip.linkedGroupID {
            resolveLinkedTrackOverlaps(groupID: group, primaryID: id)
        }

        selectedTrackID = destTrackID
        selectedClipID = id
        pruneInvalidTransitions()
        lastError = nil
        commitChange(rebuild: true)
    }

    /// Snaps a proposed start so the clip butts against a nearby neighbor (or 0) when magnet is on.
    private func snappedTimelineStart(
        movingID: TimelineClip.ID,
        duration: TimeInterval,
        proposedStart: TimeInterval,
        trackIndex: Int
    ) -> TimeInterval {
        let start = max(0, proposedStart)
        guard magnetSnapEnabled, project.tracks.indices.contains(trackIndex) else { return start }

        let threshold = magnetSnapThreshold
        var best = start
        var bestDistance = Double.greatestFiniteMagnitude

        func consider(_ candidate: TimeInterval) {
            let clamped = max(0, candidate)
            let distance = abs(clamped - start)
            if distance <= threshold, distance < bestDistance {
                bestDistance = distance
                best = clamped
            }
        }

        consider(0)
        for clip in project.tracks[trackIndex].clips where clip.id != movingID {
            // Join after the other clip (no gap).
            consider(clip.timelineEnd)
            // Join before the other clip (end touches its start).
            consider(clip.timelineStart - duration)
        }
        return best
    }

    /// Append without overlapping exclusive access on `project.tracks` (@Observable).
    private func appendClip(_ clip: TimelineClip, toTrackIndex trackIndex: Int) {
        var tracks = project.tracks
        guard tracks.indices.contains(trackIndex) else { return }
        tracks[trackIndex].clips.append(clip)
        project.tracks = tracks
    }

    /// Keeps `priorityID` fixed; moves any overlapping clips on the same track to free space (after the winner, cascading).
    private func resolveTrackOverlaps(trackIndex: Int, priorityID: TimelineClip.ID) {
        var tracks = project.tracks
        guard tracks.indices.contains(trackIndex),
              let priority = tracks[trackIndex].clips.first(where: { $0.id == priorityID })
        else { return }

        let pStart = priority.timelineStart
        let pEnd = priority.timelineEnd
        var before: [TimelineClip] = []
        var after: [TimelineClip] = []

        for clip in tracks[trackIndex].clips where clip.id != priorityID {
            // Fully before the priority clip and not overlapping.
            if clip.timelineEnd <= pStart + 0.0001 {
                before.append(clip)
            } else {
                // Overlaps or sits after → will be packed after the priority clip if needed.
                after.append(clip)
            }
        }

        before.sort { $0.timelineStart < $1.timelineStart }
        after.sort { $0.timelineStart < $1.timelineStart }

        // Pack clips that stay before the priority, without invading it.
        var cursor: TimeInterval = 0
        for index in before.indices {
            if before[index].timelineStart < cursor {
                before[index].timelineStart = cursor
            }
            if before[index].timelineEnd > pStart {
                before[index].timelineStart = max(0, pStart - before[index].duration)
            }
            cursor = before[index].timelineEnd
        }
        // Second pass right-to-left so the block still ends at/before pStart.
        for index in before.indices.reversed() {
            if before[index].timelineEnd > pStart {
                before[index].timelineStart = max(0, pStart - before[index].duration)
            }
            if index > 0, before[index].timelineStart < before[index - 1].timelineEnd {
                before[index - 1].timelineStart = max(0, before[index].timelineStart - before[index - 1].duration)
            }
        }

        // Pack overlapping / later clips after the priority (displaced clips move here).
        cursor = pEnd
        for index in after.indices {
            if after[index].timelineStart < cursor {
                after[index].timelineStart = cursor
            }
            cursor = after[index].timelineEnd
        }

        tracks[trackIndex].clips = before + [priority] + after
        project.tracks = tracks
    }

    private func resolveLinkedTrackOverlaps(groupID: UUID, primaryID: TimelineClip.ID) {
        guard let primary = findClip(id: primaryID)?.clip else { return }
        var tracks = project.tracks
        var priorities: [(trackIndex: Int, clipID: UUID)] = []
        for trackIndex in tracks.indices {
            guard let idx = tracks[trackIndex].clips.firstIndex(where: { $0.linkedGroupID == groupID }) else {
                continue
            }
            if tracks[trackIndex].clips[idx].id != primaryID {
                tracks[trackIndex].clips[idx].timelineStart = primary.timelineStart
                tracks[trackIndex].clips[idx].sourceIn = primary.sourceIn
                tracks[trackIndex].clips[idx].sourceOut = primary.sourceOut
                tracks[trackIndex].clips[idx].speed = primary.speed
            }
            priorities.append((trackIndex, tracks[trackIndex].clips[idx].id))
        }
        project.tracks = tracks
        for item in priorities {
            resolveTrackOverlaps(trackIndex: item.trackIndex, priorityID: item.clipID)
        }
    }

    // MARK: - Transitions

    /// Adds a transition at the clip cut nearest the playhead.
    @discardableResult
    func addTransitionAtPlayhead(kind: TransitionKind, duration: TimeInterval = 0.75) -> Bool {
        guard let junction = nearestClipJunction(near: currentTime) else {
            lastError = L10n.t(
                "Place the playhead near a cut between two video clips.",
                es: "Coloca el playhead cerca del corte entre dos clips de vídeo."
            )
            return false
        }
        pushUndo()
        let maxDuration = maxTransitionDuration(outgoing: junction.outgoing, incoming: junction.incoming)
        let clamped = min(max(duration, 0.1), maxDuration)
        project.transitions.removeAll {
            $0.outgoingClipID == junction.outgoing.id && $0.incomingClipID == junction.incoming.id
        }
        let transition = ClipTransition(
            trackID: junction.trackID,
            outgoingClipID: junction.outgoing.id,
            incomingClipID: junction.incoming.id,
            kind: kind,
            duration: clamped
        )
        project.transitions.append(transition)
        selectedTransitionID = transition.id
        selectedZoomID = nil
        selectedCalloutID = nil
        selectedClipID = nil
        selectedTrackID = junction.trackID
        selectedTool = .transitions
        lastError = nil
        commitChange(rebuild: true)
        return true
    }

    func updateSelectedTransition(_ update: (inout ClipTransition) -> Void) {
        guard let id = selectedTransitionID,
              let index = project.transitions.firstIndex(where: { $0.id == id }) else { return }
        pushUndo()
        update(&project.transitions[index])
        if let out = findClip(id: project.transitions[index].outgoingClipID)?.clip,
           let inn = findClip(id: project.transitions[index].incomingClipID)?.clip {
            let maxDuration = maxTransitionDuration(outgoing: out, incoming: inn)
            project.transitions[index].duration = min(max(project.transitions[index].duration, 0.1), maxDuration)
        } else {
            project.transitions[index].duration = max(project.transitions[index].duration, 0.1)
        }
        commitChange(rebuild: true)
    }

    func deleteSelectedTransition() {
        guard let id = selectedTransitionID else { return }
        deleteTransition(id: id)
    }

    func deleteTransition(id: ClipTransition.ID) {
        guard project.transitions.contains(where: { $0.id == id }) else { return }
        pushUndo()
        project.transitions.removeAll { $0.id == id }
        if selectedTransitionID == id {
            selectedTransitionID = project.transitions.first?.id
        }
        commitChange(rebuild: true)
    }

    /// Max transition duration for a clip pair (half the shorter clip, capped).
    func maxTransitionDuration(outgoing: TimelineClip, incoming: TimelineClip) -> TimeInterval {
        min(min(outgoing.duration, incoming.duration) * 0.5, 2.0)
    }

    private struct ClipJunction {
        var trackID: UUID
        var outgoing: TimelineClip
        var incoming: TimelineClip
        var cutTime: TimeInterval
    }

    private func nearestClipJunction(near time: TimeInterval) -> ClipJunction? {
        var best: ClipJunction?
        var bestDist = Double.infinity
        for track in project.videoTracks {
            let clips = track.clips.sorted { $0.timelineStart < $1.timelineStart }
            guard clips.count >= 2 else { continue }
            for index in 0..<(clips.count - 1) {
                let outgoing = clips[index]
                let incoming = clips[index + 1]
                let gap = incoming.timelineStart - outgoing.timelineEnd
                // Contiguous or small gap only.
                guard gap >= -0.05, gap <= 0.25 else { continue }
                let cut = outgoing.timelineEnd
                let dist = abs(time - cut)
                if dist < bestDist {
                    bestDist = dist
                    best = ClipJunction(
                        trackID: track.id,
                        outgoing: outgoing,
                        incoming: incoming,
                        cutTime: cut
                    )
                }
            }
        }
        guard let best, bestDist <= 1.5 else { return nil }
        return best
    }

    private func pruneInvalidTransitions() {
        let tracks = project.tracks
        func clip(id: UUID) -> (track: TimelineTrack, clip: TimelineClip)? {
            for track in tracks {
                if let clip = track.clips.first(where: { $0.id == id }) {
                    return (track, clip)
                }
            }
            return nil
        }

        var transitions = project.transitions
        transitions.removeAll { transition in
            guard let out = clip(id: transition.outgoingClipID),
                  let inn = clip(id: transition.incomingClipID),
                  out.track.id == inn.track.id,
                  out.track.kind == .video
            else { return true }
            let gap = inn.clip.timelineStart - out.clip.timelineEnd
            return gap < -0.05 || gap > 0.25
        }
        for index in transitions.indices {
            if let out = clip(id: transitions[index].outgoingClipID) {
                transitions[index].trackID = out.track.id
            }
        }
        project.transitions = transitions
        if let id = selectedTransitionID, !transitions.contains(where: { $0.id == id }) {
            selectedTransitionID = nil
        }
    }

    // MARK: - Zoom / callouts

    /// Adds a single zoom arrow at the playhead. Work each effect separately.
    /// Scale starts at 1× for zoom-in — set amount/focus in the preview.
    func addZoomAtPlayhead(role: ZoomArrowRole = .zoomIn, scale: Double? = nil) {
        pushUndo()
        let trackID = makeNewOverlayVideoTrack(named: L10n.t("Zoom", es: "Zoom"))
        let source = CompositionBuilder.zoomSourceState(at: currentTime, keyframes: project.zoomKeyframes)
        let targetScale: Double
        switch role {
        case .zoomIn: targetScale = max(scale ?? 1.0, 1.0)
        case .zoomOut: targetScale = 1.0
        }
        let id = insertZoomArrow(
            trackID: trackID,
            at: currentTime,
            scale: targetScale,
            anchorX: source.anchorX,
            anchorY: source.anchorY,
            role: role
        )
        selectedZoomID = id
        selectedCalloutID = nil
        selectedTrackID = trackID
        commitChange(rebuild: true)
    }

    /// Inserts one Camtasia-style zoom arrow. Returns its id.
    @discardableResult
    private func insertZoomArrow(
        trackID: UUID,
        at time: TimeInterval,
        scale: Double,
        anchorX: Double,
        anchorY: Double,
        role: ZoomArrowRole
    ) -> UUID {
        let duration: TimeInterval = 1.0
        let zoom = ZoomKeyframe(
            id: UUID(),
            trackID: trackID,
            start: time,
            end: time + duration,
            scale: max(scale, 1.0),
            anchorX: anchorX,
            anchorY: anchorY,
            easing: .easeInOut,
            role: role
        )
        project.zoomKeyframes.append(zoom)
        project.zoomKeyframes.sort { $0.start < $1.start }
        return zoom.id
    }

    /// Scale/anchor the selected zoom animates from (previous held level).
    func sourceStateForSelectedZoom() -> (scale: Double, anchorX: Double, anchorY: Double)? {
        guard let id = selectedZoomID,
              let zoom = project.zoomKeyframes.first(where: { $0.id == id }) else { return nil }
        return CompositionBuilder.zoomSourceState(for: zoom, keyframes: project.zoomKeyframes)
    }

    func updateSelectedZoom(_ update: (inout ZoomKeyframe) -> Void) {
        guard let id = selectedZoomID, let index = project.zoomKeyframes.firstIndex(where: { $0.id == id }) else { return }
        pushUndo()
        update(&project.zoomKeyframes[index])
        if project.zoomKeyframes[index].end < project.zoomKeyframes[index].start + 0.15 {
            project.zoomKeyframes[index].end = project.zoomKeyframes[index].start + 0.15
        }
        project.zoomKeyframes.sort { $0.start < $1.start }
        commitChange(rebuild: true)
    }

    /// Prepares a zoom arrow for preview editing (scale + focus). No default zoom amount.
    @discardableResult
    func beginZoomPanInteraction() -> (anchorX: Double, anchorY: Double, scale: Double)? {
        pushUndo()
        let held = CompositionBuilder.zoomSourceState(at: currentTime, keyframes: project.zoomKeyframes)

        if let index = project.zoomKeyframes.firstIndex(where: {
            currentTime >= $0.start && currentTime <= $0.end
        }) {
            selectedZoomID = project.zoomKeyframes[index].id
            scheduleAutosave()
            let z = project.zoomKeyframes[index]
            return (z.anchorX, z.anchorY, z.scale)
        }

        // Holding after a zoom-in: edit that arrow's focus/scale.
        if let index = project.zoomKeyframes.lastIndex(where: {
            $0.end <= currentTime && $0.role == .zoomIn
        }) {
            selectedZoomID = project.zoomKeyframes[index].id
            scheduleAutosave()
            let z = project.zoomKeyframes[index]
            return (z.anchorX, z.anchorY, z.scale)
        }

        // No zoom yet — create a single empty zoom-in arrow at 1×.
        let trackID = makeNewOverlayVideoTrack(named: L10n.t("Zoom", es: "Zoom"))
        let zoomID = insertZoomArrow(
            trackID: trackID,
            at: currentTime,
            scale: 1.0,
            anchorX: held.anchorX,
            anchorY: held.anchorY,
            role: .zoomIn
        )
        selectedZoomID = zoomID
        selectedTrackID = trackID
        scheduleAutosave()
        if let z = project.zoomKeyframes.first(where: { $0.id == zoomID }) {
            return (z.anchorX, z.anchorY, z.scale)
        }
        return (held.anchorX, held.anchorY, 1.0)
    }

    func updateZoomPanAnchors(anchorX: Double, anchorY: Double) {
        guard let id = selectedZoomID, let index = project.zoomKeyframes.firstIndex(where: { $0.id == id }) else { return }
        project.zoomKeyframes[index].anchorX = min(max(anchorX, 0), 1)
        project.zoomKeyframes[index].anchorY = min(max(anchorY, 0), 1)
        scheduleAutosave()
    }

    func updateZoomPanScale(_ scale: Double) {
        guard let id = selectedZoomID, let index = project.zoomKeyframes.firstIndex(where: { $0.id == id }) else { return }
        // Zoom-out arrows stay at 100%; only zoom-in amount is editable in preview.
        guard project.zoomKeyframes[index].role == .zoomIn else { return }
        project.zoomKeyframes[index].scale = min(max(scale, 1), 4)
        scheduleAutosave()
    }

    func endZoomPanInteraction() {
        commitChange(rebuild: true)
    }

    func beginZoomTimingEdit() {
        pushUndo()
    }

    func setZoomTiming(id: ZoomKeyframe.ID, start: TimeInterval, end: TimeInterval) {
        relocateZoom(id: id, toTrackID: nil, start: start, end: end)
    }

    func relocateZoom(id: ZoomKeyframe.ID, toTrackID: UUID?, start: TimeInterval, end: TimeInterval) {
        guard let index = project.zoomKeyframes.firstIndex(where: { $0.id == id }) else { return }
        let minDuration: TimeInterval = 0.15
        var s = max(0, start)
        var e = max(s + minDuration, end)
        let maxEnd = max(duration + 30, e)
        e = min(e, maxEnd)
        if e - s < minDuration {
            e = s + minDuration
        }
        project.zoomKeyframes[index].start = s
        project.zoomKeyframes[index].end = e
        if let toTrackID,
           project.tracks.contains(where: { $0.id == toTrackID && $0.kind == .video }) {
            project.zoomKeyframes[index].trackID = toTrackID
            selectedTrackID = toTrackID
        }
        project.zoomKeyframes.sort { $0.start < $1.start }
    }

    func endZoomTimingEdit() {
        commitChange(rebuild: true)
    }

    func deleteSelectedZoom() {
        guard let id = selectedZoomID else { return }
        deleteZoom(id: id)
    }

    func deleteZoom(id: ZoomKeyframe.ID) {
        guard project.zoomKeyframes.contains(where: { $0.id == id }) else { return }
        pushUndo()
        project.zoomKeyframes.removeAll { $0.id == id }
        if selectedZoomID == id {
            selectedZoomID = project.zoomKeyframes.first?.id
        }
        commitChange(rebuild: true)
    }

    func addCallout(_ kind: CalloutKind) {
        pushUndo()
        let trackID = makeNewOverlayVideoTrack(named: overlayTrackName(for: kind))
        let callout = Callout.make(kind: kind, at: currentTime, trackID: trackID)
        project.callouts.append(callout)
        selectedCalloutID = callout.id
        selectedZoomID = nil
        selectedTransitionID = nil
        selectedTrackID = trackID
        switch kind {
        case .text:
            selectedTool = .text
        case .blur:
            selectedTool = .blur
        case .rectangle, .rounded, .circle, .arrow, .speechBubble:
            selectedTool = .shapes
            pendingCalloutKind = kind
        }
        commitChange(rebuild: kind == .blur)
    }

    func relocateCallout(id: Callout.ID, toTrackID: UUID?, start: TimeInterval, end: TimeInterval) {
        guard let index = project.callouts.firstIndex(where: { $0.id == id }) else { return }
        let minDuration: TimeInterval = 0.15
        var s = max(0, start)
        var e = max(s + minDuration, end)
        let maxEnd = max(duration + 30, e)
        e = min(e, maxEnd)
        if e - s < minDuration {
            e = s + minDuration
        }
        project.callouts[index].start = s
        project.callouts[index].end = e
        if let toTrackID,
           project.tracks.contains(where: { $0.id == toTrackID && $0.kind == .video }) {
            project.callouts[index].trackID = toTrackID
            selectedTrackID = toTrackID
        }
    }

    func updateSelectedCallout(_ update: (inout Callout) -> Void) {
        guard let id = selectedCalloutID, let index = project.callouts.firstIndex(where: { $0.id == id }) else { return }
        pushUndo()
        update(&project.callouts[index])
        // Privacy blur is baked in the CI compositor — rebuild so radius/timing update live.
        let needsRebuild = project.callouts[index].kind == .blur
        commitChange(rebuild: needsRebuild)
    }

    func beginCalloutTransform() {
        guard !calloutTransformUndoPushed else { return }
        pushUndo()
        calloutTransformUndoPushed = true
    }

    func setCalloutGeometry(id: Callout.ID, x: Double, y: Double, width: Double, height: Double) {
        guard let index = project.callouts.firstIndex(where: { $0.id == id }) else { return }
        let clamped = Self.clampedCalloutGeometry(
            x: x, y: y, width: width, height: height,
            kind: project.callouts[index].kind
        )
        project.callouts[index].x = clamped.x
        project.callouts[index].y = clamped.y
        project.callouts[index].width = clamped.width
        project.callouts[index].height = clamped.height
    }

    /// Pure clamp (no dependency on previous frame) so drag/resize stays stable.
    static func clampedCalloutGeometry(
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        kind: CalloutKind
    ) -> (x: Double, y: Double, width: Double, height: Double) {
        let minSize = 0.04
        var w = width
        var h = height
        var nx = x
        var ny = y

        if w < minSize {
            nx = x + w - minSize
            w = minSize
        }
        if h < minSize {
            ny = y + h - minSize
            h = minSize
        }

        if kind == .circle {
            let side = max(w, h)
            w = side
            h = side
        }

        w = min(max(w, minSize), 1)
        h = min(max(h, minSize), 1)
        nx = min(max(nx, 0), 1 - w)
        ny = min(max(ny, 0), 1 - h)
        return (nx, ny, w, h)
    }

    func endCalloutTransform() {
        calloutTransformUndoPushed = false
        let needsRebuild = selectedCalloutID.flatMap { id in
            project.callouts.first(where: { $0.id == id })?.kind == .blur
        } ?? false
        commitChange(rebuild: needsRebuild)
    }

    func beginCalloutTimingEdit() {
        beginCalloutTransform()
    }

    func setCalloutTiming(id: Callout.ID, start: TimeInterval, end: TimeInterval) {
        relocateCallout(id: id, toTrackID: nil, start: start, end: end)
    }

    func endCalloutTimingEdit() {
        endCalloutTransform()
    }

    func deleteSelectedCallout() {
        guard let id = selectedCalloutID else { return }
        pushUndo()
        project.callouts.removeAll { $0.id == id }
        selectedCalloutID = nil
        commitChange(rebuild: false)
    }

    func updateCursorEffect(_ update: (inout CursorEffectSettings) -> Void) {
        pushUndo()
        update(&project.cursorEffect)
        commitChange(rebuild: false)
    }

    // MARK: - Undo / save / export

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(project)
        applySnapshot(previous)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(project)
        applySnapshot(next)
    }

    func saveNow() {
        project.modifiedAt = Date()
        try? ProjectStore.save(project, to: projectURL)
    }

    func updateExportSettings(_ update: (inout ExportSettings) -> Void) {
        pushUndo()
        update(&project.exportSettings)
        commitChange(rebuild: false)
    }

    func export(to folder: URL) async {
        guard !isExporting else { return }
        isExporting = true
        exportProgress = 0
        lastError = nil
        pause()
        saveNow()
        // Detach the player so export and preview do not fight over the same composition.
        let resumeTime = currentTime
        player.replaceCurrentItem(with: nil)
        defer {
            isExporting = false
            rebuildPlayer()
            seek(to: resumeTime)
        }
        do {
            let url = try ExportService.exportURL(for: project, folder: folder)
            lastExportURL = try await ExportService.export(
                project: project,
                cursorEvents: cursorEvents,
                to: url
            ) { [weak self] value in
                Task { @MainActor in self?.exportProgress = value }
            }
            exportProgress = 1
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Helpers (internal for EditorSessionModel+Tutorial)

    struct ClipLocation {
        var trackIndex: Int
        var clipIndex: Int
        var track: TimelineTrack
        var clip: TimelineClip
    }

    func findClip(id: TimelineClip.ID) -> ClipLocation? {
        // Snapshot avoids exclusivity conflicts with @Observable nested mutations.
        let tracks = project.tracks
        for (t, track) in tracks.enumerated() {
            if let c = track.clips.firstIndex(where: { $0.id == id }) {
                return ClipLocation(trackIndex: t, clipIndex: c, track: track, clip: track.clips[c])
            }
        }
        return nil
    }

    private func findClip(matching predicate: (TimelineClip) -> Bool) -> ClipLocation? {
        let tracks = project.tracks
        for (t, track) in tracks.enumerated() {
            if let c = track.clips.firstIndex(where: predicate) {
                return ClipLocation(trackIndex: t, clipIndex: c, track: track, clip: track.clips[c])
            }
        }
        return nil
    }

    func clipAtPlayhead() -> ClipLocation? {
        // Prefer selected track, then any video track.
        let candidates: [TimelineTrack]
        if let selectedTrackID, let track = project.tracks.first(where: { $0.id == selectedTrackID }) {
            candidates = [track] + project.tracks.filter { $0.id != track.id }
        } else {
            candidates = project.tracks
        }
        for track in candidates {
            if let clip = track.clips.first(where: { currentTime >= $0.timelineStart && currentTime < $0.timelineEnd }) {
                return findClip(id: clip.id)
            }
        }
        return nil
    }

    private func applyToLinkedGroup(of clip: TimelineClip, _ body: (TimelineClip, Int, Int) -> Void) {
        let tracks = project.tracks
        var locations: [(clip: TimelineClip, trackIndex: Int, clipIndex: Int)] = []
        if let group = clip.linkedGroupID {
            for t in tracks.indices {
                for c in tracks[t].clips.indices where tracks[t].clips[c].linkedGroupID == group {
                    locations.append((tracks[t].clips[c], t, c))
                }
            }
        } else if let found = findClip(id: clip.id) {
            locations.append((found.clip, found.trackIndex, found.clipIndex))
        }
        for location in locations {
            body(location.clip, location.trackIndex, location.clipIndex)
        }
    }

    private func applyTimelineStart(_ id: TimelineClip.ID, start: TimeInterval) {
        guard let found = findClip(id: id) else { return }
        var tracks = project.tracks
        guard tracks.indices.contains(found.trackIndex),
              tracks[found.trackIndex].clips.indices.contains(found.clipIndex)
        else { return }
        tracks[found.trackIndex].clips[found.clipIndex].timelineStart = start
        project.tracks = tracks
    }

    private func syncLinkedTimelineStarts(groupID: UUID, primaryID: TimelineClip.ID) {
        guard let primary = findClip(id: primaryID)?.clip else { return }
        var tracks = project.tracks
        for t in tracks.indices {
            for c in tracks[t].clips.indices where tracks[t].clips[c].linkedGroupID == groupID {
                tracks[t].clips[c].timelineStart = primary.timelineStart
                tracks[t].clips[c].sourceIn = primary.sourceIn
                tracks[t].clips[c].sourceOut = primary.sourceOut
                tracks[t].clips[c].speed = primary.speed
            }
        }
        project.tracks = tracks
    }

    private func installObservers() {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self else { return }
            Task { @MainActor in
                guard self.isPlaying else { return }
                self.currentTime = time.seconds
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            Task { @MainActor in
                guard (note.object as? AVPlayerItem) === self.player.currentItem else { return }
                self.isPlaying = false
                self.currentTime = self.duration
            }
        }
    }

    func pushUndo() {
        guard !isApplyingSnapshot else { return }
        undoStack.append(project)
        if undoStack.count > 50 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    private func applySnapshot(_ snapshot: EditorProject) {
        isApplyingSnapshot = true
        project = snapshot
        isApplyingSnapshot = false
        rebuildPlayer()
        scheduleAutosave()
    }

    func commitChange(rebuild: Bool) {
        project.modifiedAt = Date()
        if rebuild {
            let t = currentTime
            rebuildPlayer()
            seek(to: t)
        }
        scheduleAutosave()
    }

    private func scheduleAutosave() {
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, !Task.isCancelled else { return }
            self.saveNow()
        }
    }

    private static func isMostlyBlack(_ image: CGImage) -> Bool {
        guard let data = image.dataProvider?.data,
              let ptr = CFDataGetBytePtr(data)
        else { return true }
        let bpp = max(image.bitsPerPixel / 8, 1)
        let row = image.bytesPerRow
        var sum = 0.0
        var count = 0.0
        let stepY = max(image.height / 16, 1)
        let stepX = max(image.width / 16, 1)
        for y in stride(from: 0, to: image.height, by: stepY) {
            for x in stride(from: 0, to: image.width, by: stepX) {
                let i = y * row + x * bpp
                sum += Double(ptr[i]) + Double(ptr[min(i + 1, row * image.height - 1)]) + Double(ptr[min(i + 2, row * image.height - 1)])
                count += 3
            }
        }
        return (sum / max(count, 1)) < 8
    }

    private func rebuildPlayer() {
        do {
            let built = try CompositionBuilder.build(
                project: project,
                cursorEvents: cursorEvents,
                applyZoomInComposition: false,
                includeOverlayLayers: false
            )
            let videoTracks = built.composition.tracks(withMediaType: .video)
            let hasVideoSegments = videoTracks.contains { !$0.segments.isEmpty }
            if !hasVideoSegments {
                lastError = L10n.t(
                    "Preview has no readable video. Re-import media into the project.",
                    es: "El preview no tiene vídeo legible. Vuelve a importar los medios al proyecto."
                )
            }

            let item = AVPlayerItem(asset: built.composition)
            if let videoComposition = built.videoComposition {
                item.videoComposition = videoComposition
                item.seekingWaitsForVideoCompositionRendering = true
            }
            item.audioMix = built.audioMix
            player.replaceCurrentItem(with: item)

            // Prefer a time that actually has video content.
            let seekTime = max(0, min(currentTime, max(built.duration.seconds - 0.05, 0)))
            player.seek(
                to: CMTime(seconds: seekTime, preferredTimescale: 60_000),
                toleranceBefore: .zero,
                toleranceAfter: .zero
            )

            // Surface composition/render failures that otherwise look like a blank preview.
            let compositionForProbe = built.composition
            let videoCompositionForProbe = built.videoComposition
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard let self, self.player.currentItem === item else { return }
                if let error = item.error {
                    self.lastError = error.localizedDescription
                    return
                }
                if item.status == .failed {
                    self.lastError = L10n.t(
                        "Preview failed to load the composition.",
                        es: "El preview no pudo cargar la composición."
                    )
                    return
                }
                // Probe a decoded frame so a silent -12135/black composition is visible as an error.
                if let videoCompositionForProbe, !self.project.transitions.isEmpty {
                    let generator = AVAssetImageGenerator(asset: compositionForProbe)
                    generator.videoComposition = videoCompositionForProbe
                    generator.appliesPreferredTrackTransform = false
                    let probeTime = CMTime(seconds: max(seekTime, 0.05), preferredTimescale: 60_000)
                    do {
                        let cg = try generator.copyCGImage(at: probeTime, actualTime: nil)
                        if Self.isMostlyBlack(cg) {
                            self.lastError = L10n.t(
                                "Preview composition rendered black. Try removing and re-adding the transition.",
                                es: "La composición del preview salió negra. Quita y vuelve a añadir la transición."
                            )
                        }
                    } catch {
                        self.lastError = error.localizedDescription
                    }
                }
            }
        } catch {
            lastError = error.localizedDescription
        }
    }
}
