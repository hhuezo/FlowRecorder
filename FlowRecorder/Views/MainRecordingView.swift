import AppKit
import SwiftUI

struct MainRecordingView: View {
    @Bindable var session: AppSessionModel

    var body: some View {
        Group {
            if session.phase == .editing, let editor = session.editor {
                EditorWorkspaceView(session: session, editor: editor)
            } else {
                studioChrome
            }
        }
        .animation(.easeOut(duration: 0.2), value: session.showsPermissionsModal)
        .onAppear { session.bootstrap() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            session.handleAppBecameActive()
        }
    }

    private var studioChrome: some View {
        ZStack {
            HStack(spacing: 0) {
                StudioSidebar(session: session)
                    .frame(width: AppTheme.sidebarWidth)

                VStack(spacing: 0) {
                    StudioHeader(title: headerTitle) {
                        session.openPreferences()
                    }
                    mainStage
                        .background(AppTheme.background)
                    if showsFooter {
                        StudioFooter(session: session)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(AppTheme.background)

            if session.showsPermissionsModal {
                PermissionsModal(session: session)
                    .zIndex(50)
            }
        }
        .frame(minWidth: AppTheme.windowWidth, minHeight: AppTheme.windowHeight)
        .frame(idealWidth: AppTheme.windowWidth, idealHeight: AppTheme.windowHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
    }

    private var headerTitle: String {
        switch session.phase {
        case .recording: "FlowRecorder Studio"
        case .saved: "FlowRecorder Studio"
        default: "FlowRecorder Studio"
        }
    }

    private var showsFooter: Bool {
        session.phase == .configuring || session.phase == .idle
    }

    @ViewBuilder
    private var mainStage: some View {
        switch session.phase {
        case .countdown, .recording:
            // Countdown/HUD flotantes; el estudio queda minimizado.
            Color.clear
        case .saved(let url):
            SavedStage(session: session, url: url)
        case .editing:
            Color.clear
        case .idle, .configuring:
            switch session.section {
            case .videoSources, .permissions:
                // Permisos se muestra como modal encima; detrás dejamos Video Sources.
                VideoSourcesStage(session: session)
            case .audioInputs:
                AudioInputsStage(session: session)
            case .presets:
                PreferencesStage(session: session)
            case .recordings:
                RecordingsStage(session: session)
            }
        }
    }
}

// MARK: - Chrome

private struct StudioHeader: View {
    let title: String
    var onPreferences: () -> Void = {}

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .tracking(-0.2)
                .foregroundStyle(AppTheme.onSurface)
            Spacer()
            Button(action: onPreferences) {
                Image(systemName: "gearshape")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(AppTheme.onSurfaceVariant)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.white.opacity(0.06)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(L10n.t("Preferences", es: "Preferencias"))
        }
        .padding(.horizontal, 24)
        .frame(height: AppTheme.headerHeight)
        .background(AppTheme.background.opacity(0.88))
        .overlay(alignment: .bottom) {
            Rectangle().fill(AppTheme.outline.opacity(0.6)).frame(height: 1)
        }
    }
}

private struct StudioSidebar: View {
    @Bindable var session: AppSessionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            sidebarGroup(L10n.t("Setup", es: "Preparación")) {
                ForEach(StudioSection.allCases.filter(\.isSetupItem)) { item in
                    sidebarButton(item)
                }
            }

            sidebarGroup(L10n.t("System", es: "Sistema")) {
                sidebarButton(.permissions)
            }

            Spacer(minLength: 0)

            sidebarGroup(L10n.t("Library", es: "Biblioteca")) {
                sidebarButton(.recordings)
            }
        }
        .padding(.top, 18)
        .padding(.bottom, 20)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(AppTheme.surfaceLow.opacity(0.55))
        .overlay(alignment: .trailing) {
            Rectangle().fill(AppTheme.outline.opacity(0.7)).frame(width: 1)
        }
    }

    private func sidebarGroup(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(AppTheme.onSurfaceVariant)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
                .padding(.top, 10)
            content()
        }
    }

