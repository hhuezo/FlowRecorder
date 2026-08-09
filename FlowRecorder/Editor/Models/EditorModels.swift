import CoreGraphics
import Foundation

// MARK: - Project

struct EditorProject: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var createdAt: Date
    var modifiedAt: Date
    var mediaPath: String
    var cursorLogPath: String?
    var renderSize: EditorSize
    var frameRate: Double
    var tracks: [TimelineTrack]
    /// When false, audio follows video clips on a single visible timeline (no separate audio lanes).
    var audioSeparated: Bool
    /// How many audio streams exist in the source media (system / mic…).
    var mediaAudioStreamCount: Int
    /// Volumes used while audio is attached to video (index = stream).
    var attachedAudioVolumes: [Double]
    var attachedAudioMuted: [Bool]
    var zoomKeyframes: [ZoomKeyframe]
    var callouts: [Callout]
    var transitions: [ClipTransition]
    /// Imported / project media bin (videos & audios available to place on the timeline).
    var mediaLibrary: [MediaAsset]
    var cursorEffect: CursorEffectSettings
    var exportSettings: ExportSettings
    var markers: [TimelineMarker]
    var captions: [CaptionCue]
    var audioProcessing: AudioProcessingSettings
    /// When true, music-flagged audio clips duck under voice streams.
    var musicDucking: MusicDuckingSettings

    var mediaURL: URL { URL(fileURLWithPath: mediaPath) }
    var cursorLogURL: URL? { cursorLogPath.map { URL(fileURLWithPath: $0) } }

    var allClips: [TimelineClip] {
        tracks.flatMap(\.clips)
    }

    var videoTracks: [TimelineTrack] {
        tracks.filter { $0.kind == .video }
    }

    var audioTracks: [TimelineTrack] {
        tracks.filter { $0.kind == .audio }
    }

    /// Tracks shown in the timeline UI.
    var visibleTracks: [TimelineTrack] {
        audioSeparated ? tracks : videoTracks
    }

    var timelineDuration: TimeInterval {
        // While joined, duration comes from video (audio is derived from it).
        let source = audioSeparated ? allClips : videoTracks.flatMap(\.clips)
        return source.map(\.timelineEnd).max() ?? 0
    }

    static func make(from mediaURL: URL, duration: TimeInterval, size: CGSize, frameRate: Double, cursorLogURL: URL?, audioTrackCount: Int) -> EditorProject {
        let mediaDuration = max(duration, 0.01)
        let videoClip = TimelineClip(
            id: UUID(),
            mediaPath: mediaURL.path,
            sourceIn: 0,
            sourceOut: mediaDuration,
            timelineStart: 0,
            mediaTrackIndex: 0,
            linkedGroupID: UUID()
        )

        let tracks: [TimelineTrack] = [
            TimelineTrack(
                id: UUID(),
                kind: .video,
                name: L10n.t("Main", es: "Principal"),
                volume: 1,
                opacity: 1,
                isMuted: false,
                clips: [videoClip]
            )
        ]

        let streamCount = max(audioTrackCount, 0)
        let name = mediaURL.deletingPathExtension().lastPathComponent
        let primaryAsset = MediaAsset(
            id: UUID(),
            path: mediaURL.path,
            name: name,
            kind: .video,
            duration: mediaDuration,
            hasVideo: true,
            hasAudio: streamCount > 0,
            audioTrackCount: streamCount
        )
        return EditorProject(
            id: UUID(),
            name: name,
            createdAt: Date(),
            modifiedAt: Date(),
            mediaPath: mediaURL.path,
            cursorLogPath: cursorLogURL?.path,
            renderSize: EditorSize(width: size.width, height: size.height),
            frameRate: frameRate > 0 ? frameRate : 30,
            tracks: tracks,
            audioSeparated: false,
            mediaAudioStreamCount: streamCount,
            attachedAudioVolumes: Array(repeating: 1.0, count: max(streamCount, 1)),
            attachedAudioMuted: Array(repeating: false, count: max(streamCount, 1)),
            zoomKeyframes: [],
            callouts: [],
            transitions: [],
            mediaLibrary: [primaryAsset],
            cursorEffect: .default,
            exportSettings: .default,
            markers: [],
            captions: [],
            audioProcessing: .default,
            musicDucking: .default
        )
    }

    enum CodingKeys: String, CodingKey {
        case id, name, createdAt, modifiedAt, mediaPath, cursorLogPath
        case renderSize, frameRate, tracks, clips
        case audioSeparated, mediaAudioStreamCount, attachedAudioVolumes, attachedAudioMuted
        case zoomKeyframes, callouts, transitions, mediaLibrary, cursorEffect, exportSettings
        case markers, captions, audioProcessing, musicDucking
        case systemAudioVolume, microphoneVolume
    }

    init(
        id: UUID,
        name: String,
        createdAt: Date,
        modifiedAt: Date,
        mediaPath: String,
        cursorLogPath: String?,
        renderSize: EditorSize,
        frameRate: Double,
        tracks: [TimelineTrack],
        audioSeparated: Bool,
        mediaAudioStreamCount: Int,
        attachedAudioVolumes: [Double],
        attachedAudioMuted: [Bool],
        zoomKeyframes: [ZoomKeyframe],
        callouts: [Callout],
        transitions: [ClipTransition] = [],
        mediaLibrary: [MediaAsset] = [],
        cursorEffect: CursorEffectSettings,
        exportSettings: ExportSettings,
        markers: [TimelineMarker] = [],
        captions: [CaptionCue] = [],
        audioProcessing: AudioProcessingSettings = .default,
        musicDucking: MusicDuckingSettings = .default
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.mediaPath = mediaPath
        self.cursorLogPath = cursorLogPath
        self.renderSize = renderSize
        self.frameRate = frameRate
        self.tracks = tracks
        self.audioSeparated = audioSeparated
        self.mediaAudioStreamCount = mediaAudioStreamCount
        self.attachedAudioVolumes = attachedAudioVolumes
        self.attachedAudioMuted = attachedAudioMuted
        self.zoomKeyframes = zoomKeyframes
        self.callouts = callouts
        self.transitions = transitions
        self.mediaLibrary = mediaLibrary
        self.cursorEffect = cursorEffect
        self.exportSettings = exportSettings
        self.markers = markers
        self.captions = captions
        self.audioProcessing = audioProcessing
        self.musicDucking = musicDucking
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        modifiedAt = try c.decode(Date.self, forKey: .modifiedAt)
        mediaPath = try c.decode(String.self, forKey: .mediaPath)
        cursorLogPath = try c.decodeIfPresent(String.self, forKey: .cursorLogPath)
        renderSize = try c.decode(EditorSize.self, forKey: .renderSize)
        frameRate = try c.decode(Double.self, forKey: .frameRate)
        zoomKeyframes = try c.decodeIfPresent([ZoomKeyframe].self, forKey: .zoomKeyframes) ?? []
        callouts = try c.decodeIfPresent([Callout].self, forKey: .callouts) ?? []
        transitions = try c.decodeIfPresent([ClipTransition].self, forKey: .transitions) ?? []
        mediaLibrary = try c.decodeIfPresent([MediaAsset].self, forKey: .mediaLibrary) ?? []
        cursorEffect = try c.decodeIfPresent(CursorEffectSettings.self, forKey: .cursorEffect) ?? .default
        exportSettings = try c.decodeIfPresent(ExportSettings.self, forKey: .exportSettings) ?? .default
        markers = try c.decodeIfPresent([TimelineMarker].self, forKey: .markers) ?? []
        captions = try c.decodeIfPresent([CaptionCue].self, forKey: .captions) ?? []
        audioProcessing = try c.decodeIfPresent(AudioProcessingSettings.self, forKey: .audioProcessing) ?? .default
        musicDucking = try c.decodeIfPresent(MusicDuckingSettings.self, forKey: .musicDucking) ?? .default

        let sysVol = try c.decodeIfPresent(Double.self, forKey: .systemAudioVolume) ?? 1
        let micVol = try c.decodeIfPresent(Double.self, forKey: .microphoneVolume) ?? 1

        if let tracks = try c.decodeIfPresent([TimelineTrack].self, forKey: .tracks), !tracks.isEmpty {
            self.tracks = tracks
            // Default is joined (audio+video). Only stay separated if the flag was explicitly saved as true.
            audioSeparated = try c.decodeIfPresent(Bool.self, forKey: .audioSeparated) ?? false
            mediaAudioStreamCount = try c.decodeIfPresent(Int.self, forKey: .mediaAudioStreamCount)
                ?? max(tracks.filter { $0.kind == .audio }.count, 1)
        } else {
            let legacyClips = try c.decodeIfPresent([TimelineClip].self, forKey: .clips) ?? []
            var migrated = legacyClips
            let groupID = UUID()
            for i in migrated.indices {
                migrated[i].linkedGroupID = migrated[i].linkedGroupID ?? groupID
                migrated[i].mediaTrackIndex = 0
            }
            self.tracks = [
                TimelineTrack(
                    id: UUID(), kind: .video,
                    name: L10n.t("Main", es: "Principal"),
                    volume: 1, opacity: 1, isMuted: false,
                    clips: migrated
                )
            ]
            audioSeparated = false
            mediaAudioStreamCount = 2
        }

        attachedAudioVolumes = try c.decodeIfPresent([Double].self, forKey: .attachedAudioVolumes)
            ?? [min(max(sysVol, 0), 1.5), min(max(micVol, 0), 1.5)]
        attachedAudioMuted = try c.decodeIfPresent([Bool].self, forKey: .attachedAudioMuted)
            ?? Array(repeating: false, count: max(mediaAudioStreamCount, 1))
        while attachedAudioVolumes.count < max(mediaAudioStreamCount, 1) {
            attachedAudioVolumes.append(1)
        }
        while attachedAudioMuted.count < max(mediaAudioStreamCount, 1) {
            attachedAudioMuted.append(false)
        }

        if mediaLibrary.isEmpty {
            mediaLibrary = Self.seedMediaLibrary(
                primaryPath: mediaPath,
                clips: tracks.flatMap(\.clips),
                audioStreamCount: mediaAudioStreamCount
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(modifiedAt, forKey: .modifiedAt)
        try c.encode(mediaPath, forKey: .mediaPath)
        try c.encodeIfPresent(cursorLogPath, forKey: .cursorLogPath)
        try c.encode(renderSize, forKey: .renderSize)
        try c.encode(frameRate, forKey: .frameRate)
        try c.encode(tracks, forKey: .tracks)
        try c.encode(audioSeparated, forKey: .audioSeparated)
        try c.encode(mediaAudioStreamCount, forKey: .mediaAudioStreamCount)
        try c.encode(attachedAudioVolumes, forKey: .attachedAudioVolumes)
        try c.encode(attachedAudioMuted, forKey: .attachedAudioMuted)
        try c.encode(zoomKeyframes, forKey: .zoomKeyframes)
        try c.encode(callouts, forKey: .callouts)
        try c.encode(transitions, forKey: .transitions)
        try c.encode(mediaLibrary, forKey: .mediaLibrary)
        try c.encode(cursorEffect, forKey: .cursorEffect)
        try c.encode(exportSettings, forKey: .exportSettings)
        try c.encode(markers, forKey: .markers)
        try c.encode(captions, forKey: .captions)
        try c.encode(audioProcessing, forKey: .audioProcessing)
        try c.encode(musicDucking, forKey: .musicDucking)
    }

    private static func seedMediaLibrary(
        primaryPath: String,
        clips: [TimelineClip],
        audioStreamCount: Int
    ) -> [MediaAsset] {
        var seen = Set<String>()
        var assets: [MediaAsset] = []
        let paths = [primaryPath] + clips.map(\.mediaPath)
        for path in paths where seen.insert(path).inserted {
            let url = URL(fileURLWithPath: path)
            let name = url.deletingPathExtension().lastPathComponent
            let duration = clips.first(where: { $0.mediaPath == path }).map(\.duration) ?? 0
            let isPrimary = path == primaryPath
            assets.append(
                MediaAsset(
                    id: UUID(),
                    path: path,
                    name: name,
                    kind: isPrimary ? .video : .video,
                    duration: max(duration, 0.01),
                    hasVideo: true,
                    hasAudio: isPrimary ? audioStreamCount > 0 : false,
                    audioTrackCount: isPrimary ? audioStreamCount : 0
                )
            )
        }
        return assets
    }
}

// MARK: - Media library

enum MediaAssetKind: String, Codable, Sendable {
    case video
    case audio
    case image

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let raw = try c.decode(String.self)
        self = MediaAssetKind(rawValue: raw) ?? .video
    }
}

