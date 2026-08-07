import SwiftUI

/// Barra flotante durante la grabación (excluida de la captura).
struct RecordingHUDView: View {
    @Bindable var session: AppSessionModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(session.isPaused ? Color.orange : AppTheme.recordingRed)
                        .frame(width: 9, height: 9)
                        .shadow(
                            color: (session.isPaused ? Color.orange : AppTheme.recordingRed).opacity(0.7),
                            radius: 5
                        )
                        .opacity(session.isPaused ? 0.85 : 1)

                    Text(session.isPaused ? L10n.t("Paused", es: "Pausado") : L10n.t("Recording", es: "Grabando"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                }

                Text(elapsedLabel(at: context.date))
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)

                Text(session.sourceSummary)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.65))
                    .lineLimit(1)
                    .frame(maxWidth: 120)

                Rectangle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 1, height: 22)

                HStack(spacing: 12) {
                    Image(systemName: session.includeMicrophone ? "mic.fill" : "mic.slash")
                        .foregroundStyle(session.includeMicrophone ? Color.white.opacity(0.85) : Color.white.opacity(0.35))
                        .help(session.includeMicrophone ? L10n.t("Microphone on", es: "Micrófono activo") : L10n.t("Microphone off", es: "Micrófono desactivado"))

                    Image(systemName: session.includeSystemAudio ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .foregroundStyle(session.includeSystemAudio ? Color.white.opacity(0.85) : Color.white.opacity(0.35))
                        .help(session.includeSystemAudio ? L10n.t("System audio on", es: "Audio del sistema activo") : L10n.t("System audio off", es: "Audio del sistema desactivado"))
                }
                .font(.system(size: 13, weight: .medium))

                Button {
                    session.togglePause()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: session.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text(session.isPaused ? L10n.t("Resume", es: "Reanudar") : L10n.t("Pause", es: "Pausa"))
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.14))
                    )
                }
                .buttonStyle(.plain)
                .disabled(session.isBusy)
                .help("⌃⌘P")

                Button {
                    Task { await session.stopRecording() }
                } label: {
                    HStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(Color.black.opacity(0.25))
                                .frame(width: 18, height: 18)
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(.white)
                                .frame(width: 8, height: 8)
                        }
                        Text(L10n.t("Stop", es: "Detener"))
                            .font(.system(size: 13, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule(style: .continuous)
                            .fill(AppTheme.recordingRed)
                    )
                }
                .buttonStyle(.plain)
                .disabled(session.isBusy)
                .help("⌃⌘R")
            }
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .padding(.vertical, 10)
            .background(
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        }
        .fixedSize()
    }

    private func elapsedLabel(at date: Date) -> String {
        let total = session.elapsedSeconds(at: date)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
    }
}
