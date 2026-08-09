import SwiftUI

struct TimelineEditorView: View {
    @Bindable var editor: EditorSessionModel
    @FocusState private var timelineFocused: Bool
    @State private var pinchBaseZoom: Double?

    private let trackHeight: CGFloat = 48
    private let trackSpacing: CGFloat = 6
    private let laneHeaderWidth: CGFloat = 178
    private let rulerHeight: CGFloat = 28
    private let laneVerticalPadding: CGFloat = 10

    /// Soft coral playhead (matches the reference aesthetic on a dark timeline).
    private let playheadColor = Color(red: 1.0, green: 0.55, blue: 0.48)

    private var pixelsPerSecond: CGFloat {
        CGFloat(editor.timelinePixelsPerSecond)
    }

    var body: some View {
        VStack(spacing: 0) {
            transportBar
            Rectangle().fill(AppTheme.hairline).frame(height: 1)

            GeometryReader { geo in
                let contentWidth = max(mediaTimelineWidth, geo.size.width - laneHeaderWidth)
                let tracksViewportHeight = max(geo.size.height - rulerHeight, 120)
                let lanesBlockHeight = lanesHeight + laneVerticalPadding * 2

                ScrollView(.horizontal, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        stickyTimeHeader(width: contentWidth)

                        // Headers + lanes share one vertical scroll so row heights stay locked.
                        ScrollView(.vertical, showsIndicators: true) {
                            HStack(alignment: .top, spacing: 0) {
                                laneHeaders
                                    .frame(width: laneHeaderWidth, height: lanesBlockHeight, alignment: .top)

                                ZStack(alignment: .topLeading) {
                                    timelineGrid(width: contentWidth, height: lanesBlockHeight)
                                        .frame(width: contentWidth, height: lanesBlockHeight)

                                    TimelineLanesRepresentable(
                                        editor: editor,
                                        pixelsPerSecond: pixelsPerSecond,
                                        trackHeight: trackHeight,
                                        trackSpacing: trackSpacing,
                                        timelineWidth: contentWidth
                                    )
                                    .frame(width: contentWidth, height: lanesHeight)
                                    .padding(.vertical, laneVerticalPadding)

                                    playheadLine
                                }
                                .frame(width: contentWidth, height: lanesBlockHeight, alignment: .topLeading)
                            }
                        }
                        .frame(width: laneHeaderWidth + contentWidth, height: tracksViewportHeight)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            if pinchBaseZoom == nil {
                                pinchBaseZoom = editor.timelinePixelsPerSecond
                            }
                            if let base = pinchBaseZoom {
                                editor.setTimelineZoom(base * Double(value))
                            }
                        }
                        .onEnded { _ in
                            pinchBaseZoom = nil
                        }
                )
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 280)
            .background(Color(red: 0.07, green: 0.075, blue: 0.09))
            .contentShape(Rectangle())
            .onTapGesture {
                timelineFocused = true
            }
        }
        .frame(maxWidth: .infinity)
        .background(Color(red: 0.08, green: 0.085, blue: 0.10))
        .focusable()
        .focused($timelineFocused)
        .focusEffectDisabled()
        .onKeyPress(.space) {
            editor.togglePlay()
            return .handled
        }
        .onKeyPress(keys: [.init("="), .init("+")]) { _ in
            editor.zoomTimeline(by: 1.25)
            return .handled
        }
        .onKeyPress(keys: [.init("-"), .init("–")]) { _ in
            editor.zoomTimeline(by: 0.8)
            return .handled
        }
        .onKeyPress(.delete) {
            editor.deleteSelection()
            return .handled
        }
        .onKeyPress(.init("\u{7F}")) {
            editor.deleteSelection()
            return .handled
        }
        .onAppear {
            timelineFocused = true
        }
    }

    // MARK: - Header / ruler

    private func stickyTimeHeader(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color(red: 0.09, green: 0.095, blue: 0.11)
                .frame(width: laneHeaderWidth, height: rulerHeight)
                .overlay(alignment: .leading) {
                    Text(L10n.t("Tracks", es: "Pistas"))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(AppTheme.onSurface.opacity(0.4))
                        .padding(.horizontal, 12)
                }
                .overlay(alignment: .trailing) {
                    Rectangle().fill(AppTheme.hairline).frame(width: 1)
                }

            ZStack(alignment: .topLeading) {
                timeRuler(width: width)
                    .frame(width: width, height: rulerHeight)

                ForEach(editor.project.markers) { marker in
                    let x = CGFloat(marker.time) * pixelsPerSecond
                    Capsule()
                        .fill(Color(cgColor: EditorColor.cgColor(hex: marker.colorHex)))
                        .frame(width: 3, height: 14)
                        .offset(x: x - 1.5, y: rulerHeight - 16)
                        .allowsHitTesting(false)
                        .help(marker.title)
                }

                // Circular playhead handle on the ruler.
                Circle()
                    .fill(playheadColor)
                    .frame(width: 12, height: 12)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                    .shadow(color: playheadColor.opacity(0.45), radius: 4, y: 1)
                    .offset(x: playheadX - 6, y: (rulerHeight - 12) / 2)
                    .allowsHitTesting(false)
            }
            .frame(width: width, height: rulerHeight, alignment: .topLeading)
            .background(Color(red: 0.08, green: 0.085, blue: 0.10))
        }
        .frame(height: rulerHeight)
        .overlay(alignment: .bottom) {
            Rectangle().fill(AppTheme.hairline).frame(height: 1)
        }
        .zIndex(10)
    }

    private var playheadX: CGFloat {
        CGFloat(editor.currentTime) * pixelsPerSecond
    }

    private var mediaTimelineWidth: CGFloat {
        CGFloat(max(editor.duration, 1)) * pixelsPerSecond + 80
    }

    private var lanesHeight: CGFloat {
        let count = CGFloat(max(editor.visibleTracks.count, 1))
        return count * trackHeight + max(0, count - 1) * trackSpacing
    }

    // MARK: - Lane headers

    private var laneHeaders: some View {
        VStack(alignment: .leading, spacing: trackSpacing) {
            ForEach(editor.visibleTracks) { track in
                trackHeader(track)
                    .frame(width: laneHeaderWidth - 12, height: trackHeight, alignment: .leading)
            }
        }
        .padding(.vertical, laneVerticalPadding)
        .padding(.horizontal, 6)
        .frame(width: laneHeaderWidth, height: lanesHeight + laneVerticalPadding * 2, alignment: .top)
        .background(Color(red: 0.09, green: 0.095, blue: 0.11))
        .overlay(alignment: .trailing) {
            Rectangle().fill(AppTheme.hairline).frame(width: 1)
        }
    }

    private func trackHeader(_ track: TimelineTrack) -> some View {
        let selected = editor.selectedTrackID == track.id
        let hasAudio = editor.trackHasAudio(track)
        let audioMuted = hasAudio && trackAudioMuted(track)
        let levelLabel = trackLevelLabel(track)

        return HStack(spacing: 6) {
            Image(systemName: track.kind == .audio ? "waveform" : "video.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(track.kind == .audio ? AppTheme.success : AppTheme.accent)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(track.name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppTheme.onSurface)
                    .lineLimit(1)
                Text(levelLabel)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(
                        audioMuted ? playheadColor.opacity(0.9) : AppTheme.onSurface.opacity(0.4)
                    )
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                Button {
                    openTrackAudio(track)
                } label: {
                    Image(systemName: hasAudio
                          ? (audioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                          : "speaker.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(
                            !hasAudio
                                ? AppTheme.onSurface.opacity(0.18)
                                : (audioMuted ? playheadColor : AppTheme.onSurface.opacity(0.55))
                        )
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!hasAudio)
                .help(
                    hasAudio
                        ? L10n.t("Audio / volume", es: "Audio / volumen")
                        : L10n.t("No audio on this track", es: "Esta pista no tiene audio")
                )

                Button {
                    editor.setTrackMuted(track.id, muted: !track.isMuted)
                } label: {
                    Image(systemName: track.isMuted ? "eye.slash.fill" : "eye.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(track.isMuted ? playheadColor : AppTheme.onSurface.opacity(0.55))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("Mute track", es: "Silenciar pista"))

                Button {
                    editor.selectedTrackID = track.id
                    editor.deleteTrack(track.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                        .foregroundStyle(
                            editor.canDeleteTrack(track.id)
                                ? AppTheme.onSurface.opacity(0.45)
                                : AppTheme.onSurface.opacity(0.2)
                        )
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!editor.canDeleteTrack(track.id))
                .help(
                    editor.canDeleteTrack(track.id)
                        ? L10n.t("Delete track", es: "Eliminar pista")
                        : L10n.t("At least one video track is required", es: "Debe haber al menos una pista de vídeo")
                )
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? AppTheme.accentSoft : Color.white.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(selected ? AppTheme.accent.opacity(0.45) : Color.white.opacity(0.06), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            editor.selectedTrackID = track.id
        }
    }

    private func trackLevelLabel(_ track: TimelineTrack) -> String {
        if track.kind == .audio {
            return track.isMuted ? "MUTE" : "\(Int((track.volume * 100).rounded()))%"
        }
        return "\(Int((track.opacity * 100).rounded()))%"
    }

    private func trackAudioMuted(_ track: TimelineTrack) -> Bool {
        if track.kind == .audio {
            return track.isMuted || track.volume <= 0.001
        }
        if !editor.project.audioSeparated {
            let muted = editor.project.attachedAudioMuted.contains(true)
            let silent = editor.project.attachedAudioVolumes.contains(where: { $0 <= 0.001 })
            return muted || silent
        }
        return false
    }

    private func openTrackAudio(_ track: TimelineTrack) {
        editor.selectedTrackID = track.id
        let clipBelongsToTrack = editor.selectedClipID.map { id in
            track.clips.contains(where: { $0.id == id })
        } ?? false
        if !clipBelongsToTrack {
            editor.selectedClipID = track.clips.first?.id
        }
        editor.selectedTool = .volume
    }

    // MARK: - Transport

    private var transportBar: some View {
        HStack(spacing: 12) {
            Button {
                timelineFocused = true
                editor.togglePlay()
            } label: {
                Image(systemName: editor.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.onSurface)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.white.opacity(0.06)))
            }
            .buttonStyle(.plain)
            .help(L10n.t("Play / Pause (Space)", es: "Reproducir / Pausa (Espacio)"))

            Text("\(timeLabel(editor.currentTime)) / \(timeLabel(editor.duration))")
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .foregroundStyle(AppTheme.onSurface.opacity(0.9))

            Spacer(minLength: 8)

            timelineZoomControls

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                timelineIconButton(
                    systemImage: "cursorarrow",
                    help: L10n.t("Select", es: "Seleccionar"),
                    highlighted: editor.selectedTool == .select
                ) {
                    editor.selectedTool = .select
                }

                timelineIconButton(
                    systemImage: editor.magnetSnapEnabled ? "arrow.triangle.merge" : "arrow.left.and.right",
                    help: editor.magnetSnapEnabled
                        ? L10n.t("Magnet on", es: "Imán activo")
                        : L10n.t("Magnet", es: "Imán"),
                    highlighted: editor.magnetSnapEnabled
                ) {
                    editor.magnetSnapEnabled.toggle()
                }

                timelineIconButton(systemImage: "scissors", help: L10n.t("Split", es: "Dividir")) {
                    editor.splitAtPlayhead()
                }
                .keyboardShortcut("b", modifiers: .command)

                timelineIconButton(
                    systemImage: editor.project.audioSeparated ? "link" : "link.badge.plus",
                    help: editor.project.audioSeparated
                        ? L10n.t("Join audio", es: "Unir audio")
                        : L10n.t("Separate audio", es: "Separar audio")
                ) {
                    editor.toggleAudioSeparation()
                }
                .disabled(editor.project.mediaAudioStreamCount == 0 && !editor.project.audioSeparated)

                timelineIconButton(
                    systemImage: "plus.rectangle.on.rectangle",
                    help: L10n.t("Add video track", es: "Añadir pista de vídeo")
                ) {
                    editor.addVideoTrack()
                }

                if editor.project.audioSeparated {
                    timelineIconButton(
                        systemImage: "plus.rectangle.fill",
                        help: L10n.t("Add audio track", es: "Añadir pista de audio")
                    ) {
                        editor.addAudioTrack()
                    }
                }

                timelineIconButton(
                    systemImage: "square.stack.3d.up",
                    help: L10n.t("Overlay", es: "Superponer")
                ) {
                    editor.duplicateSelectedClipToOverlayTrack()
                }
                .disabled(editor.selectedClip == nil)

                Rectangle()
                    .fill(AppTheme.hairline)
                    .frame(width: 1, height: 18)
                    .padding(.horizontal, 4)

                timelineIconButton(systemImage: "trash", help: L10n.t("Delete", es: "Eliminar")) {
                    editor.deleteSelection()
                }
                .keyboardShortcut(.delete, modifiers: [])

                timelineIconButton(
                    systemImage: "arrow.uturn.backward",
                    help: L10n.t("Undo", es: "Deshacer")
                ) {
                    editor.undo()
                }
                .disabled(!editor.canUndo)
                .keyboardShortcut("z", modifiers: .command)

                timelineIconButton(
                    systemImage: "arrow.uturn.forward",
                    help: L10n.t("Redo", es: "Rehacer")
                ) {
                    editor.redo()
                }
                .disabled(!editor.canRedo)
                .keyboardShortcut("z", modifiers: [.command, .shift])
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
    }

    private func timelineIconButton(
        systemImage: String,
        help: String,
        highlighted: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(highlighted ? AppTheme.accent : AppTheme.onSurface.opacity(0.7))
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(highlighted ? AppTheme.accentSoft : Color.white.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(highlighted ? AppTheme.accent.opacity(0.5) : Color.clear, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var timelineZoomControls: some View {
        HStack(spacing: 8) {
            Button {
                timelineFocused = true
                editor.zoomTimeline(by: 0.8)
            } label: {
                Image(systemName: "minus.magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.onSurface.opacity(0.55))
            }
            .buttonStyle(.plain)
            .help(L10n.t("Zoom out timeline", es: "Alejar línea de tiempo"))
            .keyboardShortcut("-", modifiers: .command)

            Slider(
                value: Binding(
                    get: { editor.timelinePixelsPerSecond },
                    set: { editor.setTimelineZoom($0) }
                ),
                in: EditorSessionModel.minTimelineZoom...EditorSessionModel.maxTimelineZoom
            )
            .frame(width: 140)
            .tint(AppTheme.accent)
            .help(L10n.t("Timeline zoom", es: "Zoom de la línea de tiempo"))

            Button {
                timelineFocused = true
                editor.zoomTimeline(by: 1.25)
            } label: {
                Image(systemName: "plus.magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.onSurface.opacity(0.55))
            }
            .buttonStyle(.plain)
            .help(L10n.t("Zoom in timeline", es: "Acercar línea de tiempo"))
            .keyboardShortcut("=", modifiers: .command)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(Color.white.opacity(0.04))
        )
    }

    private func timeRuler(width: CGFloat) -> some View {
        Canvas { context, size in
            let seconds = Int(ceil(max(editor.duration, Double(width / pixelsPerSecond))))
            for s in 0...max(seconds, 1) {
                let x = CGFloat(s) * pixelsPerSecond
                let major = s % 5 == 0
                var path = Path()
                path.move(to: CGPoint(x: x, y: size.height - (major ? 10 : 5)))
                path.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(
                    path,
                    with: .color(AppTheme.onSurface.opacity(major ? 0.35 : 0.14)),
                    lineWidth: 1
                )
                if major {
                    context.draw(
                        Text("\(s)s")
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundStyle(AppTheme.onSurface.opacity(0.45)),
                        at: CGPoint(x: x + 3, y: 4)
                    )
                }
            }
        }
        .frame(width: width, height: rulerHeight)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0).onChanged { value in
                editor.pause()
                editor.seek(to: Double(value.location.x / pixelsPerSecond))
            }
        )
        .simultaneousGesture(
            SpatialTapGesture(count: 2).onEnded { event in
                editor.pause()
                editor.seek(to: Double(event.location.x / pixelsPerSecond))
                editor.addMarkerAtPlayhead()
            }
        )
    }

    private func timelineGrid(width: CGFloat, height: CGFloat) -> some View {
        Canvas { context, size in
            let seconds = Int(ceil(Double(width / pixelsPerSecond)))
            for s in 0...max(seconds, 1) {
                let x = CGFloat(s) * pixelsPerSecond
                var path = Path()
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(
                    path,
                    with: .color(Color.white.opacity(s % 5 == 0 ? 0.06 : 0.03)),
                    lineWidth: 1
                )
            }
        }
        .allowsHitTesting(false)
    }

    private var playheadLine: some View {
        let count = max(editor.visibleTracks.count, 1)
        let height = CGFloat(count) * trackHeight + max(0, CGFloat(count) - 1) * trackSpacing + laneVerticalPadding * 2
        return Rectangle()
            .fill(playheadColor)
            .frame(width: 1.5, height: height)
            .shadow(color: playheadColor.opacity(0.5), radius: 3)
            .offset(x: playheadX - 0.75, y: 0)
            .allowsHitTesting(false)
    }

    private func timeLabel(_ time: TimeInterval) -> String {
        let total = max(0, Int(time.rounded(.down)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

struct EditorChromeButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(AppTheme.onSurface.opacity(configuration.isPressed ? 0.55 : 0.85))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(AppTheme.surfaceHigh.opacity(configuration.isPressed ? 0.7 : 1))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(AppTheme.outline, lineWidth: 1)
            )
    }
}