struct MediaAsset: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var path: String
    var name: String
    var kind: MediaAssetKind
    var duration: TimeInterval
    var hasVideo: Bool
    var hasAudio: Bool
    var audioTrackCount: Int
    /// Optional low-res proxy used for preview only.
    var proxyPath: String?

    var url: URL { URL(fileURLWithPath: path) }
    var proxyURL: URL? { proxyPath.map { URL(fileURLWithPath: $0) } }
    var previewURL: URL { proxyURL ?? url }

    var systemImage: String {
        switch kind {
        case .video: "film"
        case .audio: "waveform"
        case .image: "photo"
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, path, name, kind, duration, hasVideo, hasAudio, audioTrackCount, proxyPath
    }

    init(
        id: UUID,
        path: String,
        name: String,
        kind: MediaAssetKind,
        duration: TimeInterval,
        hasVideo: Bool,
        hasAudio: Bool,
        audioTrackCount: Int,
        proxyPath: String? = nil
    ) {
        self.id = id
        self.path = path
        self.name = name
        self.kind = kind
        self.duration = duration
        self.hasVideo = hasVideo
        self.hasAudio = hasAudio
        self.audioTrackCount = audioTrackCount
        self.proxyPath = proxyPath
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        path = try c.decode(String.self, forKey: .path)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(MediaAssetKind.self, forKey: .kind)
        duration = try c.decode(TimeInterval.self, forKey: .duration)
        hasVideo = try c.decode(Bool.self, forKey: .hasVideo)
        hasAudio = try c.decode(Bool.self, forKey: .hasAudio)
        audioTrackCount = try c.decode(Int.self, forKey: .audioTrackCount)
        proxyPath = try c.decodeIfPresent(String.self, forKey: .proxyPath)
    }
}

