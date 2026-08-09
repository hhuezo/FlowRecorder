import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MediaBinView: View {
    @Bindable var editor: EditorSessionModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.t("Media", es: "Medios"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppTheme.onSurface.opacity(0.85))
                Spacer()
                Button {
                    pickAndImport()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.accent)
                .help(L10n.t("Import video, audio, or images", es: "Importar vídeo, audio o imágenes"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider().overlay(AppTheme.outline)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if editor.project.mediaLibrary.isEmpty {
                        Text(L10n.t("No media yet", es: "Aún no hay medios"))
                            .font(.system(size: 11))
                            .foregroundStyle(AppTheme.onSurface.opacity(0.45))
                            .padding(12)
                    } else {
                        ForEach(editor.project.mediaLibrary) { asset in
                            mediaRow(asset)
                        }
                    }
                }
                .padding(8)
            }

            Divider().overlay(AppTheme.outline)

            Button {
                pickAndImport()
            } label: {
                Label(L10n.t("Import…", es: "Importar…"), systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(EditorChromeButtonStyle())
            .padding(8)
        }
        .background(AppTheme.surface)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            handleDrop(providers)
        }
    }

    private func mediaRow(_ asset: MediaAsset) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Group {
                    if asset.kind == .audio {
                        Image(systemName: asset.systemImage)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 40, height: 28)
                            .background(RoundedRectangle(cornerRadius: 5).fill(AppTheme.accentSoft))
                    } else {
                        ThumbnailView(url: asset.previewURL, maxPixelSize: 120, placeholderSystemImage: asset.systemImage)
                            .frame(width: 40, height: 28)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(asset.name)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.onSurface)
                        .lineLimit(1)
                    Text(durationLabel(asset.duration))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(AppTheme.onSurface.opacity(0.45))
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                Button {
                    editor.insertMediaAssetOnTimeline(asset.id)
                } label: {
                    Text(L10n.t("Add to timeline", es: "Añadir a timeline"))
                        .font(.system(size: 10, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(EditorChromeButtonStyle())

                if asset.path != editor.project.mediaPath {
                    Button {
                        editor.removeMediaAssetFromLibrary(asset.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.recordingRed.opacity(0.85))
                    .help(L10n.t("Remove from bin", es: "Quitar de la biblioteca"))
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(AppTheme.surfaceLow)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(AppTheme.outline, lineWidth: 1)
        )
    }

    private func durationLabel(_ time: TimeInterval) -> String {
        let total = max(0, Int(time.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func pickAndImport() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [
            .movie, .mpeg4Movie, .quickTimeMovie,
            .audio, .mp3, .wav, .aiff,
            .image, .png, .jpeg, .gif, .webP, .tiff
        ]
        panel.prompt = L10n.t("Import", es: "Importar")
        panel.message = L10n.t(
            "Choose video, audio, or image files",
            es: "Elige archivos de vídeo, audio o imagen"
        )
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task { @MainActor in
            _ = await editor.importMedia(urls: urls)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var urls: [URL] = []
        let group = DispatchGroup()
        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    urls.append(url)
                } else if let url = item as? URL {
                    urls.append(url)
                }
            }
        }
        group.notify(queue: .main) {
            guard !urls.isEmpty else { return }
            Task { @MainActor in
                _ = await editor.importMedia(urls: urls)
            }
        }
        return true
    }
}
