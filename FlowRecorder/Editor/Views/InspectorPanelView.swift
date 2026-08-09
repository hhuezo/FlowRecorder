import AppKit
import SwiftUI

struct InspectorPanelView: View {
    @Bindable var editor: EditorSessionModel

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if editor.selectedTool != .select {
                        toolOptionsSection
                    }

                    if let error = editor.lastError {
                        Text(error)
                            .font(.system(size: 11))
                            .foregroundStyle(AppTheme.recordingRed)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let url = editor.lastExportURL {
                        Text(L10n.tf("Exported: %@", es: "Exportado: %@", url.lastPathComponent))
                            .font(.system(size: 11))
                            .foregroundStyle(AppTheme.success)
                            .textSelection(.enabled)
                    }
                }
                .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            toolsRail
        }
        .background(AppTheme.sidebar)
    }

    private var toolsRail: some View {
        VStack(spacing: 8) {
            ForEach(EditorTool.paletteTools) { tool in
                Button {
                    editor.selectedTool = tool
                    if tool == .zoom {
                        editor.ensureZoomSelection()
                    }
                    if tool == .speed || tool == .volume, editor.selectedClipID == nil {
                        editor.selectedClipID = editor.project.visibleTracks.flatMap(\.clips).first?.id
                    }
                    if tool == .volume, editor.selectedTrackID == nil {
                        editor.selectedTrackID = editor.selectedTrack?.id
                            ?? editor.project.visibleTracks.first?.id
                    }
                } label: {
                    Image(systemName: tool.systemImage)
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 34, height: 34)
                        .foregroundStyle(editor.selectedTool == tool ? AppTheme.accent : AppTheme.onSurface.opacity(0.7))
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(editor.selectedTool == tool ? AppTheme.accentSoft : AppTheme.surfaceLow)
                        )
                }
                .buttonStyle(.plain)
                .help(tool.label)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 8)
        .frame(width: 50)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(AppTheme.surface.opacity(0.55))
        .overlay(alignment: .leading) {
            Rectangle().fill(AppTheme.hairline).frame(width: 1)
        }
    }

    @ViewBuilder
    private var toolOptionsSection: some View {
        inspectorCard(editor.selectedTool.optionsTitle) {
            switch editor.selectedTool {
            case .select:
                EmptyView()
            case .shapes:
                shapesToolOptions
            case .text:
                textToolOptions
            case .blur:
                blurToolOptions
            case .zoom:
                zoomToolOptions
            case .speed:
                clipSpeedOptions
            case .volume:
                volumeToolOptions
            case .titles:
                titlesToolOptions
            case .markers:
                markersToolOptions
            case .transitions:
                transitionsToolOptions
            case .captions:
                captionsToolOptions
            }
        }
    }

    // MARK: - Shapes (filled annotations with optional text)

    @ViewBuilder
    private var shapesToolOptions: some View {
        Text(L10n.t("Type", es: "Tipo").uppercased())
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(AppTheme.onSurface.opacity(0.4))

        LazyVGrid(columns: [GridItem(.adaptive(minimum: 36), spacing: 8)], spacing: 8) {
            ForEach(CalloutKind.strokeStyles) { kind in
                Button {
                    editor.pendingCalloutKind = kind
                    if let callout = editor.selectedCallout, callout.kind.isStrokeStyle {
                        editor.updateSelectedCallout { $0.kind = kind }
                    }
                } label: {
                    Image(systemName: kind.systemImage)
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 36, height: 36)
                        .foregroundStyle(editor.pendingCalloutKind == kind ? AppTheme.accent : AppTheme.onSurface.opacity(0.7))
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(editor.pendingCalloutKind == kind ? AppTheme.accentSoft : AppTheme.surfaceLow)
                        )
                }
                .buttonStyle(.plain)
                .help(kind.label)
            }
        }

        Button {
            editor.addCallout(editor.pendingCalloutKind)
        } label: {
            Label(L10n.t("Add at playhead", es: "Añadir en el playhead"), systemImage: "plus")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(EditorChromeButtonStyle())

        if let callout = editor.selectedCallout, callout.kind.isStrokeStyle {
            Divider().overlay(AppTheme.outline)
            calloutTimingControls(callout)

            TextField(L10n.t("Text", es: "Texto"), text: Binding(
                get: { callout.text },
                set: { text in editor.updateSelectedCallout { $0.text = text } }
            ))
            .textFieldStyle(.roundedBorder)

            Picker(L10n.t("Font", es: "Fuente"), selection: Binding(
                get: { callout.fontStyle },
                set: { style in editor.updateSelectedCallout { $0.fontStyle = style } }
            )) {
                ForEach(OverlayTextFont.allCases) { style in
                    Text(style.label).tag(style)
                }
            }

            labeledSlider(title: L10n.t("Size", es: "Tamaño"), value: callout.fontSize, range: 12...96) { value in
                editor.updateSelectedCallout { $0.fontSize = value }
            }

            colorRow(
                title: L10n.t("Text color", es: "Color de texto"),
                hex: callout.textColorHex
            ) { hex in
                editor.updateSelectedCallout { $0.textColorHex = hex }
            }

            Text(L10n.t("Alignment", es: "Alineación"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AppTheme.onSurface.opacity(0.7))

            HStack(spacing: 6) {
                ForEach(OverlayTextAlignment.allCases) { alignment in
                    Button {
                        editor.updateSelectedCallout { $0.textAlignment = alignment }
                    } label: {
                        Image(systemName: alignment.systemImage)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .foregroundStyle(callout.textAlignment == alignment ? AppTheme.accent : AppTheme.onSurface.opacity(0.7))
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(callout.textAlignment == alignment ? AppTheme.accentSoft : AppTheme.surfaceLow)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(alignment.label)
                }
            }

            Toggle(L10n.t("Fill", es: "Relleno"), isOn: Binding(
                get: { callout.fillEnabled },
                set: { value in editor.updateSelectedCallout { $0.fillEnabled = value } }
            ))

            if callout.fillEnabled {
                colorRow(
                    title: L10n.t("Fill color", es: "Color de relleno"),
                    hex: callout.colorHex
                ) { hex in
                    editor.updateSelectedCallout { $0.colorHex = hex }
                }
            }

            Toggle(L10n.t("Border", es: "Borde"), isOn: Binding(
                get: { callout.strokeEnabled },
                set: { value in editor.updateSelectedCallout { $0.strokeEnabled = value } }
            ))

            if callout.strokeEnabled {
                colorRow(
                    title: L10n.t("Border color", es: "Color de borde"),
                    hex: callout.strokeColorHex
                ) { hex in
                    editor.updateSelectedCallout { $0.strokeColorHex = hex }
                }
                labeledSlider(title: L10n.t("Border width", es: "Grosor"), value: callout.lineWidth, range: 1...12) { value in
                    editor.updateSelectedCallout { $0.lineWidth = value }
                }
            }

            if callout.kind == .arrow {
                labeledSlider(
                    title: L10n.t("Rotation", es: "Rotación"),
                    value: callout.rotationDegrees,
                    range: 0...360
                ) { value in
                    editor.updateSelectedCallout { $0.rotationDegrees = value }
                }

                HStack(spacing: 6) {
                    Button {
                        editor.updateSelectedCallout {
                            $0.rotationDegrees = ($0.rotationDegrees - 90).truncatingRemainder(dividingBy: 360)
                            if $0.rotationDegrees < 0 { $0.rotationDegrees += 360 }
                        }
                    } label: {
                        Label(L10n.t("-90°", es: "-90°"), systemImage: "rotate.left")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(EditorChromeButtonStyle())

                    Button {
                        editor.updateSelectedCallout {
                            $0.rotationDegrees = ($0.rotationDegrees + 90).truncatingRemainder(dividingBy: 360)
                        }
                    } label: {
                        Label(L10n.t("+90°", es: "+90°"), systemImage: "rotate.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(EditorChromeButtonStyle())
                }
            }

            Button(L10n.t("Delete shape", es: "Eliminar forma"), role: .destructive) {
                editor.deleteSelectedCallout()
            }
        }
    }

    private func colorRow(title: String, hex: String, onChange: @escaping (String) -> Void) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AppTheme.onSurface.opacity(0.7))
            Spacer()
            ColorPicker(
                "",
                selection: Binding(
                    get: { Color(cgColor: EditorColor.cgColor(hex: hex)) },
                    set: { color in
                        let ns = NSColor(color)
                        if let rgb = ns.usingColorSpace(.sRGB) {
                            onChange(EditorColor.hex(from: rgb.cgColor))
                        }
                    }
                ),
                supportsOpacity: false
            )
            .labelsHidden()
            .frame(width: 36, height: 22)
        }
    }

    // MARK: - Text

    @ViewBuilder
    private var textToolOptions: some View {
        Button {
            editor.addCallout(.text)
        } label: {
            Label(L10n.t("Add text at playhead", es: "Añadir texto en el playhead"), systemImage: "plus")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(EditorChromeButtonStyle())

        if let callout = editor.selectedCallout, callout.kind == .text {
            Divider().overlay(AppTheme.outline)

            TextField(L10n.t("Text", es: "Texto"), text: Binding(
                get: { callout.text },
                set: { text in editor.updateSelectedCallout { $0.text = text } }
            ))
            .textFieldStyle(.roundedBorder)

            Picker(L10n.t("Font", es: "Fuente"), selection: Binding(
                get: { callout.fontStyle },
                set: { style in editor.updateSelectedCallout { $0.fontStyle = style } }
            )) {
                ForEach(OverlayTextFont.allCases) { style in
                    Text(style.label).tag(style)
                }
            }

            labeledSlider(title: L10n.t("Size", es: "Tamaño"), value: callout.fontSize, range: 12...96) { value in
                editor.updateSelectedCallout { $0.fontSize = value }
            }

            HStack {
                Text(L10n.t("Color", es: "Color"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.onSurface.opacity(0.7))
                Spacer()
                ColorPicker(
                    "",
                    selection: Binding(
                        get: { Color(cgColor: EditorColor.cgColor(hex: callout.colorHex)) },
                        set: { color in
                            #if canImport(AppKit)
                            let ns = NSColor(color)
                            if let rgb = ns.usingColorSpace(.sRGB) {
                                editor.updateSelectedCallout {
                                    $0.colorHex = EditorColor.hex(from: rgb.cgColor)
                                }
                            }
                            #endif
                        }
                    ),
                    supportsOpacity: false
                )
                .labelsHidden()
                .frame(width: 36, height: 22)
            }

            Text(L10n.t("Alignment", es: "Alineación"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AppTheme.onSurface.opacity(0.7))

            HStack(spacing: 6) {
                ForEach(OverlayTextAlignment.allCases) { alignment in
                    Button {
                        editor.updateSelectedCallout { $0.textAlignment = alignment }
                    } label: {
                        Image(systemName: alignment.systemImage)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .foregroundStyle(callout.textAlignment == alignment ? AppTheme.accent : AppTheme.onSurface.opacity(0.7))
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(callout.textAlignment == alignment ? AppTheme.accentSoft : AppTheme.surfaceLow)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(alignment.label)
                }
            }

            Toggle(L10n.t("Outline", es: "Trazo"), isOn: Binding(
                get: { callout.strokeEnabled },
                set: { value in editor.updateSelectedCallout { $0.strokeEnabled = value } }
            ))

            if callout.strokeEnabled {
                HStack {
                    Text(L10n.t("Outline color", es: "Color de trazo"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.onSurface.opacity(0.7))
                    Spacer()
                    ColorPicker(
                        "",
                        selection: Binding(
                            get: { Color(cgColor: EditorColor.cgColor(hex: callout.strokeColorHex)) },
                            set: { color in
                                let ns = NSColor(color)
                                if let rgb = ns.usingColorSpace(.sRGB) {
                                    editor.updateSelectedCallout {
                                        $0.strokeColorHex = EditorColor.hex(from: rgb.cgColor)
                                    }
                                }
                            }
                        ),
                        supportsOpacity: false
                    )
                    .labelsHidden()
                    .frame(width: 36, height: 22)
                }
            }

            calloutTimingControls(callout)

            Button(L10n.t("Delete text", es: "Eliminar texto"), role: .destructive) {
                editor.deleteSelectedCallout()
            }
        }
    }

    // MARK: - Blur

    @ViewBuilder
    private var blurToolOptions: some View {
        Text(L10n.t(
            "Click the preview to place a privacy blur. Drag to resize.",
            es: "Haz clic en el preview para colocar un desenfoque de privacidad. Arrastra para redimensionar."
        ))
        .font(.system(size: 11))
        .foregroundStyle(AppTheme.onSurface.opacity(0.6))
        .fixedSize(horizontal: false, vertical: true)

        Button {
            editor.addCallout(.blur)
        } label: {
            Label(L10n.t("Add blur at playhead", es: "Añadir desenfoque en el playhead"), systemImage: "plus")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(EditorChromeButtonStyle())

        if let callout = editor.selectedCallout, callout.kind == .blur {
            Divider().overlay(AppTheme.outline)
            calloutTimingControls(callout)
            labeledSlider(
                title: L10n.t("Blur radius", es: "Radio de desenfoque"),
                value: callout.blurRadius,
                range: 4...40
            ) { value in
                editor.updateSelectedCallout { $0.blurRadius = value }
            }
            Button(L10n.t("Delete blur", es: "Eliminar desenfoque"), role: .destructive) {
                editor.deleteSelectedCallout()
            }
        }
    }

    // MARK: - Titles

    @ViewBuilder
    private var titlesToolOptions: some View {
        Text(L10n.t(
            "Write your text, then insert. Intro/outro text stays editable on the canvas.",
            es: "Escribe el texto y luego inserta. En intro/outro el texto se puede editar en el canvas."
        ))
        .font(.system(size: 11))
        .foregroundStyle(AppTheme.onSurface.opacity(0.6))
        .fixedSize(horizontal: false, vertical: true)

        TextField(
            L10n.t("Title", es: "Título"),
            text: $editor.draftTitleText
        )
        .textFieldStyle(.roundedBorder)

        TextField(
            L10n.t("Subtitle (optional)", es: "Subtítulo (opcional)"),
            text: $editor.draftSubtitleText
        )
        .textFieldStyle(.roundedBorder)

        colorRow(
            title: L10n.t("Background color", es: "Color de fondo"),
            hex: editor.draftTitleBackgroundHex
        ) { hex in
            editor.draftTitleBackgroundHex = hex
            editor.clearTitleBackgroundImage()
        }

        if let path = editor.draftTitleBackgroundImagePath {
            Text(URL(fileURLWithPath: path).lastPathComponent)
                .font(.system(size: 11))
                .foregroundStyle(AppTheme.onSurface.opacity(0.7))
                .lineLimit(1)
                .truncationMode(.middle)
            Button(L10n.t("Remove background image", es: "Quitar imagen de fondo")) {
                editor.clearTitleBackgroundImage()
            }
            .buttonStyle(EditorChromeButtonStyle())
        } else {
            Button {
                editor.pickTitleBackgroundImage()
            } label: {
                Label(L10n.t("Background image…", es: "Imagen de fondo…"), systemImage: "photo")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(EditorChromeButtonStyle())
        }

        ForEach(TitleCardKind.allCases) { kind in
            Button {
                editor.insertTitleCard(kind: kind)
            } label: {
                Label(kind.label, systemImage: "text.below.photo")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(EditorChromeButtonStyle())
        }

        Divider().overlay(AppTheme.outline)

        Text(L10n.t("Cursor clicks", es: "Clics del cursor").uppercased())
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(AppTheme.onSurface.opacity(0.4))

        Toggle(L10n.t("Show click ripple", es: "Mostrar ripple al clic"), isOn: Binding(
            get: { editor.project.cursorEffect.showClickRipple },
            set: { value in editor.updateCursorEffect { $0.showClickRipple = value } }
        ))
        Toggle(L10n.t("Play click sound", es: "Sonido de clic"), isOn: Binding(
            get: { editor.project.cursorEffect.playClickSound },
            set: { value in editor.updateCursorEffect { $0.playClickSound = value } }
        ))
        labeledSlider(
            title: L10n.t("Ripple scale", es: "Escala del ripple"),
            value: editor.project.cursorEffect.rippleScale,
            range: 2...12
        ) { value in
            editor.updateCursorEffect { $0.rippleScale = value }
        }
        labeledSlider(
            title: L10n.t("Ripple duration", es: "Duración del ripple"),
            value: editor.project.cursorEffect.rippleDuration,
            range: 0.15...1.2
        ) { value in
            editor.updateCursorEffect { $0.rippleDuration = value }
        }
    }

    // MARK: - Markers

    @ViewBuilder
    private var markersToolOptions: some View {
        Button {
            editor.addMarkerAtPlayhead()
        } label: {
            Label(L10n.t("Add marker at playhead", es: "Añadir marcador en el playhead"), systemImage: "bookmark")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(EditorChromeButtonStyle())

        if !editor.project.markers.isEmpty {
            Divider().overlay(AppTheme.outline)
            ForEach(editor.project.markers) { marker in
                HStack(spacing: 6) {
                    Button {
                        editor.seek(to: marker.time)
                        editor.pause()
                    } label: {
                        Text(String(format: "%.1fs", marker.time))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(AppTheme.accent)
                    }
                    .buttonStyle(.plain)

                    TextField("", text: Binding(
                        get: { marker.title },
                        set: { text in editor.updateMarker(marker.id) { $0.title = text } }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))

                    Button {
                        editor.deleteMarker(marker.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 10))
                            .foregroundStyle(AppTheme.recordingRed.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                }
            }

            Button {
                let text = editor.youtubeChaptersText()
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Label(L10n.t("Copy YouTube chapters", es: "Copiar capítulos de YouTube"), systemImage: "doc.on.doc")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(EditorChromeButtonStyle())
        }
    }

    // MARK: - Captions

    @ViewBuilder
    private var captionsToolOptions: some View {
        Text(L10n.tf(
            "%d captions",
            es: "%d subtítulos",
            editor.project.captions.count
        ))
        .font(.system(size: 11))
        .foregroundStyle(AppTheme.onSurface.opacity(0.6))

        Button {
            Task { await editor.generateCaptions() }
        } label: {
            Label(L10n.t("Generate from mic audio", es: "Generar desde audio del mic"), systemImage: "waveform.badge.mic")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(EditorChromeButtonStyle())

        Button {
            editor.clearCaptions()
        } label: {
            Label(L10n.t("Clear captions", es: "Borrar subtítulos"), systemImage: "trash")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(EditorChromeButtonStyle())
        .disabled(editor.project.captions.isEmpty)

        Toggle(L10n.t("Burn-in on export", es: "Quemar en exportación"), isOn: Binding(
            get: { editor.project.exportSettings.burnInCaptions },
            set: { value in editor.updateExportSettings { $0.burnInCaptions = value } }
        ))
        Toggle(L10n.t("Write .srt file", es: "Escribir archivo .srt"), isOn: Binding(
            get: { editor.project.exportSettings.writeSRT },
            set: { value in editor.updateExportSettings { $0.writeSRT = value } }
        ))

        Divider().overlay(AppTheme.outline)

        if let clip = editor.selectedClip {
            Toggle(L10n.t("Chroma key (green screen)", es: "Chroma key (pantalla verde)"), isOn: Binding(
                get: { clip.chromaKeyEnabled },
                set: { value in editor.setSelectedClipChroma(enabled: value) }
            ))
            if clip.chromaKeyEnabled {
                colorRow(title: L10n.t("Key color", es: "Color clave"), hex: clip.chromaKeyHex) { hex in
                    editor.setSelectedClipChroma(enabled: true, hex: hex)
                }
                labeledSlider(
                    title: L10n.t("Tolerance", es: "Tolerancia"),
                    value: clip.chromaTolerance,
                    range: 0.05...0.6
                ) { value in
                    editor.setSelectedClipChroma(enabled: true, tolerance: value)
                }
            }

            Button {
                editor.syncSelectedClipAudioToPrimary()
            } label: {
                Label(L10n.t("Sync clip to primary", es: "Sincronizar clip con principal"), systemImage: "arrow.left.and.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(EditorChromeButtonStyle())
        }

        Button {
            Task { await editor.freezeFrameAtPlayhead() }
        } label: {
            Label(L10n.t("Freeze frame at playhead", es: "Congelar fotograma"), systemImage: "snowflake")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(EditorChromeButtonStyle())
    }

    // MARK: - Zoom

    @ViewBuilder
    private var zoomToolOptions: some View {
        Button {
            editor.addZoomAtPlayhead(role: .zoomIn)
        } label: {
            Label(
                L10n.t("Add zoom in (→)", es: "Añadir zoom (→)"),
                systemImage: "arrow.right"
            )
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(EditorChromeButtonStyle())

        Button {
            editor.addZoomAtPlayhead(role: .zoomOut)
        } label: {
            Label(
                L10n.t("Add zoom out (←)", es: "Añadir salida (←)"),
                systemImage: "arrow.left"
            )
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(EditorChromeButtonStyle())

        Text(L10n.t(
            "Scroll or pinch in the preview to set zoom. Drag to pan focus. Select an In/Out block on the timeline to edit it.",
            es: "En el preview: rueda o pellizco para el zoom, arrastra para el enfoque. Selecciona In/Out en la timeline para editarlo."
        ))
        .font(.system(size: 11))
        .foregroundStyle(AppTheme.onSurface.opacity(0.6))
        .fixedSize(horizontal: false, vertical: true)

        if let id = editor.selectedZoomID,
           let kf = editor.project.zoomKeyframes.first(where: { $0.id == id }) {
            Divider().overlay(AppTheme.outline)

            if let source = editor.sourceStateForSelectedZoom() {
                Text(L10n.t(
                    "From \(percentLabel(source.scale)) → to target",
                    es: "Desde \(percentLabel(source.scale)) → hasta el objetivo"
                ))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AppTheme.onSurface.opacity(0.7))
            }

            labeledSlider(title: L10n.t("Start", es: "Inicio"), value: kf.start, range: 0...max(editor.duration, 0.1)) { value in
                editor.updateSelectedZoom {
                    $0.start = value
                    if $0.end <= value { $0.end = value + 0.5 }
                }
            }
            labeledSlider(title: L10n.t("End", es: "Fin"), value: kf.end, range: 0.1...max(editor.duration + 1, 1)) { value in
                editor.updateSelectedZoom { $0.end = max(value, $0.start + 0.1) }
            }
            if !kf.isZoomOutArrow {
                labeledSlider(
                    title: L10n.t("Zoom amount", es: "Cantidad de zoom"),
                    value: kf.scale,
                    range: 1...4
                ) { value in
                    editor.updateSelectedZoom { $0.scale = value }
                }
            }
            labeledSlider(title: L10n.t("Focus X", es: "Enfoque X"), value: kf.anchorX, range: 0...1) { value in
                editor.updateSelectedZoom { $0.anchorX = value }
            }
            labeledSlider(title: L10n.t("Focus Y", es: "Enfoque Y"), value: kf.anchorY, range: 0...1) { value in
                editor.updateSelectedZoom { $0.anchorY = value }
            }
            Picker(L10n.t("Easing", es: "Suavizado"), selection: Binding(
                get: { kf.easing },
                set: { easing in editor.updateSelectedZoom { $0.easing = easing } }
            )) {
                ForEach(ZoomEasing.allCases) { easing in
                    Text(easing.label).tag(easing)
                }
            }
        }
    }

    private func percentLabel(_ scale: Double) -> String {
        "\(Int((scale * 100).rounded()))%"
    }

    // MARK: - Transitions

    @ViewBuilder
    private var transitionsToolOptions: some View {
        Text(L10n.t(
            "Place the playhead near a cut, then add a transition.",
            es: "Coloca el playhead cerca de un corte y añade una transición."
        ))
        .font(.system(size: 11))
        .foregroundStyle(AppTheme.onSurface.opacity(0.6))
        .fixedSize(horizontal: false, vertical: true)

        ForEach(TransitionKind.allCases) { kind in
            Button {
                editor.addTransitionAtPlayhead(kind: kind)
            } label: {
                Label(kind.label, systemImage: kind.systemImage)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(EditorChromeButtonStyle())
        }

        if !editor.project.transitions.isEmpty {
            Divider().overlay(AppTheme.outline)
            Text(L10n.t("Transitions", es: "Transiciones"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AppTheme.onSurface.opacity(0.7))

            ForEach(editor.project.transitions) { transition in
                Button {
                    editor.selectTransition(transition.id)
                    if let out = editor.project.allClips.first(where: { $0.id == transition.outgoingClipID }) {
                        editor.seek(to: out.timelineEnd)
                        editor.pause()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: transition.kind.systemImage)
                            .font(.system(size: 10, weight: .bold))
                        Text("\(transition.kind.label) · \(String(format: "%.2fs", transition.duration))")
                            .font(.system(size: 11, design: .monospaced))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(
                        editor.selectedTransitionID == transition.id
                            ? AppTheme.accent
                            : AppTheme.onSurface.opacity(0.75)
                    )
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(
                                editor.selectedTransitionID == transition.id
                                    ? AppTheme.accentSoft
                                    : AppTheme.surfaceLow
                            )
                    )
                }
                .buttonStyle(.plain)
            }
        }

        if let id = editor.selectedTransitionID,
           let transition = editor.project.transitions.first(where: { $0.id == id }) {
            Divider().overlay(AppTheme.outline)

            Picker(L10n.t("Type", es: "Tipo"), selection: Binding(
                get: { transition.kind },
                set: { kind in editor.updateSelectedTransition { $0.kind = kind } }
            )) {
                ForEach(TransitionKind.allCases) { kind in
                    Text(kind.label).tag(kind)
                }
            }

            let maxDuration: Double = {
                guard let out = editor.project.allClips.first(where: { $0.id == transition.outgoingClipID }),
                      let inn = editor.project.allClips.first(where: { $0.id == transition.incomingClipID })
                else { return 2.0 }
                return editor.maxTransitionDuration(outgoing: out, incoming: inn)
            }()

            labeledSlider(
                title: L10n.t("Duration", es: "Duración"),
                value: transition.duration,
                range: 0.1...max(maxDuration, 0.1)
            ) { value in
                editor.updateSelectedTransition { $0.duration = value }
            }
        }
    }

    // MARK: - Volume (clip + track / stream)

    @ViewBuilder
    private var volumeToolOptions: some View {
        Text(L10n.t("Clip", es: "Clip").uppercased())
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(AppTheme.onSurface.opacity(0.4))

        if let clip = editor.selectedClip {
            Text(clip.mediaURL.lastPathComponent)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AppTheme.onSurface.opacity(0.75))
                .lineLimit(1)
                .truncationMode(.middle)

            labeledSlider(
                title: L10n.t("Clip volume", es: "Volumen del clip"),
                value: clip.volume,
                range: TimelineClip.minVolume...TimelineClip.maxVolume,
                display: volumePercentLabel(clip.volume)
            ) { value in
                editor.setSelectedClipVolume(value)
            }

            labeledSlider(
                title: L10n.t("Fade in", es: "Fundido de entrada"),
                value: clip.fadeIn,
                range: 0...2
            ) { value in
                editor.setSelectedClipFades(fadeIn: value, fadeOut: nil)
            }
            labeledSlider(
                title: L10n.t("Fade out", es: "Fundido de salida"),
                value: clip.fadeOut,
                range: 0...2
            ) { value in
                editor.setSelectedClipFades(fadeIn: nil, fadeOut: value)
            }

            let presets: [Double] = [0, 0.25, 0.5, 0.75, 1, 1.25, 1.5]
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) {
                ForEach(presets, id: \.self) { preset in
                    Button {
                        editor.setSelectedClipVolume(preset)
                    } label: {
                        Text(volumePercentLabel(preset))
                            .font(.system(size: 11, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .foregroundStyle(abs(clip.volume - preset) < 0.001 ? AppTheme.accent : AppTheme.onSurface.opacity(0.75))
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(abs(clip.volume - preset) < 0.001 ? AppTheme.accentSoft : AppTheme.surfaceLow)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        } else {
            Text(L10n.t(
                "Select a clip to change its volume.",
                es: "Selecciona un clip para cambiar su volumen."
            ))
            .font(.system(size: 11))
            .foregroundStyle(AppTheme.onSurface.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)
        }

        Divider().overlay(AppTheme.hairline).padding(.vertical, 4)

        Text(L10n.t("Track", es: "Pista").uppercased())
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(AppTheme.onSurface.opacity(0.4))

        if editor.project.audioSeparated {
            if let track = editor.selectedTrack, track.kind == .audio {
                Text(track.name)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.onSurface.opacity(0.75))

                labeledSlider(
                    title: L10n.t("Track volume", es: "Volumen de la pista"),
                    value: track.volume,
                    range: TimelineClip.minVolume...TimelineClip.maxVolume,
                    display: volumePercentLabel(track.volume)
                ) { value in
                    editor.setTrackVolume(track.id, volume: value)
                }

                Toggle(isOn: Binding(
                    get: { track.isMuted },
                    set: { editor.setTrackMuted(track.id, muted: $0) }
                )) {
                    Text(L10n.t("Mute track", es: "Silenciar pista"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.onSurface.opacity(0.75))
                }
                .toggleStyle(.switch)
                .tint(AppTheme.accent)

                Toggle(isOn: Binding(
                    get: { track.isMusicTrack },
                    set: { editor.setTrackIsMusic(track.id, isMusic: $0) }
                )) {
                    Text(L10n.t("Music track (ducking)", es: "Pista de música (ducking)"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.onSurface.opacity(0.75))
                }
                .toggleStyle(.switch)
                .tint(AppTheme.accent)
            } else {
                Text(L10n.t(
                    "Select an audio track header to adjust its volume.",
                    es: "Selecciona el encabezado de una pista de audio para ajustar su volumen."
                ))
                .font(.system(size: 11))
                .foregroundStyle(AppTheme.onSurface.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
            }
        } else if editor.project.mediaAudioStreamCount > 0 {
            Text(L10n.t(
                "Joined audio follows the video. Adjust each stream here.",
                es: "El audio unido sigue al vídeo. Ajusta cada stream aquí."
            ))
            .font(.system(size: 11))
            .foregroundStyle(AppTheme.onSurface.opacity(0.55))
            .fixedSize(horizontal: false, vertical: true)

            ForEach(0..<editor.project.mediaAudioStreamCount, id: \.self) { stream in
                let volume = stream < editor.project.attachedAudioVolumes.count
                    ? editor.project.attachedAudioVolumes[stream]
                    : 1
                let muted = stream < editor.project.attachedAudioMuted.count
                    ? editor.project.attachedAudioMuted[stream]
                    : false

                labeledSlider(
                    title: editor.attachedAudioStreamName(streamIndex: stream),
                    value: volume,
                    range: TimelineClip.minVolume...TimelineClip.maxVolume,
                    display: muted ? "MUTE" : volumePercentLabel(volume)
                ) { value in
                    editor.setAttachedAudioVolume(streamIndex: stream, volume: value)
                }

                Toggle(isOn: Binding(
                    get: { muted },
                    set: { editor.setAttachedAudioMuted(streamIndex: stream, muted: $0) }
                )) {
                    Text(L10n.tf("Mute %@", es: "Silenciar %@", editor.attachedAudioStreamName(streamIndex: stream)))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.onSurface.opacity(0.75))
                }
                .toggleStyle(.switch)
                .tint(AppTheme.accent)
            }
        } else {
            Text(L10n.t(
                "This project has no audio streams.",
                es: "Este proyecto no tiene streams de audio."
            ))
            .font(.system(size: 11))
            .foregroundStyle(AppTheme.onSurface.opacity(0.6))
        }

        Divider().overlay(AppTheme.hairline).padding(.vertical, 4)

        Text(L10n.t("Processing", es: "Procesado").uppercased())
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(AppTheme.onSurface.opacity(0.4))

        Toggle(L10n.t("Normalize microphone", es: "Normalizar micrófono"), isOn: Binding(
            get: { editor.project.audioProcessing.normalizeMicrophone },
            set: { value in editor.updateAudioProcessing { $0.normalizeMicrophone = value } }
        ))
        Toggle(L10n.t("Reduce noise (basic)", es: "Reducir ruido (básico)"), isOn: Binding(
            get: { editor.project.audioProcessing.reduceNoise },
            set: { value in editor.updateAudioProcessing { $0.reduceNoise = value } }
        ))

        Toggle(L10n.t("Duck music under voice", es: "Bajar música con la voz"), isOn: Binding(
            get: { editor.project.musicDucking.enabled },
            set: { value in editor.updateMusicDucking { $0.enabled = value } }
        ))
        if editor.project.musicDucking.enabled {
            labeledSlider(
                title: L10n.t("Duck amount", es: "Cantidad de ducking"),
                value: editor.project.musicDucking.amount,
                range: 0.05...0.9
            ) { value in
                editor.updateMusicDucking { $0.amount = value }
            }
        }
    }

    private func volumePercentLabel(_ volume: Double) -> String {
        "\(Int((volume * 100).rounded()))%"
    }

    // MARK: - Clip speed

    @ViewBuilder
    private var clipSpeedOptions: some View {
        if let clip = editor.selectedClip {
            Text(clip.mediaURL.lastPathComponent)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AppTheme.onSurface.opacity(0.75))
                .lineLimit(1)
                .truncationMode(.middle)

            Text(L10n.tf(
                "Timeline length: %.2fs",
                es: "Duración en timeline: %.2fs",
                clip.duration
            ))
            .font(.system(size: 11))
            .foregroundStyle(AppTheme.onSurface.opacity(0.55))

            labeledSlider(
                title: L10n.t("Speed", es: "Velocidad"),
                value: clip.speed,
                range: TimelineClip.minSpeed...TimelineClip.maxSpeed
            ) { value in
                editor.setSelectedClipSpeed(value)
            }

            let presets: [Double] = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 4]
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) {
                ForEach(presets, id: \.self) { preset in
                    Button {
                        editor.setSelectedClipSpeed(preset)
                    } label: {
                        Text(speedLabel(preset))
                            .font(.system(size: 11, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .foregroundStyle(abs(clip.speed - preset) < 0.001 ? AppTheme.accent : AppTheme.onSurface.opacity(0.75))
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(abs(clip.speed - preset) < 0.001 ? AppTheme.accentSoft : AppTheme.surfaceLow)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        } else {
            Text(L10n.t(
                "Select a clip on the timeline to change its speed.",
                es: "Selecciona un clip en la línea de tiempo para cambiar su velocidad."
            ))
            .font(.system(size: 11))
            .foregroundStyle(AppTheme.onSurface.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func speedLabel(_ speed: Double) -> String {
        if abs(speed - speed.rounded()) < 0.001 {
            return "\(Int(speed.rounded()))×"
        }
        return String(format: "%.2g×", speed)
    }

    // MARK: - Shared bits

    @ViewBuilder
    private func calloutTimingControls(_ callout: Callout) -> some View {
        labeledSlider(title: L10n.t("Start", es: "Inicio"), value: callout.start, range: 0...max(editor.duration, 0.1)) { value in
            editor.updateSelectedCallout {
                $0.start = value
                if $0.end <= value { $0.end = value + 0.5 }
            }
        }
        labeledSlider(title: L10n.t("End", es: "Fin"), value: callout.end, range: 0.1...max(editor.duration + 1, 1)) { value in
            editor.updateSelectedCallout { $0.end = max(value, $0.start + 0.1) }
        }
    }

    private func inspectorCard(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold))
                .tracking(1.0)
                .foregroundStyle(AppTheme.onSurface.opacity(0.45))
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(AppTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(AppTheme.outline, lineWidth: 1)
        )
    }

    private func labeledSlider(
        title: String,
        value: Double,
        range: ClosedRange<Double>,
        display: String? = nil,
        onChange: @escaping (Double) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.onSurface.opacity(0.7))
                Spacer()
                Text(display ?? String(format: "%.2f", value))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(AppTheme.onSurface.opacity(0.45))
            }
            Slider(
                value: Binding(
                    get: { value },
                    set: onChange
                ),
                in: range
            )
            .tint(AppTheme.accent)
        }
    }
}