struct EditorSize: Codable, Equatable, Sendable {
    var width: Double
    var height: Double
    var cgSize: CGSize { CGSize(width: width, height: height) }
}

// MARK: - Tracks / clips

enum TrackKind: String, Codable, Sendable {
    case video
    case audio
}

struct TimelineTrack: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var kind: TrackKind
    var name: String
    /// Audio gain 0...1.5 (150%). Ignored for video.
    var volume: Double
    /// Video overlay opacity 0...1.
    var opacity: Double
    var isMuted: Bool
    var clips: [TimelineClip]
    /// Treat clips on this audio lane as background music (eligible for ducking).
    var isMusicTrack: Bool

    var effectiveVolume: Float {
        if isMuted { return 0 }
        return Float(min(max(volume, 0), 1.5))
    }

    var effectiveOpacity: Float {
        if isMuted && kind == .video { return 0 }
        return Float(min(max(opacity, 0), 1))
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, name, volume, opacity, isMuted, clips, isMusicTrack
    }

    init(
        id: UUID,
        kind: TrackKind,
        name: String,
        volume: Double,
        opacity: Double,
        isMuted: Bool,
        clips: [TimelineClip],
        isMusicTrack: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.volume = volume
        self.opacity = opacity
        self.isMuted = isMuted
        self.clips = clips
        self.isMusicTrack = isMusicTrack
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(TrackKind.self, forKey: .kind)
        name = try c.decode(String.self, forKey: .name)
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        isMuted = try c.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        clips = try c.decodeIfPresent([TimelineClip].self, forKey: .clips) ?? []
        isMusicTrack = try c.decodeIfPresent(Bool.self, forKey: .isMusicTrack) ?? false
    }
}

struct TimelineClip: Codable, Identifiable, Equatable, Sendable {
    static let minSpeed: Double = 0.25
    static let maxSpeed: Double = 4.0
    static let minVolume: Double = 0
    static let maxVolume: Double = 1.5

    var id: UUID
    var mediaPath: String
    var sourceIn: TimeInterval
    var sourceOut: TimeInterval
    var timelineStart: TimeInterval
    /// Index into AVAsset tracks of that media type (video→video tracks, audio→audio tracks).
    var mediaTrackIndex: Int
    /// Clips that should trim/split/move together (video + linked audio).
    var linkedGroupID: UUID?
    /// Playback rate (1 = normal). Timeline duration = source duration / speed.
    var speed: Double
    /// Audio gain 0...1.5 (150%). Combined with track / stream volume in the mix.
    var volume: Double
    var fadeIn: TimeInterval
    var fadeOut: TimeInterval
    var chromaKeyEnabled: Bool
    var chromaKeyHex: String
    var chromaTolerance: Double
    /// Optional normalized canvas layout (top-left origin). Nil = fill render size.
    var canvasX: Double?
    var canvasY: Double?
    var canvasWidth: Double?
    var canvasHeight: Double?

    var hasCustomLayout: Bool {
        canvasWidth != nil && canvasHeight != nil && (canvasWidth ?? 0) > 0.01 && (canvasHeight ?? 0) > 0.01
    }

    /// Media seconds between in/out (independent of speed).
    var sourceDuration: TimeInterval { max(0, sourceOut - sourceIn) }
    /// Timeline duration after speed (faster → shorter on the timeline).
    var duration: TimeInterval {
        let rate = min(max(speed, Self.minSpeed), Self.maxSpeed)
        return sourceDuration / rate
    }
    var timelineEnd: TimeInterval { timelineStart + duration }
    var mediaURL: URL { URL(fileURLWithPath: mediaPath) }
    var effectiveVolume: Float { Float(min(max(volume, Self.minVolume), Self.maxVolume)) }

