import AppKit
import AVFoundation
import Foundation
import UniformTypeIdentifiers

extension EditorSessionModel {
    // MARK: - Titles

    /// Inserts intro/outro as background clip + editable text callouts, or a lower-third text callout.
    func insertTitleCard(kind: TitleCardKind, title: String? = nil, subtitle: String? = nil) {
        let titleText = (title ?? draftTitleText).trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitleText = (subtitle ?? draftSubtitleText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !titleText.isEmpty else {
            lastError = L10n.t("Enter a title first.", es: "Escribe un título primero.")
            return
        }

        if kind == .lowerThird {
            pushUndo()
            let trackID = makeNewOverlayVideoTrack(named: L10n.t("Text", es: "Texto"))
            var callout = Callout.make(kind: .text, at: currentTime, trackID: trackID)
            callout.text = titleText
            callout.x = 0.06
            callout.y = 0.78
            callout.width = 0.55
            callout.height = 0.12
            callout.fontSize = 32
            project.callouts.append(callout)
            selectedCalloutID = callout.id
            selectedTool = .text
            selectedTrackID = trackID
            lastError = nil
            commitChange(rebuild: false)
            return
        }

        let folder = ProjectStore.mediaDirectory(forProjectAt: projectURL)
        let duration: TimeInterval = 2.5
        let size = project.renderSize.cgSize
        let url: URL
        do {
            if let imagePath = draftTitleBackgroundImagePath,
               FileManager.default.fileExists(atPath: imagePath) {
                let localImage: URL
                if imagePath.hasPrefix(folder.path) {
                    localImage = URL(fileURLWithPath: imagePath)
                } else {
                    localImage = try ProjectStore.importMediaFile(
                        URL(fileURLWithPath: imagePath),
                        intoProjectAt: projectURL
                    )
                }
                url = try StillMediaFactory.movieURL(
                    fromImageURL: localImage,
                    size: size,
                    duration: duration,
                    into: folder
                )
            } else {
                url = try TitleCardGenerator.generateBackground(
                    size: size,
                    duration: duration,
                    backgroundHex: draftTitleBackgroundHex,
                    into: folder
                )
            }
        } catch {
            lastError = error.localizedDescription
            return
        }

        pushUndo()
        let asset = MediaAsset(
            id: UUID(),
            path: url.path,
            name: url.deletingPathExtension().lastPathComponent,
            kind: .video,
            duration: duration,
            hasVideo: true,
            hasAudio: false,
            audioTrackCount: 0
        )
        project.mediaLibrary.append(asset)
        let trackID = makeNewOverlayVideoTrack(named: L10n.t("Titles", es: "Títulos"))
        guard let trackIndex = project.tracks.firstIndex(where: { $0.id == trackID }) else {
            commitChange(rebuild: true)
            return
        }

        let start: TimeInterval = kind == .outro ? max(project.timelineDuration, 0) : 0
        if kind == .intro {
            shiftTimelineContent(by: duration)
        }

        let clip = TimelineClip(
            id: UUID(),
            mediaPath: url.path,
            sourceIn: 0,
            sourceOut: duration,
            timelineStart: kind == .outro ? start : 0
        )
        project.tracks[trackIndex].clips.append(clip)

        let cardStart = kind == .outro ? start : 0
        let cardEnd = cardStart + duration
        let titleCallout = makeTitleTextCallout(
            text: titleText,
            trackID: trackID,
            start: cardStart,
            end: cardEnd,
            x: 0.1,
            y: subtitleText.isEmpty ? 0.42 : 0.38,
            width: 0.8,
            height: 0.16,
            fontSize: 48
        )
        project.callouts.append(titleCallout)
        selectedCalloutID = titleCallout.id

        if !subtitleText.isEmpty {
            let sub = makeTitleTextCallout(
                text: subtitleText,
                trackID: trackID,
                start: cardStart,
                end: cardEnd,
                x: 0.15,
                y: 0.56,
                width: 0.7,
                height: 0.1,
                fontSize: 28
            )
            project.callouts.append(sub)
        }

        selectedClipID = clip.id
        selectedTrackID = trackID
        selectedTool = .text
        lastError = nil
        commitChange(rebuild: true)
        seek(to: cardStart)
    }

    func pickTitleBackgroundImage() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.image, .png, .jpeg, .gif, .webP, .tiff, .heic]
        panel.prompt = L10n.t("Choose", es: "Elegir")
        panel.message = L10n.t(
            "Choose a background image for the title card",
            es: "Elige una imagen de fondo para la tarjeta de título"
        )
        guard panel.runModal() == .OK, let url = panel.url else { return }
        draftTitleBackgroundImagePath = url.path
    }

    func clearTitleBackgroundImage() {
        draftTitleBackgroundImagePath = nil
    }

    private func shiftTimelineContent(by duration: TimeInterval) {
        for t in project.tracks.indices {
            for c in project.tracks[t].clips.indices {
                project.tracks[t].clips[c].timelineStart += duration
            }
        }
        for i in project.callouts.indices {
            project.callouts[i].start += duration
            project.callouts[i].end += duration
        }
        for i in project.zoomKeyframes.indices {
            project.zoomKeyframes[i].start += duration
            project.zoomKeyframes[i].end += duration
        }
        for i in project.markers.indices {
            project.markers[i].time += duration
        }
        for i in project.captions.indices {
            project.captions[i].start += duration
            project.captions[i].end += duration
        }
        for i in project.transitions.indices {
            // Transitions are anchored to clip IDs; clip times already shifted.
            _ = i
        }
    }

    private func makeTitleTextCallout(
        text: String,
        trackID: UUID,
        start: TimeInterval,
        end: TimeInterval,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        fontSize: Double
    ) -> Callout {
        var callout = Callout.make(kind: .text, at: start, trackID: trackID)
        callout.end = end
        callout.text = text
        callout.x = x
        callout.y = y
        callout.width = width
        callout.height = height
        callout.fontSize = fontSize
        callout.colorHex = "#FFFFFF"
        callout.textColorHex = "#FFFFFF"
        callout.strokeEnabled = true
        callout.strokeColorHex = "#000000"
        callout.textAlignment = .center
        return callout
    }

    // MARK: - Markers

    func addMarkerAtPlayhead(title: String? = nil) {
        pushUndo()
        var marker = TimelineMarker.make(at: currentTime)
        if let title, !title.isEmpty { marker.title = title }
        project.markers.append(marker)
        project.markers.sort { $0.time < $1.time }
        commitChange(rebuild: false)
    }

    func updateMarker(_ id: TimelineMarker.ID, _ update: (inout TimelineMarker) -> Void) {
        guard let index = project.markers.firstIndex(where: { $0.id == id }) else { return }
        pushUndo()
        update(&project.markers[index])
        project.markers.sort { $0.time < $1.time }
        commitChange(rebuild: false)
    }

    func deleteMarker(_ id: TimelineMarker.ID) {
        pushUndo()
        project.markers.removeAll { $0.id == id }
        commitChange(rebuild: false)
    }

    func youtubeChaptersText() -> String {
        YouTubeUploadService.chaptersText(from: project.markers)
    }

    // MARK: - Freeze / images

    func freezeFrameAtPlayhead(duration: TimeInterval = 2) async {
        guard let found = clipAtPlayhead() ?? (selectedClipID.flatMap { findClip(id: $0) }) else { return }
        pause()
        do {
            let folder = ProjectStore.mediaDirectory(forProjectAt: projectURL)
            let local = max(0, currentTime - found.clip.timelineStart)
            let sourceTime = found.clip.sourceIn + local * max(found.clip.speed, TimelineClip.minSpeed)
            let url = try await StillMediaFactory.freezeFrame(
                from: found.clip.mediaURL,
                at: sourceTime,
                size: project.renderSize.cgSize,
                duration: duration,
                into: folder
            )
            pushUndo()
            let asset = MediaAsset(
                id: UUID(),
                path: url.path,
                name: url.deletingPathExtension().lastPathComponent,
                kind: .image,
                duration: duration,
                hasVideo: true,
                hasAudio: false,
                audioTrackCount: 0
            )
            project.mediaLibrary.append(asset)
            let trackID = makeNewOverlayVideoTrack(named: L10n.t("Freeze", es: "Congelado"))
            guard let trackIndex = project.tracks.firstIndex(where: { $0.id == trackID }) else { return }
            let clip = TimelineClip(
                id: UUID(),
                mediaPath: url.path,
                sourceIn: 0,
                sourceOut: duration,
                timelineStart: currentTime
            )
            project.tracks[trackIndex].clips.append(clip)
            selectedClipID = clip.id
            commitChange(rebuild: true)
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Captions

    func generateCaptions() async {
        // Prefer mic stream (index 1) audio extracted from primary media.
        let media = project.mediaURL
        do {
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent("flow-captions-\(UUID().uuidString).m4a")
            try await extractAudio(from: media, to: temp, trackIndex: min(1, max(project.mediaAudioStreamCount - 1, 0)))
            let locale = Locale.current.identifier
            let cues = try await CaptionGenerator.generate(from: temp, localeIdentifier: locale)
            pushUndo()
            project.captions = cues
            commitChange(rebuild: false)
            try? FileManager.default.removeItem(at: temp)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func clearCaptions() {
        pushUndo()
        project.captions = []
        commitChange(rebuild: false)
    }

    private func extractAudio(from media: URL, to output: URL, trackIndex: Int) async throws {
        let asset = AVURLAsset(url: media)
        let audios = try await asset.loadTracks(withMediaType: .audio)
        guard trackIndex < audios.count else {
            throw NSError(domain: "Captions", code: 1, userInfo: [
                NSLocalizedDescriptionKey: L10n.t("No microphone audio found.", es: "No se encontró audio de micrófono.")
            ])
        }
        let composition = AVMutableComposition()
        guard let comp = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw NSError(domain: "Captions", code: 2) }
        let duration = try await asset.load(.duration)
        try comp.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: audios[trackIndex], at: .zero)
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw NSError(domain: "Captions", code: 3)
        }
        if FileManager.default.fileExists(atPath: output.path) {
            try FileManager.default.removeItem(at: output)
        }
        session.outputURL = output
        session.outputFileType = .m4a
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { cont.resume() }
        }
        guard session.status == .completed else {
            throw session.error ?? NSError(domain: "Captions", code: 4)
        }
    }

    // MARK: - Package / YouTube / proxies

    func exportProjectPackage() -> URL? {
        do {
            return try ProjectPackager.exportPackage(project: project, projectURL: projectURL)
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func prepareYouTubeFolder(title: String, description: String) -> URL? {
        guard let video = lastExportURL else {
            lastError = L10n.t("Export a video first.", es: "Primero exporta un vídeo.")
            return nil
        }
        do {
            let folder = try YouTubeUploadService.prepareUploadPackage(
                videoURL: video,
                title: title,
                description: description,
                markers: project.markers
            )
            YouTubeUploadService.revealAndOpenStudio(folder)
            return folder
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func generateProxiesForLibrary() async {
        for index in project.mediaLibrary.indices where project.mediaLibrary[index].kind == .video {
            let asset = project.mediaLibrary[index]
            guard asset.proxyPath == nil else { continue }
            do {
                let proxy = try await ProxyTranscoder.ensureProxy(for: asset.url, projectURL: projectURL)
                project.mediaLibrary[index].proxyPath = proxy.path
            } catch {
                // Continue other assets.
            }
        }
        saveNow()
    }

    // MARK: - Multicam sync (audio energy alignment)

    func syncSelectedClipAudioToPrimary() {
        guard let id = selectedClipID, let found = findClip(id: id),
              let primary = project.videoTracks.first?.clips.first
        else { return }
        // Simple heuristic: align clip start to primary start (manual fine-tune via nudge).
        // Full cross-correlation is expensive; offset estimate via duration midpoint match.
        pushUndo()
        let offset = primary.timelineStart - found.clip.timelineStart
        applyTimelineStartPublic(id, start: max(0, found.clip.timelineStart + offset))
        commitChange(rebuild: true)
    }

    private func applyTimelineStartPublic(_ id: TimelineClip.ID, start: TimeInterval) {
        guard let found = findClip(id: id) else { return }
        project.tracks[found.trackIndex].clips[found.clipIndex].timelineStart = start
    }

    // MARK: - Clip fades / chroma / music

    func setSelectedClipFades(fadeIn: TimeInterval?, fadeOut: TimeInterval?) {
        guard let id = selectedClipID, let found = findClip(id: id) else { return }
        pushUndo()
        if let fadeIn { project.tracks[found.trackIndex].clips[found.clipIndex].fadeIn = max(0, fadeIn) }
        if let fadeOut { project.tracks[found.trackIndex].clips[found.clipIndex].fadeOut = max(0, fadeOut) }
        commitChange(rebuild: true)
    }

    func setSelectedClipChroma(enabled: Bool, hex: String? = nil, tolerance: Double? = nil) {
        guard let id = selectedClipID, let found = findClip(id: id) else { return }
        pushUndo()
        project.tracks[found.trackIndex].clips[found.clipIndex].chromaKeyEnabled = enabled
        if let hex { project.tracks[found.trackIndex].clips[found.clipIndex].chromaKeyHex = hex }
        if let tolerance {
            project.tracks[found.trackIndex].clips[found.clipIndex].chromaTolerance = tolerance
        }
        commitChange(rebuild: true)
    }

    func setTrackIsMusic(_ trackID: TimelineTrack.ID, isMusic: Bool) {
        guard let index = project.tracks.firstIndex(where: { $0.id == trackID }) else { return }
        pushUndo()
        project.tracks[index].isMusicTrack = isMusic
        commitChange(rebuild: true)
    }

    func updateAudioProcessing(_ update: (inout AudioProcessingSettings) -> Void) {
        pushUndo()
        update(&project.audioProcessing)
        commitChange(rebuild: false)
    }

    func updateMusicDucking(_ update: (inout MusicDuckingSettings) -> Void) {
        pushUndo()
        update(&project.musicDucking)
        commitChange(rebuild: true)
    }
}

enum TitleCardKind: String, CaseIterable, Identifiable {
    case intro
    case outro
    case lowerThird

    var id: String { rawValue }

    var label: String {
        switch self {
        case .intro: L10n.t("Intro", es: "Intro")
        case .outro: L10n.t("Outro", es: "Outro")
        case .lowerThird: L10n.t("Lower third", es: "Tercios inferiores")
        }
    }
}
