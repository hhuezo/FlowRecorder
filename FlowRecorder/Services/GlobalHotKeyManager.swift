import AppKit
import Carbon

/// Atajos globales: ⌃⌘R iniciar/detener, ⌃⌘P pausar/reanudar, Esc cancelar countdown.
@MainActor
final class GlobalHotKeyManager {
    static let shared = GlobalHotKeyManager()

    private var hotKeyRefs: [EventHotKeyRef?] = []
    private var handler: EventHandlerRef?
    private weak var session: AppSessionModel?

    private enum HotKeyID: UInt32 {
        case toggleRecord = 1
        case togglePause = 2
    }

    func bind(session: AppSessionModel) {
        self.session = session
        unregister()
        installHandlerIfNeeded()

        // ⌃⌘R — iniciar / detener
        register(id: .toggleRecord, keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(controlKey | cmdKey))
        // ⌃⌘P — pausar / reanudar
        register(id: .togglePause, keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(controlKey | cmdKey))
    }

    func unregister() {
        for ref in hotKeyRefs {
            if let ref {
                UnregisterEventHotKey(ref)
            }
        }
        hotKeyRefs.removeAll()
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let userData = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { (_, event, userData) -> OSStatus in
                guard let userData, let event else { return noErr }
                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                var hotKeyID = EventHotKeyID()
                GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                Task { @MainActor in
                    manager.handle(hotKeyID: hotKeyID.id)
                }
                return noErr
            },
            1,
            &eventType,
            userData,
            &handler
        )

        if status != noErr {
            handler = nil
        }
    }

    private func register(id: HotKeyID, keyCode: UInt32, modifiers: UInt32) {
        var hotKeyRef: EventHotKeyRef?
        var hotKeyID = EventHotKeyID(signature: OSType(0x46524352), id: id.rawValue) // 'FRCR'
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if status == noErr {
            hotKeyRefs.append(hotKeyRef)
        }
    }

    private func handle(hotKeyID: UInt32) {
        guard let session else { return }
        switch HotKeyID(rawValue: hotKeyID) {
        case .toggleRecord:
            Task { await session.handleToggleRecordHotKey() }
        case .togglePause:
            Task { await session.handleTogglePauseHotKey() }
        case .none:
            break
        }
    }
}