    private func sidebarButton(_ section: StudioSection) -> some View {
        let recordingLike: Bool = {
            if case .recording = session.phase { return true }
            if case .countdown = session.phase { return true }
            return false
        }()
        let selected = session.section == section && !recordingLike
        return Button {
            guard !recordingLike else { return }
            if section == .permissions {
                session.openPermissions()
            } else {
                session.section = section
                session.showsPermissionsModal = false
                session.phase = .configuring
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 16, weight: selected ? .semibold : .regular))
                    .symbolRenderingMode(selected ? .hierarchical : .monochrome)
                    .frame(width: 22)
                Text(section.title)
                    .font(.system(size: 14, weight: selected ? .semibold : .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? AppTheme.accent : AppTheme.onSurfaceVariant)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? AppTheme.accentSoft : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 8)
        }
        .buttonStyle(.plain)
        .disabled({
            if case .recording = session.phase { return true }
            if case .countdown = session.phase { return true }
            return false
        }())
        .opacity({
            let recordingLike: Bool = {
                if case .recording = session.phase { return true }
                if case .countdown = session.phase { return true }
                return false
            }()
            return recordingLike && section != session.section ? 0.45 : 1
        }())
    }
}

private struct StudioFooter: View {
    @Bindable var session: AppSessionModel

    var body: some View {
        HStack(spacing: 16) {
            if session.needsScreenPermissionUI {
                Button {
                    session.openPermissions()
                } label: {
                    Label(L10n.t("Review permissions", es: "Revisar permisos"), systemImage: "lock.shield")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AppTheme.warning)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 14) {
                shortcutHint("⌃⌘R", L10n.t("record", es: "grabar"))
                shortcutHint("⌃⌘P", L10n.t("pause", es: "pausa"))
                shortcutHint("Esc", L10n.t("cancels countdown", es: "cancela cuenta atrás"))
            }
            .opacity(0.72)

            Spacer(minLength: 8)

            Button(L10n.t("Cancel", es: "Cancelar")) {
                session.cancelToIdle()
            }
            .buttonStyle(GhostButtonStyle())

            Button {
                Task { await session.startRecording() }
            } label: {
                HStack(spacing: 10) {
                    TimelineView(.animation(minimumInterval: 0.8, paused: false)) { context in
                        let pulse = (sin(context.date.timeIntervalSinceReferenceDate * 4) + 1) * 0.5
                        Circle()
                            .fill(AppTheme.recordingRed)
                            .frame(width: 8, height: 8)
                            .shadow(color: AppTheme.recordingRed.opacity(0.55 + pulse * 0.35), radius: 4 + pulse * 3)
                    }
                    Text(L10n.t("Start Recording", es: "Iniciar grabación"))
                }
            }
            .buttonStyle(PrimaryActionButtonStyle())
            .disabled(!session.canStartRecording)
            .opacity(session.canStartRecording ? 1 : 0.45)
            .help("⌃⌘R")
        }
        .padding(.horizontal, 24)
        .frame(height: AppTheme.footerHeight)
        .background(AppTheme.surfaceLow.opacity(0.92))
        .overlay(alignment: .top) {
            Rectangle().fill(AppTheme.outline.opacity(0.7)).frame(height: 1)
        }
    }

    private func shortcutHint(_ keys: String, _ label: String) -> some View {
        HStack(spacing: 6) {
            Text(keys)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(AppTheme.onSurface.opacity(0.75))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(AppTheme.surfaceContainer)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(AppTheme.outline, lineWidth: 1)
                )
            Text(label)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(AppTheme.onSurfaceVariant)
        }
    }
}

// MARK: - Stages

private struct VideoSourcesStage: View {
    @Bindable var session: AppSessionModel