    enum CodingKeys: String, CodingKey {
        case id, mediaPath, sourceIn, sourceOut, timelineStart, mediaTrackIndex, linkedGroupID, speed, volume
        case fadeIn, fadeOut, chromaKeyEnabled, chromaKeyHex, chromaTolerance
        case canvasX, canvasY, canvasWidth, canvasHeight
    }

    init(
        id: UUID,
        mediaPath: String,
        sourceIn: TimeInterval,
        sourceOut: TimeInterval,
        timelineStart: TimeInterval,
        mediaTrackIndex: Int = 0,
        linkedGroupID: UUID? = nil,
        speed: Double = 1,
        volume: Double = 1,
        fadeIn: TimeInterval = 0,
        fadeOut: TimeInterval = 0,
        chromaKeyEnabled: Bool = false,
        chromaKeyHex: String = "#00FF00",
        chromaTolerance: Double = 0.28,
        canvasX: Double? = nil,
        canvasY: Double? = nil,
        canvasWidth: Double? = nil,
        canvasHeight: Double? = nil
    ) {
        self.id = id
        self.mediaPath = mediaPath
        self.sourceIn = sourceIn
        self.sourceOut = sourceOut
        self.timelineStart = timelineStart
        self.mediaTrackIndex = mediaTrackIndex
        self.linkedGroupID = linkedGroupID
        self.speed = min(max(speed, Self.minSpeed), Self.maxSpeed)
        self.volume = min(max(volume, Self.minVolume), Self.maxVolume)
        self.fadeIn = max(0, fadeIn)
        self.fadeOut = max(0, fadeOut)
        self.chromaKeyEnabled = chromaKeyEnabled
        self.chromaKeyHex = chromaKeyHex
        self.chromaTolerance = min(max(chromaTolerance, 0.05), 0.8)
        self.canvasX = canvasX
        self.canvasY = canvasY
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        mediaPath = try c.decode(String.self, forKey: .mediaPath)
        sourceIn = try c.decode(TimeInterval.self, forKey: .sourceIn)
        sourceOut = try c.decode(TimeInterval.self, forKey: .sourceOut)
        timelineStart = try c.decode(TimeInterval.self, forKey: .timelineStart)
        mediaTrackIndex = try c.decodeIfPresent(Int.self, forKey: .mediaTrackIndex) ?? 0
        linkedGroupID = try c.decodeIfPresent(UUID.self, forKey: .linkedGroupID)
        let decodedSpeed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        speed = min(max(decodedSpeed, Self.minSpeed), Self.maxSpeed)
        let decodedVolume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        volume = min(max(decodedVolume, Self.minVolume), Self.maxVolume)
        fadeIn = max(0, try c.decodeIfPresent(TimeInterval.self, forKey: .fadeIn) ?? 0)
        fadeOut = max(0, try c.decodeIfPresent(TimeInterval.self, forKey: .fadeOut) ?? 0)
        chromaKeyEnabled = try c.decodeIfPresent(Bool.self, forKey: .chromaKeyEnabled) ?? false
        chromaKeyHex = try c.decodeIfPresent(String.self, forKey: .chromaKeyHex) ?? "#00FF00"
        chromaTolerance = try c.decodeIfPresent(Double.self, forKey: .chromaTolerance) ?? 0.28
        canvasX = try c.decodeIfPresent(Double.self, forKey: .canvasX)
        canvasY = try c.decodeIfPresent(Double.self, forKey: .canvasY)
        canvasWidth = try c.decodeIfPresent(Double.self, forKey: .canvasWidth)
        canvasHeight = try c.decodeIfPresent(Double.self, forKey: .canvasHeight)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(mediaPath, forKey: .mediaPath)
        try c.encode(sourceIn, forKey: .sourceIn)
        try c.encode(sourceOut, forKey: .sourceOut)
        try c.encode(timelineStart, forKey: .timelineStart)
        try c.encode(mediaTrackIndex, forKey: .mediaTrackIndex)
        try c.encodeIfPresent(linkedGroupID, forKey: .linkedGroupID)
        try c.encode(speed, forKey: .speed)
        try c.encode(volume, forKey: .volume)
        try c.encode(fadeIn, forKey: .fadeIn)
        try c.encode(fadeOut, forKey: .fadeOut)
        try c.encode(chromaKeyEnabled, forKey: .chromaKeyEnabled)
        try c.encode(chromaKeyHex, forKey: .chromaKeyHex)
        try c.encode(chromaTolerance, forKey: .chromaTolerance)
        try c.encodeIfPresent(canvasX, forKey: .canvasX)
        try c.encodeIfPresent(canvasY, forKey: .canvasY)
        try c.encodeIfPresent(canvasWidth, forKey: .canvasWidth)
        try c.encodeIfPresent(canvasHeight, forKey: .canvasHeight)
    }
}

// MARK: - Zoom

enum ZoomEasing: String, Codable, CaseIterable, Identifiable, Sendable {
    case linear
    case easeInOut

    var id: String { rawValue }

    var label: String {
        switch self {
        case .linear: L10n.t("Linear", es: "Lineal")
        case .easeInOut: L10n.t("Ease In Out", es: "Suave")
        }
    }
}

enum ZoomArrowRole: String, Codable, Sendable {
    case zoomIn
    case zoomOut

    var isZoomOut: Bool { self == .zoomOut }
}

