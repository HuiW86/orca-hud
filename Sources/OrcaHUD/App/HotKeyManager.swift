import Carbon
import Foundation

private final class HotKeyTrampoline: @unchecked Sendable {
    let onTrigger: @Sendable () -> Void
    init(_ onTrigger: @escaping @Sendable () -> Void) {
        self.onTrigger = onTrigger
    }
}

/// Registers a global Option+Space hotkey via Carbon (no Accessibility permission required).
@MainActor
final class HotKeyManager {
    nonisolated(unsafe) private var hotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?
    private let trampoline: HotKeyTrampoline

    init(onTrigger: @escaping @Sendable () -> Void) {
        self.trampoline = HotKeyTrampoline(onTrigger)
    }

    func registerOptionSpace() {
        unregister()

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(trampoline).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData -> OSStatus in
                guard let userData else { return noErr }
                let box = Unmanaged<HotKeyTrampoline>.fromOpaque(userData).takeUnretainedValue()
                let callback = box.onTrigger
                DispatchQueue.main.async {
                    callback()
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )

        guard status == noErr else { return }

        let hotKeyID = EventHotKeyID(signature: OSType(0x4F524341), id: 1) // 'ORCA'
        RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }
}