    private var sourceColumns: [GridItem] {
        [
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14),
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .center, spacing: 12) {
                    Text(L10n.t("Select the recording source", es: "Selecciona la fuente de grabación"))
                        .font(.system(size: 24, weight: .semibold))
                        .tracking(-0.3)
                        .foregroundStyle(AppTheme.onSurface)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if session.permissions.hasScreenAccess {
                        Button {
                            Task { await session.refreshCaptureSources() }
                        } label: {
                            Label(L10n.t("Refresh", es: "Actualizar"), systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(CompactGhostButtonStyle())
                    }
                }

                if let error = session.lastError, session.phase != .recording {
                    Text(error)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.warning)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                LazyVGrid(columns: sourceColumns, spacing: 14) {
                    ForEach(session.displays) { display in
                        SourceCard(
                            title: display.name,
                            subtitle: display.subtitle,
                            systemImage: "desktopcomputer",
                            selected: session.selectedSource == .display && session.selectedDisplayID == display.id,
                            enabled: true
                        ) {
                            session.selectDisplay(display)
                        }
                    }

                    SourceCard(
                        title: CaptureSourceKind.window.title,
                        subtitle: session.sourceSummary == "Aplicación" || session.selectedSource != .window
                            ? CaptureSourceKind.window.subtitle
                            : session.sourceSummary,
                        systemImage: CaptureSourceKind.window.systemImage,
                        selected: session.selectedSource == .window,
                        enabled: session.permissions.hasScreenAccess
                    ) {
                        session.selectWindowSource()
                    }

                    SourceCard(
                        title: CaptureSourceKind.region.title,
                        subtitle: session.selectedRegion?.subtitle ?? CaptureSourceKind.region.subtitle,
                        systemImage: CaptureSourceKind.region.systemImage,
                        selected: session.selectedSource == .region,
                        enabled: session.permissions.hasScreenAccess && !session.isSelectingRegion,
                        dashed: true
                    ) {
                        session.beginRegionSelection()
                    }
                }

                if session.selectedSource == .window {
                    WindowPickerCard(session: session)
                }

                if session.selectedSource == .region {
                    RegionPickerCard(session: session)
                }

                if session.displays.isEmpty && session.permissions.hasScreenAccess {
                    Text(L10n.t("No displays found. Tap Refresh or check permissions.", es: "No se detectaron pantallas. Pulsa Actualizar o revisa los permisos."))
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.onSurfaceVariant)
                }

                OutputSettingsCard(session: session)

                RecentRecordingsCard(session: session)
            }
            .padding(.horizontal, 32)
            .padding(.top, 28)
            .padding(.bottom, 40)
            .frame(maxWidth: AppTheme.studioContentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.automatic)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(AppTheme.background)
        .task {
            session.refreshRecordings()
            if session.permissions.hasScreenAccess {
                await session.refreshCaptureSources()
            }
        }
        .onAppear { session.refreshRecordings() }
    }
}

private struct RecentRecordingsCard: View {
    @Bindable var session: AppSessionModel

    private var recent: [RecordingItem] {
        Array(session.recordings.prefix(8))
    }

    private var recentColumns: [GridItem] {
        [
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                Text(L10n.t("Recent recordings", es: "Últimas grabaciones"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppTheme.onSurface)
                Spacer(minLength: 8)
                if !session.recordings.isEmpty {
                    Button {
                        session.section = .recordings
                        session.showsPermissionsModal = false
                        session.phase = .configuring
                    } label: {
                        Text(L10n.t("See all", es: "Ver todas"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(CompactGhostButtonStyle())
                }
            }

            if recent.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "video")
                        .font(.system(size: 18))
                        .foregroundStyle(AppTheme.onSurface.opacity(0.3))
                    Text(L10n.t("No recordings yet. They will show up here after you record.", es: "Aún no hay grabaciones. Aparecerán aquí cuando grabes."))
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.onSurface.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(AppTheme.surfaceHigh)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(AppTheme.outline, lineWidth: 1)
                )
            } else {
                LazyVGrid(columns: recentColumns, spacing: 14) {
                    ForEach(recent) { item in
                        recentRecordingCell(item)
                    }
                }
            }
        }
        .padding(.top, 8)
    }

    private func recentRecordingCell(_ item: RecordingItem) -> some View {
        Button {
            Task { await session.openEditor(for: item.url) }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ThumbnailView(url: item.url, maxPixelSize: 360)
                    .frame(maxWidth: .infinity)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipped()

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AppTheme.onSurface)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(item.dateLabel) · \(item.sizeLabel)")
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.onSurfaceVariant)
                        .lineLimit(1)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(AppTheme.surfaceHigh)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(AppTheme.outline, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(session.isBusy)
        .help(L10n.t("Open in editor", es: "Abrir en el editor"))
    }
}