struct ZoomKeyframe: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    /// Video track that owns this zoom (Camtasia-style mixed tracks).
    var trackID: UUID
    /// Segment start (legacy projects may only store `time`).
    var start: TimeInterval
    var end: TimeInterval
    var scale: Double
    var anchorX: Double
    var anchorY: Double
    var easing: ZoomEasing
    /// Camtasia arrow: zoom-in vs return to 100%.
    var role: ZoomArrowRole

    var duration: TimeInterval { max(0, end - start) }

    /// Alias for playhead / seek helpers.
    var time: TimeInterval { start }

    var isZoomOutArrow: Bool { role == .zoomOut }

    enum CodingKeys: String, CodingKey {
        case id, trackID, start, end, time, scale, anchorX, anchorY, easing, role
    }

    init(
        id: UUID,
        trackID: UUID,
        start: TimeInterval,
        end: TimeInterval,
        scale: Double,
        anchorX: Double,
        anchorY: Double,
        easing: ZoomEasing,
        role: ZoomArrowRole = .zoomIn
    ) {
        self.id = id
        self.trackID = trackID
        self.start = start
        self.end = max(end, start + 0.15)
        self.scale = scale
        self.anchorX = anchorX
        self.anchorY = anchorY
        self.easing = easing
        self.role = role
    }

    /// Convenience for creating a zoom region at a playhead time.
    init(
        id: UUID,
        trackID: UUID,
        time: TimeInterval,
        scale: Double,
        anchorX: Double,
        anchorY: Double,
        easing: ZoomEasing,
        duration: TimeInterval = 2,
        role: ZoomArrowRole = .zoomIn
    ) {
        self.init(
            id: id,
            trackID: trackID,
            start: time,
            end: time + max(duration, 0.15),
            scale: scale,
            anchorX: anchorX,
            anchorY: anchorY,
            easing: easing,
            role: role
        )
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        trackID = try c.decodeIfPresent(UUID.self, forKey: .trackID) ?? UUID()
        let decodedStart = try c.decodeIfPresent(TimeInterval.self, forKey: .start)
            ?? c.decodeIfPresent(TimeInterval.self, forKey: .time)
            ?? 0
        start = decodedStart
        if let decodedEnd = try c.decodeIfPresent(TimeInterval.self, forKey: .end) {
            end = max(decodedEnd, decodedStart + 0.15)
        } else {
            end = decodedStart + 2
        }
        scale = try c.decode(Double.self, forKey: .scale)
        anchorX = try c.decode(Double.self, forKey: .anchorX)
        anchorY = try c.decode(Double.self, forKey: .anchorY)
        easing = try c.decodeIfPresent(ZoomEasing.self, forKey: .easing) ?? .easeInOut
        if let decodedRole = try c.decodeIfPresent(ZoomArrowRole.self, forKey: .role) {
            role = decodedRole
        } else {
            role = scale <= 1.05 ? .zoomOut : .zoomIn
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(trackID, forKey: .trackID)
        try c.encode(start, forKey: .start)
        try c.encode(end, forKey: .end)
        // Keep writing `time` for older readers.
        try c.encode(start, forKey: .time)
        try c.encode(scale, forKey: .scale)
        try c.encode(anchorX, forKey: .anchorX)
        try c.encode(anchorY, forKey: .anchorY)
        try c.encode(easing, forKey: .easing)
        try c.encode(role, forKey: .role)
    }
}

// MARK: - Transitions

enum TransitionKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case crossDissolve
    case fadeToBlack
    case fadeFromBlack
    case wipe
    case push

    var id: String { rawValue }

    var label: String {
        switch self {
        case .crossDissolve: L10n.t("Cross dissolve", es: "Fundido cruzado")
        case .fadeToBlack: L10n.t("Fade to black", es: "Fundido a negro")
        case .fadeFromBlack: L10n.t("Fade from black", es: "Salida desde negro")
        case .wipe: L10n.t("Wipe", es: "Barrido")
        case .push: L10n.t("Push", es: "Empuje")
        }
    }

    var systemImage: String {
        switch self {
        case .crossDissolve: "rectangle.on.rectangle"
        case .fadeToBlack: "circle.lefthalf.filled"
        case .fadeFromBlack: "circle.righthalf.filled"
        case .wipe: "rectangle.portrait.and.arrow.right"
        case .push: "rectangle.leadinghalf.inset.filled.arrow.leading"
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let raw = try c.decode(String.self)
        self = TransitionKind(rawValue: raw) ?? .crossDissolve
    }
}

struct ClipTransition: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var trackID: UUID
    var outgoingClipID: UUID
    var incomingClipID: UUID
    var kind: TransitionKind
    var duration: TimeInterval

    init(
        id: UUID = UUID(),
        trackID: UUID,
        outgoingClipID: UUID,
        incomingClipID: UUID,
        kind: TransitionKind,
        duration: TimeInterval = 0.75
    ) {
        self.id = id
        self.trackID = trackID
        self.outgoingClipID = outgoingClipID
        self.incomingClipID = incomingClipID
        self.kind = kind
        self.duration = max(0.1, duration)
    }
}

// MARK: - Callouts

enum CalloutKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case text
    case rectangle
    case rounded
    case circle
    case arrow
    case speechBubble
    case blur

    var id: String { rawValue }

    /// Shape annotations available in the Formas tool (may include editable text).
    static var strokeStyles: [CalloutKind] { [.rectangle, .rounded, .circle, .arrow, .speechBubble] }

    var isStrokeStyle: Bool {
        switch self {
        case .rectangle, .rounded, .circle, .arrow, .speechBubble: true
        case .text, .blur: false
        }
    }

    var label: String {
        switch self {
        case .text: L10n.t("Text", es: "Texto")
        case .rectangle: L10n.t("Square", es: "Cuadrado")
        case .rounded: L10n.t("Rounded", es: "Redondeado")
        case .circle: L10n.t("Circle", es: "Círculo")
        case .arrow: L10n.t("Arrow", es: "Flecha")
        case .speechBubble: L10n.t("Speech bubble", es: "Burbuja")
        case .blur: L10n.t("Blur", es: "Desenfoque")
        }
    }

    var systemImage: String {
        switch self {
        case .text: "textformat"
        case .rectangle: "square"
        case .rounded: "app"
        case .circle: "circle"
        case .arrow: "arrow.right"
        case .speechBubble: "bubble.left"
        case .blur: "eye.trianglebadge.exclamationmark"
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "text": self = .text
        case "rectangle", "highlight": self = .rectangle
        case "rounded": self = .rounded
        case "circle": self = .circle
        case "arrow": self = .arrow
        case "speechBubble": self = .speechBubble
        case "blur": self = .blur
        default: self = .rectangle
        }
    }
}

