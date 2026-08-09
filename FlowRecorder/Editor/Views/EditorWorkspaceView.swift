import AppKit
import SwiftUI

struct EditorWorkspaceView: View {
    @Bindable var session: AppSessionModel
    @Bindable var editor: EditorSessionModel
    @State private var exportedURL: URL?

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                editorHeader

                HStack(spacing: 0) {
                    MediaBinView(editor: editor)
                        .frame(width: AppTheme.sidebarWidth)
                        .frame(maxHeight: .infinity)

                    Divider().overlay(AppTheme.outline)

                    PreviewCanvasView(editor: editor)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    InspectorPanelView(editor: editor)
                        .frame(width: 320)
                        .frame(maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                TimelineEditorView(editor: editor)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 280, idealHeight: 320)
            }

            if editor.isExporting {
                exportProgressOverlay
            }

            if let exportedURL {
                exportFinishedOverlay(url: exportedURL)
            }
        }
        .background(AppTheme.background)
        .frame(minWidth: AppTheme.editorMinWidth, minHeight: AppTheme.editorMinHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
        .background(SpacePlayPauseMonitor(onSpace: { editor.togglePlay() }))
        .onAppear {
            StudioWindowController.applyEditorLayout(maximize: true)
        }
        .onDisappear {
            editor.close()
            StudioWindowController.applyStudioLayout()
        }
    }

    private var exportProgressOverlay: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()

            VStack(spacing: 16) {
                Text(L10n.t("Exporting…", es: "Exportando…"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppTheme.onSurface)

                Text(editor.project.exportSettings.container.label)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(AppTheme.onSurface.opacity(0.55))

                ProgressView(value: min(max(editor.exportProgress, 0), 1))
                    .tint(AppTheme.accent)
                    .frame(width: 260)

                Text("\(Int((editor.exportProgress * 100).rounded()))%")
                    .font(.system(size: 22, weight: .bold, design: .monospaced))
                    .foregroundStyle(AppTheme.accent)
            }
            .padding(28)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(AppTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(AppTheme.outline, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
        }
        .transition(.opacity)
        .animation(.easeOut(duration: 0.2), value: editor.isExporting)
    }

    private func exportFinishedOverlay(url: URL) -> some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { exportedURL = nil }

            VStack(spacing: 16) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(AppTheme.success)

                Text(L10n.t("Export complete", es: "Exportación lista"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppTheme.onSurface)

                Text(url.lastPathComponent)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(AppTheme.onSurface.opacity(0.55))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 280)

                VStack(spacing: 8) {
                    Button {
                        RecordingsLibrary.open(url)
                    } label: {
                        Label(L10n.t("Open video", es: "Abrir vídeo"), systemImage: "play.rectangle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(EditorPrimaryButtonStyle())

                    Button {
                        RecordingsLibrary.reveal(url)
                    } label: {
                        Label(L10n.t("Show in Finder", es: "Ver en Finder"), systemImage: "folder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(EditorChromeButtonStyle())

                    Button {
                        exportedURL = nil
                    } label: {
                        Text(L10n.t("Close", es: "Cerrar"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(EditorChromeButtonStyle())
                }
                .frame(width: 260)
            }
            .padding(28)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(AppTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(AppTheme.outline, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
        }
        .transition(.opacity)
    }

    private func runExport() {
        Task {
            await editor.export(to: session.preferences.outputFolderURL)
            session.refreshRecordings()
            if let url = editor.lastExportURL, editor.lastError == nil {
                exportedURL = url
            }
        }
    }

    private func prepareYouTubeUpload() {
        let title = promptYouTubeTitle() ?? editor.project.name
        _ = editor.prepareYouTubeFolder(title: title, description: "")
    }

    private func promptYouTubeTitle() -> String? {
        let alert = NSAlert()
        alert.messageText = L10n.t("YouTube title", es: "Título de YouTube")
        alert.informativeText = L10n.t("Export a video first if you have not already.", es: "Exporta un vídeo primero si aún no lo has hecho.")
        alert.alertStyle = .informational
        alert.addButton(withTitle: L10n.t("Continue", es: "Continuar"))
        alert.addButton(withTitle: L10n.t("Cancel", es: "Cancelar"))
        let field = NSTextField(string: editor.project.name)
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? editor.project.name : value
    }

    private var editorHeader: some View {
        HStack(spacing: 12) {
            Button {
                session.closeEditor()
            } label: {
                Label(L10n.t("Back", es: "Volver"), systemImage: "chevron.left")
            }
            .buttonStyle(EditorChromeButtonStyle())

            VStack(alignment: .leading, spacing: 2) {
                Text(editor.project.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppTheme.onSurface)
                Text(L10n.t("Editor", es: "Editor"))
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.onSurface.opacity(0.45))
            }

            Spacer()

            if editor.isExporting {
                HStack(spacing: 8) {
                    ProgressView(value: min(max(editor.exportProgress, 0), 1))
                        .tint(AppTheme.accent)
                        .frame(width: 100)
                    Text("\(Int((editor.exportProgress * 100).rounded()))%")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(AppTheme.accent)
                        .frame(minWidth: 36, alignment: .trailing)
                }
            }

            Button {
                StudioWindowController.toggleZoom()
            } label: {
                Label(L10n.t("Maximize", es: "Maximizar"), systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(EditorChromeButtonStyle())
            .help(L10n.t("Fill the screen / restore size", es: "Usar toda la pantalla / restaurar tamaño"))
            .disabled(editor.isExporting)

            Button {
                editor.saveNow()
            } label: {
                Label(L10n.t("Save", es: "Guardar"), systemImage: "square.and.arrow.down")
            }
            .buttonStyle(EditorChromeButtonStyle())
            .keyboardShortcut("s", modifiers: .command)
            .disabled(editor.isExporting)

            Menu {
                Button {
                    if let url = editor.exportProjectPackage() {
                        RecordingsLibrary.reveal(url)
                    }
                } label: {
                    Label(L10n.t("Export package", es: "Exportar paquete"), systemImage: "shippingbox")
                }

                Button {
                    Task { await editor.generateProxiesForLibrary() }
                } label: {
                    Label(L10n.t("Generate proxies", es: "Generar proxies"), systemImage: "film.stack")
                }

                Button {
                    prepareYouTubeUpload()
                } label: {
                    Label(L10n.t("Prepare YouTube upload", es: "Preparar subida a YouTube"), systemImage: "play.rectangle.on.rectangle")
                }

                Divider()

                Button {
                    session.openProjectPackage()
                } label: {
                    Label(L10n.t("Open package…", es: "Abrir paquete…"), systemImage: "archivebox")
                }
            } label: {
                Label(L10n.t("Share / Project", es: "Compartir / Proyecto"), systemImage: "square.and.arrow.up.on.square")
            }
            .menuStyle(.borderlessButton)
            .buttonStyle(EditorChromeButtonStyle())
            .disabled(editor.isExporting)

            Menu {
                Picker(L10n.t("Format", es: "Formato"), selection: Binding(
                    get: { editor.project.exportSettings.container },
                    set: { value in editor.updateExportSettings { $0.container = value } }
                )) {
                    ForEach(ExportContainer.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }

                Picker(L10n.t("Quality", es: "Calidad"), selection: Binding(
                    get: { editor.project.exportSettings.quality },
                    set: { value in editor.updateExportSettings { $0.quality = value } }
                )) {
                    ForEach(ExportQuality.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }

                Divider()

                Button {
                    runExport()
                } label: {
                    Label(L10n.t("Export now", es: "Exportar ahora"), systemImage: "square.and.arrow.up")
                }
                .disabled(editor.isExporting)
            } label: {
                Label(
                    editor.isExporting
                        ? L10n.tf("Exporting %d%%", es: "Exportando %d%%", Int((editor.exportProgress * 100).rounded()))
                        : L10n.t("Export", es: "Exportar"),
                    systemImage: "square.and.arrow.up"
                )
            }
            .menuStyle(.borderlessButton)
            .buttonStyle(EditorPrimaryButtonStyle())
            .disabled(editor.isExporting)
            .help(L10n.t("Default format: MP4", es: "Formato por defecto: MP4"))
        }
        .padding(.horizontal, 16)
        .frame(height: AppTheme.headerHeight)
        .background(AppTheme.surface.opacity(0.9))
        .overlay(alignment: .bottom) {
            Rectangle().fill(AppTheme.outline).frame(height: 1)
        }
    }
}

private struct EditorPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(AppTheme.onAccent)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(AppTheme.accent.opacity(configuration.isPressed ? 0.75 : 1))
            )
    }
}