private struct WindowPickerCard: View {
    @Bindable var session: AppSessionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.t("Apps and windows", es: "Aplicaciones y ventanas"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.onSurface)
                Spacer()
                Button {
                    Task { await session.refreshCaptureSources() }
                } label: {
                    Label(L10n.t("Refresh", es: "Actualizar"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(CompactGhostButtonStyle())
            }

            if session.applications.isEmpty && session.windows.isEmpty {
                Text(L10n.t("No capturable apps. Open an app and tap Refresh.", es: "No hay apps capturables. Abre una app y pulsa Actualizar."))
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.onSurfaceVariant)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(session.applications) { app in
                            pickerRow(
                                title: app.name,
                                subtitle: app.subtitle,
                                systemImage: "app.badge.checkmark",
                                selected: session.selectedAppBundleID == app.bundleIdentifier
                                    && session.selectedWindowID == nil
                            ) {
                                session.selectApp(app)
                            }
                        }

                        ForEach(session.windows) { window in
                            pickerRow(
                                title: window.displayTitle,
                                subtitle: window.subtitle,
                                systemImage: "macwindow",
                                selected: session.selectedWindowID == window.id
                            ) {
                                session.selectWindow(window)
                            }
                        }
                    }
                }
                .frame(maxHeight: 200)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(AppTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(AppTheme.outline, lineWidth: 1)
        )
    }

    private func pickerRow(
        title: String,
        subtitle: String,
        systemImage: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .foregroundStyle(selected ? AppTheme.accent : AppTheme.onSurface.opacity(0.45))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.onSurface)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.onSurface.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? AppTheme.accentSoft : Color.white.opacity(0.03))
            )
        }
        .buttonStyle(.plain)
    }
}

private struct RegionPickerCard: View {
    @Bindable var session: AppSessionModel

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(session.selectedRegion == nil ? L10n.t("No region selected", es: "Sin región seleccionada") : L10n.t("Region ready", es: "Región lista"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.onSurface)
                Text(
                    session.selectedRegion.map { "\($0.subtitle) en pantalla" }
                        ?? L10n.t("Move and resize the default frame", es: "Mueve y ajusta el marco por defecto")
                )
                .font(.system(size: 11))
                .foregroundStyle(AppTheme.onSurface.opacity(0.55))
            }
            Spacer()
            Button {
                session.beginRegionSelection()
            } label: {
                Label(
                    session.selectedRegion == nil ? L10n.t("Adjust region", es: "Ajustar región") : L10n.t("Move / resize", es: "Mover / redimensionar"),
                    systemImage: "crop"
                )
            }
            .buttonStyle(CompactGhostButtonStyle())
            .disabled(session.isSelectingRegion)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(AppTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(AppTheme.outline, lineWidth: 1)
        )
    }
}

