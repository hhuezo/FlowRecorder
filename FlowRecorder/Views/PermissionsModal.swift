import SwiftUI

/// Modal de permisos del mockup FlowRecorder Studio.
struct PermissionsModal: View {
    @Bindable var session: AppSessionModel

    var body: some View {
        ZStack {
            AppTheme.background.opacity(0.80)
                .background(.ultraThinMaterial)
                .ignoresSafeArea()
                .onTapGesture {
                    // Evitar cerrar por accidente; solo Continuar / sidebar.
                }

            VStack(spacing: 0) {
                header
                rows
                footer
            }
            .frame(maxWidth: 480)
            .background(AppTheme.surfaceLow)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(AppTheme.outline, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 28, y: 16)
            .padding(24)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.98)))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.t("System Permissions", es: "Permisos del Sistema"))
                .font(.system(size: 24, weight: .semibold))
                .tracking(-0.4)
                .foregroundStyle(AppTheme.onSurface)

            Text(L10n.t("FlowRecorder needs access to work correctly.", es: "FlowRecorder necesita acceso para funcionar correctamente."))
                .font(.system(size: 13))
                .foregroundStyle(AppTheme.onSurfaceVariant)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(24)
        .overlay(alignment: .bottom) {
            Rectangle().fill(AppTheme.outline).frame(height: 1)
        }
    }

    private var rows: some View {
        VStack(spacing: 16) {
            PermissionRow(
                icon: "desktopcomputer",
                title: L10n.t("Screen Recording", es: "Grabación de Pantalla"),
                subtitle: L10n.t("Allow capturing screen content", es: "Permitir capturar el contenido de la pantalla"),
                isOn: session.isScreenPermissionOn,
                showsWarning: session.permissions.screenNeedsRelaunch
            ) {
                session.toggleScreenPermission()
            }

            PermissionRow(
                icon: "mic.fill",
                title: L10n.t("Microphone", es: "Micrófono"),
                subtitle: L10n.t("Allow access to audio devices", es: "Permitir acceso a los dispositivos de audio"),
                isOn: session.isMicrophonePermissionOn
            ) {
                Task { await session.toggleMicrophonePermission() }
            }

            PermissionRow(
                icon: "camera.fill",
                title: L10n.t("Camera", es: "Cámara"),
                subtitle: L10n.t("Allow access to connected cameras", es: "Permitir acceso a las cámaras conectadas"),
                isOn: session.permissions.hasCameraAccess || session.includeWebcam
            ) {
                session.includeWebcam = true
                Task { _ = await session.permissions.requestCameraAccess() }
            }

            if session.permissions.screenNeedsRelaunch {
                Text(session.permissions.isRunningUnderDebugger
                     ? L10n.t("Screen permission granted. In Xcode: Stop, then Run.", es: "Permiso de pantalla concedido. En Xcode: Stop y luego Run.")
                     : L10n.t("Screen permission granted. Restart the app to activate it.", es: "Permiso de pantalla concedido. Reinicia la app para activarlo."))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(24)
        .background(AppTheme.surfaceLowest.opacity(0.5))
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button(L10n.t("Continue", es: "Continuar")) {
                withAnimation(.easeOut(duration: 0.2)) {
                    session.dismissPermissionsModal()
                }
            }
            .buttonStyle(PermissionsContinueButtonStyle())
        }
        .padding(16)
        .background(AppTheme.surfaceLow)
        .overlay(alignment: .top) {
            Rectangle().fill(AppTheme.outline).frame(height: 1)
        }
    }
}

// MARK: - Row

private struct PermissionRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let isOn: Bool
    var showsWarning = false
    let action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                ZStack {
                    Circle()
                        .fill(AppTheme.surfaceHigh)
                        .frame(width: 40, height: 40)
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(AppTheme.onSurface)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AppTheme.onSurface)
                    Text(subtitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppTheme.onSurfaceVariant.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 12)

            Button(action: action) {
                Capsule()
                    .fill(isOn ? AppTheme.secondaryContainer : AppTheme.surfaceHigh)
                    .frame(width: 40, height: 20)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle()
                            .fill(isOn ? Color.white : Color.white.opacity(0.5))
                            .frame(width: 12, height: 12)
                            .padding(.horizontal, 4)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(isOn ? L10n.t("On", es: "Activado") : L10n.t("Off", es: "Desactivado"))
        }
    }
}

private struct PermissionsContinueButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(AppTheme.onPrimaryContainer)
            .padding(.horizontal, 24)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(AppTheme.primary.opacity(configuration.isPressed ? 0.85 : 1))
            )
            .shadow(color: AppTheme.primaryGlow, radius: 10, y: 2)
    }
}