enum OverlayTextFont: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case rounded
    case serif
    case mono

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: L10n.t("System", es: "Sistema")
        case .rounded: L10n.t("Rounded", es: "Redondeada")
        case .serif: L10n.t("Serif", es: "Serif")
        case .mono: L10n.t("Mono", es: "Mono")
        }
    }
}

enum OverlayTextAlignment: String, Codable, CaseIterable, Identifiable, Sendable {
    case leading
    case center
    case trailing

    var id: String { rawValue }

    var label: String {
        switch self {
        case .leading: L10n.t("Left", es: "Izquierda")
        case .center: L10n.t("Center", es: "Centro")
        case .trailing: L10n.t("Right", es: "Derecha")
        }
    }

    var systemImage: String {
        switch self {
        case .leading: "text.alignleft"
        case .center: "text.aligncenter"
        case .trailing: "text.alignright"
        }
    }
}

struct Callout: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var kind: CalloutKind
    /// Video track that owns this annotation.
    var trackID: UUID
    var start: TimeInterval
    var end: TimeInterval
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var text: String
    /// Fill color for shapes; text color for `.text`.
    var colorHex: String
    var lineWidth: Double
    var fontSize: Double
    var fontStyle: OverlayTextFont
    var textAlignment: OverlayTextAlignment
    var strokeEnabled: Bool
    var strokeColorHex: String
    /// When true, shapes use `colorHex` as fill. Legacy projects default to false.
    var fillEnabled: Bool
    /// Label color inside filled shapes (ignored for plain `.text`).
    var textColorHex: String
    /// Rotation in degrees (clockwise). Mainly used for arrows.
    var rotationDegrees: Double

    var duration: TimeInterval { max(0, end - start) }

    enum CodingKeys: String, CodingKey {
        case id, kind, trackID, start, end, x, y, width, height
        case text, colorHex, lineWidth, fontSize
        case fontStyle, textAlignment, strokeEnabled, strokeColorHex, rotationDegrees
        case fillEnabled, textColorHex
        case shadowEnabled, shadowColorHex // legacy
    }

    init(
        id: UUID,
        kind: CalloutKind,
        trackID: UUID,
        start: TimeInterval,
        end: TimeInterval,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        text: String,
        colorHex: String,
        lineWidth: Double,
        fontSize: Double,
        fontStyle: OverlayTextFont = .system,
        textAlignment: OverlayTextAlignment = .center,
        strokeEnabled: Bool = false,
        strokeColorHex: String = "#000000",
        fillEnabled: Bool = false,
        textColorHex: String = "#FFFFFF",
        rotationDegrees: Double = 0
    ) {
        self.id = id
        self.kind = kind
        self.trackID = trackID
        self.start = start
        self.end = end
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.text = text
        self.colorHex = colorHex
        self.lineWidth = lineWidth
        self.fontSize = fontSize
        self.fontStyle = fontStyle
        self.textAlignment = textAlignment
        self.strokeEnabled = strokeEnabled
        self.strokeColorHex = strokeColorHex
        self.fillEnabled = fillEnabled
        self.textColorHex = textColorHex
        self.rotationDegrees = rotationDegrees
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(CalloutKind.self, forKey: .kind)
        trackID = try c.decodeIfPresent(UUID.self, forKey: .trackID) ?? UUID()
        start = try c.decode(TimeInterval.self, forKey: .start)
        end = try c.decode(TimeInterval.self, forKey: .end)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        width = try c.decode(Double.self, forKey: .width)
        height = try c.decode(Double.self, forKey: .height)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#FFFFFF"
        lineWidth = try c.decodeIfPresent(Double.self, forKey: .lineWidth) ?? 2
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 28
        fontStyle = try c.decodeIfPresent(OverlayTextFont.self, forKey: .fontStyle) ?? .system
        textAlignment = try c.decodeIfPresent(OverlayTextAlignment.self, forKey: .textAlignment) ?? .center
        if let stroke = try c.decodeIfPresent(Bool.self, forKey: .strokeEnabled) {
            strokeEnabled = stroke
        } else {
            // Legacy shapes were stroke-only; plain text used shadow→stroke mapping.
            strokeEnabled = try c.decodeIfPresent(Bool.self, forKey: .shadowEnabled) ?? kind.isStrokeStyle
        }
        if let strokeColor = try c.decodeIfPresent(String.self, forKey: .strokeColorHex) {
            strokeColorHex = strokeColor
        } else {
            strokeColorHex = try c.decodeIfPresent(String.self, forKey: .shadowColorHex) ?? "#000000"
        }
        // Missing key → legacy stroke-only shapes keep no fill.
        fillEnabled = try c.decodeIfPresent(Bool.self, forKey: .fillEnabled) ?? false
        textColorHex = try c.decodeIfPresent(String.self, forKey: .textColorHex) ?? "#FFFFFF"
        rotationDegrees = try c.decodeIfPresent(Double.self, forKey: .rotationDegrees) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(trackID, forKey: .trackID)
        try c.encode(start, forKey: .start)
        try c.encode(end, forKey: .end)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(text, forKey: .text)
        try c.encode(colorHex, forKey: .colorHex)
        try c.encode(lineWidth, forKey: .lineWidth)
        try c.encode(fontSize, forKey: .fontSize)
        try c.encode(fontStyle, forKey: .fontStyle)
        try c.encode(textAlignment, forKey: .textAlignment)
        try c.encode(strokeEnabled, forKey: .strokeEnabled)
        try c.encode(strokeColorHex, forKey: .strokeColorHex)
        try c.encode(fillEnabled, forKey: .fillEnabled)
        try c.encode(textColorHex, forKey: .textColorHex)
        try c.encode(rotationDegrees, forKey: .rotationDegrees)
    }

    static func make(kind: CalloutKind, at time: TimeInterval, trackID: UUID) -> Callout {
        let duration: TimeInterval = 2
        switch kind {
        case .text:
            return Callout(
                id: UUID(), kind: .text, trackID: trackID,
                start: time, end: time + duration,
                x: 0.3, y: 0.4, width: 0.4, height: 0.14,
                text: L10n.t("Text", es: "Texto"),
                colorHex: "#FFFFFF", lineWidth: 2, fontSize: 36,
                fontStyle: .system, textAlignment: .center,
                strokeEnabled: true, strokeColorHex: "#000000",
                fillEnabled: false, textColorHex: "#FFFFFF"
            )
        case .rectangle, .rounded:
            return Callout(
                id: UUID(), kind: kind, trackID: trackID,
                start: time, end: time + duration,
                x: 0.3, y: 0.28, width: 0.28, height: 0.22,
                text: "ABC",
                colorHex: "#7C3AED", lineWidth: 2, fontSize: 28,
                fontStyle: .system, textAlignment: .center,
                strokeEnabled: true, strokeColorHex: "#000000",
                fillEnabled: true, textColorHex: "#FFFFFF"
            )
        case .circle:
            return Callout(
                id: UUID(), kind: .circle, trackID: trackID,
                start: time, end: time + duration,
                x: 0.35, y: 0.3, width: 0.22, height: 0.22,
                text: "ABC",
                colorHex: "#059669", lineWidth: 2, fontSize: 28,
                fontStyle: .system, textAlignment: .center,
                strokeEnabled: true, strokeColorHex: "#000000",
                fillEnabled: true, textColorHex: "#FFFFFF"
            )
        case .arrow:
            return Callout(
                id: UUID(), kind: .arrow, trackID: trackID,
                start: time, end: time + duration,
                x: 0.28, y: 0.38, width: 0.32, height: 0.14,
                text: "ABC",
                colorHex: "#EF4444", lineWidth: 2, fontSize: 24,
                fontStyle: .system, textAlignment: .center,
                strokeEnabled: true, strokeColorHex: "#000000",
                fillEnabled: true, textColorHex: "#FFFFFF"
            )
        case .speechBubble:
            return Callout(
                id: UUID(), kind: .speechBubble, trackID: trackID,
                start: time, end: time + duration,
                x: 0.28, y: 0.26, width: 0.3, height: 0.24,
                text: "ABC",
                colorHex: "#2563EB", lineWidth: 2, fontSize: 28,
                fontStyle: .system, textAlignment: .center,
                strokeEnabled: true, strokeColorHex: "#000000",
                fillEnabled: true, textColorHex: "#FFFFFF"
            )
        case .blur:
            return Callout(
                id: UUID(), kind: .blur, trackID: trackID,
                start: time, end: time + duration,
                x: 0.3, y: 0.3, width: 0.28, height: 0.18,
                text: "",
                colorHex: "#FFFFFF", lineWidth: 18, fontSize: 12,
                fontStyle: .system, textAlignment: .center,
                strokeEnabled: false, strokeColorHex: "#000000",
                fillEnabled: true, textColorHex: "#FFFFFF"
            )
        }
    }

    /// Blur radius for privacy masks (reuses `lineWidth` storage).
    var blurRadius: Double {
        get { max(lineWidth, 4) }
        set { lineWidth = max(newValue, 4) }
    }
}