private struct AudioInputsStage: View {
    @Bindable var session: AppSessionModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L10n.t("Audio Inputs", es: "Entradas de audio"))
                    .font(.system(size: 20, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(AppTheme.onSurface)

                VStack(alignment: .leading, spacing: 12) {
                    audioToggleRow(
                        title: L10n.t("Microphone", es: "Micrófono"),
                        subtitle: L10n.t("Record your voice with the capture", es: "Graba tu voz junto con la captura"),
                        systemImage: "mic.fill",
                        isOn: $session.includeMicrophone
                    )

                    if session.includeMicrophone {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.t("Device", es: "Dispositivo"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(AppTheme.onSurface.opacity(0.55))

                            if session.microphones.isEmpty {
                                Text(L10n.t("No microphones found.", es: "No se encontraron micrófonos."))
                                    .font(.system(size: 12))
                                    .foregroundStyle(AppTheme.warning)
                            } else {
                                Picker("", selection: Binding(
                                    get: { session.selectedMicrophoneID ?? "" },
                                    set: { session.selectedMicrophoneID = $0 }
                                )) {
                                    ForEach(session.microphones) { mic in
                                        Text(mic.name).tag(mic.id)
                                    }
                                }
                                .labelsHidden()
                                .controlSize(.small)
                            }

                            if !session.permissions.hasMicrophoneAccess {
                                Button(L10n.t("Allow microphone", es: "Permitir micrófono")) {
                                    Task { await session.toggleMicrophonePermission() }
                                }
                                .buttonStyle(CompactGhostButtonStyle())
                            }
                        }
                        .padding(.leading, 44)
                    }

                    Divider().overlay(AppTheme.hairline)

                    audioToggleRow(
                        title: L10n.t("System audio", es: "Audio del sistema"),
                        subtitle: L10n.t("Mac sound (apps, browser, etc.)", es: "Sonido de la Mac (apps, navegador, etc.)"),
                        systemImage: "speaker.wave.2.fill",
                        isOn: $session.includeSystemAudio
                    )

                    Divider().overlay(AppTheme.hairline)

                    audioToggleRow(
                        title: L10n.t("Webcam", es: "Webcam"),
                        subtitle: L10n.t("Record camera as picture-in-picture", es: "Graba la cámara como imagen en imagen"),
                        systemImage: "camera.fill",
                        isOn: $session.includeWebcam
                    )
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.03))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )

                Text(L10n.t("Audio is saved on separate tracks in the same .mov file.", es: "El audio se guarda en pistas separadas dentro del mismo archivo .mov."))
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.onSurface.opacity(0.45))
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AppTheme.background)
        .onAppear { session.refreshMicrophones() }
    }

    private func audioToggleRow(
        title: String,
        subtitle: String,
        systemImage: String,
        isOn: Binding<Bool>
    ) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 14))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(AppTheme.accentSoft)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AppTheme.onSurface)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.onSurface.opacity(0.5))
                }
            }
        }
        .toggleStyle(.switch)
        .tint(AppTheme.accent)
    }
}

private struct PreferencesStage: View {
    @Bindable var session: AppSessionModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L10n.t("Preferences", es: "Preferencias"))
                    .font(.system(size: 20, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(AppTheme.onSurface)

                if let error = session.lastError {
                    Text(error)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.warning)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }

                prefsCard(title: L10n.t("Language", es: "Idioma"), systemImage: "globe") {
                    Picker(L10n.t("Language", es: "Idioma"), selection: $session.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.pickerLabel).tag(lang)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Text(L10n.t("Default is English. Choose Español anytime.", es: "El idioma predeterminado es inglés. Puedes elegir Español cuando quieras."))
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.onSurface.opacity(0.5))
                }

                prefsCard(title: L10n.t("Output", es: "Salida"), systemImage: "folder") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(session.preferences.outputFolderDisplayPath)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(AppTheme.onSurface.opacity(0.75))
                            .lineLimit(2)
                            .textSelection(.enabled)

                        HStack(spacing: 10) {
                            Button(L10n.t("Choose folder…", es: "Elegir carpeta…")) {
                                session.chooseOutputFolder()
                            }
                            .buttonStyle(CompactGhostButtonStyle())

                            Button(L10n.t("Reset", es: "Restablecer")) {
                                session.resetOutputFolder()
                            }
                            .buttonStyle(CompactGhostButtonStyle())

                            Button(L10n.t("Reveal in Finder", es: "Abrir en Finder")) {
                                RecordingsLibrary.openFolder(session.preferences.outputFolderURL)
                            }
                            .buttonStyle(CompactGhostButtonStyle())
                        }
                    }
                }

                prefsCard(title: L10n.t("Countdown", es: "Cuenta atrás"), systemImage: "timer") {
                    Picker(L10n.t("Countdown", es: "Cuenta atrás"), selection: $session.countdown) {
                        ForEach(CountdownOption.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                prefsCard(title: L10n.t("Default quality", es: "Calidad por defecto"), systemImage: "slider.horizontal.3") {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.t("Resolution", es: "Resolución"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(AppTheme.onSurface.opacity(0.55))
                            Picker("", selection: $session.resolution) {
                                ForEach(OutputResolution.allCases) { item in
                                    Text(item.label).tag(item)
                                }
                            }
                            .labelsHidden()
                        }
                        .frame(maxWidth: .infinity)

                        VStack(alignment: .leading, spacing: 6) {
                            Text("FPS")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(AppTheme.onSurface.opacity(0.55))
                            Picker("", selection: $session.framerate) {
                                ForEach(OutputFramerate.allCases) { item in
                                    Text(item.label).tag(item)
                                }
                            }
                            .labelsHidden()
                        }
                        .frame(maxWidth: .infinity)
                    }
                }

                prefsCard(title: L10n.t("Default audio", es: "Audio por defecto"), systemImage: "waveform") {
                    Toggle(L10n.t("Include microphone", es: "Incluir micrófono"), isOn: $session.includeMicrophone)
                        .toggleStyle(.switch)
                        .tint(AppTheme.accent)
                    Toggle(L10n.t("Include system audio", es: "Incluir audio del sistema"), isOn: $session.includeSystemAudio)
                        .toggleStyle(.switch)
                        .tint(AppTheme.accent)
                }

                prefsCard(title: L10n.t("Webcam", es: "Webcam"), systemImage: "camera.fill") {
                    Toggle(L10n.t("Include webcam (PIP)", es: "Incluir webcam (PIP)"), isOn: $session.includeWebcam)
                        .toggleStyle(.switch)
                        .tint(AppTheme.accent)
                    if session.includeWebcam {
                        Picker(L10n.t("Corner", es: "Esquina"), selection: Binding(
                            get: { session.preferences.webcamCorner },
                            set: { session.preferences.webcamCorner = $0 }
                        )) {
                            ForEach(WebcamCorner.allCases) { corner in
                                Text(corner.label).tag(corner)
                            }
                        }
                    }
                    Toggle(L10n.t("Auto proxies for long projects", es: "Proxies automáticos en proyectos largos"), isOn: Binding(
                        get: { session.preferences.useProxiesWhenLong },
                        set: { session.preferences.useProxiesWhenLong = $0 }
                    ))
                    .toggleStyle(.switch)
                    .tint(AppTheme.accent)
                }

                Text(L10n.t("Changes are saved automatically and used for the next recording.", es: "Los cambios se guardan solos y se usan en la próxima grabación."))
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.onSurface.opacity(0.45))
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.automatic)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AppTheme.background)
    }

    private func prefsCard<Content: View>(
        title: String,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.onSurface)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(AppTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(AppTheme.outline, lineWidth: 1)
        )
    }
}