/// Shared CGPath builders for shape annotations (preview + export).
enum CalloutShapePath {
    static func cgPath(for kind: CalloutKind, in rect: CGRect) -> CGPath {
        switch kind {
        case .text, .blur:
            return CGPath(rect: rect, transform: nil)
        case .rectangle:
            return CGPath(rect: rect, transform: nil)
        case .rounded:
            return CGPath(roundedRect: rect, cornerWidth: 12, cornerHeight: 12, transform: nil)
        case .circle:
            let side = min(rect.width, rect.height)
            let r = CGRect(
                x: rect.midX - side / 2,
                y: rect.midY - side / 2,
                width: side,
                height: side
            )
            return CGPath(ellipseIn: r, transform: nil)
        case .arrow:
            return blockArrow(in: rect)
        case .speechBubble:
            return speechBubble(in: rect)
        }
    }

    /// Block arrow pointing right (rotate via `rotationDegrees`).
    static func blockArrow(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        let w = rect.width
        let h = rect.height
        let shaft = h * 0.55
        let headW = min(w * 0.38, h * 1.1)
        let shaftTop = rect.minY + (h - shaft) / 2
        let shaftBottom = shaftTop + shaft
        let headBaseX = rect.maxX - headW

        path.move(to: CGPoint(x: rect.minX, y: shaftTop))
        path.addLine(to: CGPoint(x: headBaseX, y: shaftTop))
        path.addLine(to: CGPoint(x: headBaseX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: headBaseX, y: rect.maxY))
        path.addLine(to: CGPoint(x: headBaseX, y: shaftBottom))
        path.addLine(to: CGPoint(x: rect.minX, y: shaftBottom))
        path.closeSubpath()
        return path
    }

    /// Rounded bubble with a tail toward bottom-leading.
    static func speechBubble(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        let tailH = min(rect.height * 0.22, 18)
        let bubble = CGRect(
            x: rect.minX,
            y: rect.minY,
            width: rect.width,
            height: max(rect.height - tailH, 8)
        )
        let radius = min(12, min(bubble.width, bubble.height) * 0.22)
        path.addRoundedRect(in: bubble, cornerWidth: radius, cornerHeight: radius)

        let tip = CGPoint(x: rect.minX + bubble.width * 0.18, y: rect.maxY)
        let left = CGPoint(x: tip.x - bubble.width * 0.06, y: bubble.maxY)
        let right = CGPoint(x: tip.x + bubble.width * 0.14, y: bubble.maxY)
        path.move(to: left)
        path.addLine(to: tip)
        path.addLine(to: right)
        path.closeSubpath()
        return path
    }
}

// MARK: - Cursor

struct CursorEffectSettings: Codable, Equatable, Sendable {
    var enabled: Bool
    var highlightRadius: Double
    var highlightColorHex: String
    var highlightOpacity: Double
    var showClickRipple: Bool
    var rippleColorHex: String
    var rippleScale: Double
    var rippleDuration: Double
    var playClickSound: Bool