private struct RecordingsStage: View {
    @Bindable var session: AppSessionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L10n.t("Recordings", es: "Grabaciones"))
                    .font(.system(size: 20, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(AppTheme.onSurface)
                Spacer()
                Button {
                    session.refreshRecordings()
                } label: {
                    Label(L10n.t("Refresh", es: "Actualizar"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(CompactGhostButtonStyle())

                Button {
                    RecordingsLibrary.openFolder(session.preferences.outputFolderURL)
                } label: {
                    Label(L10n.t("Folder", es: "Carpeta"), systemImage: "folder")
                }
                .buttonStyle(CompactGhostButtonStyle())

                Button {
                    session.openProjectPackage()
                } label: {
                    Label(L10n.t("Open package", es: "Abrir paquete"), systemImage: "shippingbox")
                }
                .buttonStyle(CompactGhostButtonStyle())
            }

            Text(session.preferences.outputFolderDisplayPath)
                .font(.system(size: 11))
                .foregroundStyle(AppTheme.onSurface.opacity(0.45))

            if let error = session.lastError, session.section == .recordings {
                Text(error)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.warning)
            }

            if session.recordings.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "film")
                        .font(.system(size: 28))
                        .foregroundStyle(AppTheme.onSurface.opacity(0.35))
                    Text(L10n.t("No recordings yet", es: "Aún no hay grabaciones"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppTheme.onSurface)
                    Text(L10n.t("When you record, files will appear here.", es: "Cuando grabes, los archivos aparecerán aquí."))
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.onSurfaceVariant)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(session.recordings) { item in
                            recordingRow(item)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AppTheme.background)
        .onAppear { session.refreshRecordings() }
    }

    private func recordingRow(_ item: RecordingItem) -> some View {
        HStack(spacing: 12) {
            ThumbnailView(url: item.url, maxPixelSize: 160, placeholderSystemImage: "video.fill")
                .frame(width: 72, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(AppTheme.outline, lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.onSurface)
                    .lineLimit(1)
                Text("\(item.dateLabel) · \(item.sizeLabel)")
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.onSurface.opacity(0.55))
            }

            Spacer()

            Button(L10n.t("Edit", es: "Editar")) {
                Task { await session.openEditor(for: item.url) }
            }
            .buttonStyle(CompactGhostButtonStyle())
            .disabled(session.isBusy)

            Button(L10n.t("Open", es: "Abrir")) {
                RecordingsLibrary.open(item.url)
            }
            .buttonStyle(CompactGhostButtonStyle())

            Button("Finder") {
                RecordingsLibrary.reveal(item.url)
            }
            .buttonStyle(CompactGhostButtonStyle())

            Button {
                session.deleteRecording(item)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(CompactGhostButtonStyle())
            .help(L10n.t("Move to Trash", es: "Mover a la papelera"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(AppTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(AppTheme.outline, lineWidth: 1)
        )
    }
}

private struct RecordingStage: View {
    @Bindable var session: AppSessionModel
    @State private var pulse = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            VStack(spacing: 28) {
                ZStack {
                    Circle()
                        .fill(AppTheme.recordingRed.opacity(0.12))
                        .frame(width: 110, height: 110)
                        .scaleEffect(pulse ? 1.06 : 0.94)
                    Circle()
                        .fill(AppTheme.recordingRed)
                        .frame(width: 20, height: 20)
                }

                VStack(spacing: 8) {
                    Text(L10n.t("Recording", es: "Grabando"))
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(AppTheme.onSurface)
                    Text(elapsedLabel(at: context.date))
                        .font(.system(size: 22, weight: .medium, design: .monospaced))
                        .foregroundStyle(AppTheme.onSurface)
                    Text(session.selectedDisplay.map { "\($0.name) · \($0.subtitle)" } ?? L10n.t("Display", es: "Pantalla"))
                        .font(.system(size: 13))
                        .foregroundStyle(AppTheme.onSurfaceVariant)
                }

                Button {
                    Task { await session.stopRecording() }
                } label: {
                    Label(session.isBusy ? L10n.t("Saving…", es: "Guardando…") : L10n.t("Stop", es: "Detener"), systemImage: "stop.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 8)
                }
                .buttonStyle(PrimaryActionButtonStyle(fill: AppTheme.recordingRed, foreground: .white))
                .disabled(session.isBusy)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(AppTheme.background)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }

    private func elapsedLabel(at date: Date) -> String {
        guard let started = session.recordingStartedAt else { return "00:00" }
        let seconds = max(0, Int(date.timeIntervalSince(started)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

private struct SavedStage: View {
    @Bindable var session: AppSessionModel
    let url: URL

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(AppTheme.success)

            VStack(spacing: 8) {
                Text(L10n.t("Recording ready", es: "Grabación lista"))
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(AppTheme.onSurface)
                Text(url.lastPathComponent)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(AppTheme.onSurfaceVariant)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(AppTheme.surfaceHigh, in: Capsule())
                    .textSelection(.enabled)
                Text(url.deletingLastPathComponent().path)
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.onSurface.opacity(0.45))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 12) {
                Button {
                    session.revealInFinder(url)
                } label: {
                    Label(L10n.t("Show in Finder", es: "Mostrar en Finder"), systemImage: "folder")
                }
                .buttonStyle(GhostButtonStyle())

                Button {
                    Task { await session.openEditor(for: url) }
                } label: {
                    Label(L10n.t("Edit", es: "Editar"), systemImage: "slider.horizontal.3")
                }
                .buttonStyle(PrimaryActionButtonStyle())
                .disabled(session.isBusy)

                Button {
                    session.newRecording()
                } label: {
                    Label(L10n.t("New recording", es: "Nueva grabación"), systemImage: "plus")
                }
                .buttonStyle(GhostButtonStyle())
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.background)
    }
}

// MARK: - Cards

private struct SourceCard: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let selected: Bool
    var enabled: Bool = true
    var dashed: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(selected ? AppTheme.accent : AppTheme.onSurfaceVariant)
                    .frame(width: 36, height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(selected ? AppTheme.accentSoft : AppTheme.surfaceHighest.opacity(0.55))
                    )

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppTheme.onSurface.opacity(enabled ? 1 : 0.45))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(subtitle)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(AppTheme.onSurfaceVariant.opacity(enabled ? 1 : 0.5))
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(AppTheme.accent)
                        .symbolRenderingMode(.hierarchical)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? AppTheme.accentSoft.opacity(0.65) : AppTheme.surfaceHigh)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        selected ? AppTheme.accent : AppTheme.outline,
                        style: StrokeStyle(lineWidth: selected ? 2 : 1, dash: dashed && !selected ? [5, 4] : [])
                    )
            )
            .opacity(enabled ? 1 : 0.7)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

private struct OutputSettingsCard: View {
    @Bindable var session: AppSessionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(AppTheme.onSurfaceVariant)
                Text(L10n.t("Output settings", es: "Ajustes de salida"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.onSurface)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(AppTheme.surfaceLow)

            HStack(alignment: .top, spacing: 0) {
                bentoColumn(
                    title: L10n.t("Resolution", es: "Resolución"),
                    subtitle: L10n.t("Output scale", es: "Escala de salida")
                ) {
                    Picker("", selection: $session.resolution) {
                        ForEach(OutputResolution.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Rectangle()
                    .fill(AppTheme.outline)
                    .frame(width: 1)
                    .padding(.vertical, 8)

                bentoColumn(
                    title: L10n.t("Frame rate", es: "Fotogramas"),
                    subtitle: L10n.t("Capture FPS", es: "FPS de captura")
                ) {
                    Picker("", selection: $session.framerate) {
                        ForEach(OutputFramerate.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Rectangle()
                    .fill(AppTheme.outline)
                    .frame(width: 1)
                    .padding(.vertical, 8)

                bentoColumn(
                    title: L10n.t("Countdown", es: "Cuenta atrás"),
                    subtitle: L10n.t("Before recording", es: "Antes de grabar")
                ) {
                    Picker("", selection: $session.countdown) {
                        ForEach(CountdownOption.allCases) { item in
                            Text(item == .off ? "Off" : "\(item.rawValue)s").tag(item)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(AppTheme.surfaceContainer)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(AppTheme.outline, lineWidth: 1)
        )
    }

    private func bentoColumn<Content: View>(
        title: String,
        subtitle: String,
        @ViewBuilder control: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(AppTheme.onSurface)
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(AppTheme.onSurfaceVariant)
                .padding(.bottom, 10)
            control()
                .controlSize(.regular)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SettingsPanel<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            content()
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: AppTheme.radius, style: .continuous)
                .fill(Color.white.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.radius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }
}

// MARK: - Buttons

private struct PrimaryActionButtonStyle: ButtonStyle {
    var fill: Color = AppTheme.accent
    var foreground: Color = AppTheme.onAccent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .bold))
            .tracking(0.4)
            .textCase(.uppercase)
            .foregroundStyle(foreground)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(fill.opacity(configuration.isPressed ? 0.88 : 1))
            )
            .shadow(color: AppTheme.accentGlow, radius: configuration.isPressed ? 8 : 14, y: 2)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

private struct GhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .bold))
            .tracking(0.5)
            .textCase(.uppercase)
            .foregroundStyle(AppTheme.onSurface)
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.10 : 0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(AppTheme.outlineStrong, lineWidth: 1)
            )
    }
}

private struct CompactGhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(AppTheme.onSurface.opacity(0.8))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.10 : 0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(AppTheme.outline, lineWidth: 1)
            )
    }
}