    static let `default` = CursorEffectSettings(
        enabled: true,
        highlightRadius: 36,
        highlightColorHex: "#2563EB",
        highlightOpacity: 0.35,
        showClickRipple: true,
        rippleColorHex: "#EF4444",
        rippleScale: 5.5,
        rippleDuration: 0.55,
        playClickSound: true
    )

    enum CodingKeys: String, CodingKey {
        case enabled, highlightRadius, highlightColorHex, highlightOpacity
        case showClickRipple, rippleColorHex, rippleScale, rippleDuration, playClickSound
    }

    init(
        enabled: Bool,
        highlightRadius: Double,
        highlightColorHex: String,
        highlightOpacity: Double,
        showClickRipple: Bool,
        rippleColorHex: String,
        rippleScale: Double = 5.5,
        rippleDuration: Double = 0.55,
        playClickSound: Bool = true
    ) {
        self.enabled = enabled
        self.highlightRadius = highlightRadius
        self.highlightColorHex = highlightColorHex
        self.highlightOpacity = highlightOpacity
        self.showClickRipple = showClickRipple
        self.rippleColorHex = rippleColorHex
        self.rippleScale = rippleScale
        self.rippleDuration = rippleDuration
        self.playClickSound = playClickSound
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        highlightRadius = try c.decodeIfPresent(Double.self, forKey: .highlightRadius) ?? 36
        highlightColorHex = try c.decodeIfPresent(String.self, forKey: .highlightColorHex) ?? "#2563EB"
        highlightOpacity = try c.decodeIfPresent(Double.self, forKey: .highlightOpacity) ?? 0.35
        showClickRipple = try c.decodeIfPresent(Bool.self, forKey: .showClickRipple) ?? true
        rippleColorHex = try c.decodeIfPresent(String.self, forKey: .rippleColorHex) ?? "#EF4444"
        rippleScale = try c.decodeIfPresent(Double.self, forKey: .rippleScale) ?? 5.5
        rippleDuration = try c.decodeIfPresent(Double.self, forKey: .rippleDuration) ?? 0.55
        playClickSound = try c.decodeIfPresent(Bool.self, forKey: .playClickSound) ?? true
    }
}

struct TimelineMarker: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var time: TimeInterval
    var title: String
    var colorHex: String

    static func make(at time: TimeInterval) -> TimelineMarker {
        TimelineMarker(
            id: UUID(),
            time: max(0, time),
            title: L10n.t("Marker", es: "Marcador"),
            colorHex: "#2563EB"
        )
    }
}

struct CaptionCue: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var start: TimeInterval
    var end: TimeInterval
    var text: String
}

struct AudioProcessingSettings: Codable, Equatable, Sendable {
    var normalizeMicrophone: Bool
    var reduceNoise: Bool

    static let `default` = AudioProcessingSettings(normalizeMicrophone: true, reduceNoise: false)
}

struct MusicDuckingSettings: Codable, Equatable, Sendable {
    var enabled: Bool
    var amount: Double
    var attack: TimeInterval
    var release: TimeInterval

    static let `default` = MusicDuckingSettings(
        enabled: true,
        amount: 0.28,
        attack: 0.12,
        release: 0.35
    )
}

struct CursorEvent: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case move
        case click
    }

    var time: TimeInterval
    var x: Double
    var y: Double
    var kind: Kind
}

// MARK: - Export

enum ExportContainer: String, Codable, CaseIterable, Identifiable, Sendable {
    case mp4
    case mov

    var id: String { rawValue }
    var pathExtension: String { rawValue }
    var label: String { rawValue.uppercased() }
}

enum ExportQuality: String, Codable, CaseIterable, Identifiable, Sendable {
    case high
    case medium
    case low

    var id: String { rawValue }

    var label: String {
        switch self {
        case .high: L10n.t("High", es: "Alta")
        case .medium: L10n.t("Medium", es: "Media")
        case .low: L10n.t("Low", es: "Baja")
        }
    }
}

struct ExportSettings: Codable, Equatable, Sendable {
    var container: ExportContainer
    var quality: ExportQuality
    var burnInCaptions: Bool
    var writeSRT: Bool

    static let `default` = ExportSettings(
        container: .mp4,
        quality: .high,
        burnInCaptions: true,
        writeSRT: true
    )

    enum CodingKeys: String, CodingKey {
        case container, quality, burnInCaptions, writeSRT
    }

    init(container: ExportContainer, quality: ExportQuality, burnInCaptions: Bool = true, writeSRT: Bool = true) {
        self.container = container
        self.quality = quality
        self.burnInCaptions = burnInCaptions
        self.writeSRT = writeSRT
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        container = try c.decodeIfPresent(ExportContainer.self, forKey: .container) ?? .mp4
        quality = try c.decodeIfPresent(ExportQuality.self, forKey: .quality) ?? .high
        burnInCaptions = try c.decodeIfPresent(Bool.self, forKey: .burnInCaptions) ?? true
        writeSRT = try c.decodeIfPresent(Bool.self, forKey: .writeSRT) ?? true
    }
}

enum EditorColor {
    static func cgColor(hex: String, alpha: CGFloat = 1) -> CGColor {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, let int = UInt32(value, radix: 16) else {
            return CGColor(srgbRed: 0.145, green: 0.388, blue: 0.922, alpha: alpha)
        }
        let r = CGFloat((int >> 16) & 0xFF) / 255
        let g = CGFloat((int >> 8) & 0xFF) / 255
        let b = CGFloat(int & 0xFF) / 255
        return CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    static func hex(from cgColor: CGColor) -> String {
        guard let rgb = cgColor.converted(
            to: CGColorSpaceCreateDeviceRGB(),
            intent: .defaultIntent,
            options: nil
        ),
        let comps = rgb.components,
        comps.count >= 3
        else { return "#FFFFFF" }
        let r = Int((comps[0] * 255).rounded())
        let g = Int((comps[1] * 255).rounded())
        let b = Int((comps[2] * 255).rounded())
        return String(format: "#%02X%02X%02X", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
    }
}
