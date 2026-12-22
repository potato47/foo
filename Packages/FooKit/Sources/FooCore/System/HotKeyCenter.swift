import AppKit
import Carbon.HIToolbox

/// Registers global shortcuts. This needs no permission, unlike an event tap.
final class HotKeyCenter {
    enum Failure: Error, Equatable {
        /// macOS uses the combination, for example for its own screenshots.
        case usedBySystem
        case unavailable
    }

    private static let signature: OSType = 0x466F_6F21 // "Foo!"

    private var registrations: [UInt32: (reference: EventHotKeyRef, action: () -> Void)] = [:]
    private var nextID: UInt32 = 1
    private var handler: EventHandlerRef?

    func register(_ hotKey: HotKey, action: @escaping () -> Void) throws(Failure) -> UInt32 {
        guard !Self.isUsedBySystem(hotKey) else { throw .usedBySystem }
        installHandler()

        let id = nextID
        nextID += 1
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(hotKey.keyCode),
            hotKey.modifiers.carbonFlags,
            EventHotKeyID(signature: Self.signature, id: id),
            GetEventDispatcherTarget(),
            0,
            &reference,
        )
        guard status == noErr, let reference else { throw .unavailable }
        registrations[id] = (reference, action)
        return id
    }

    func unregister(_ id: UInt32) {
        guard let registration = registrations.removeValue(forKey: id) else { return }
        UnregisterEventHotKey(registration.reference)
    }

    private func fire(_ id: UInt32) {
        registrations[id]?.action()
    }

    private func installHandler() {
        guard handler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            var id = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id,
            )
            guard let context, id.signature == HotKeyCenter.signature else { return OSStatus(eventNotHandledErr) }
            let address = UInt(bitPattern: context)
            let number = id.id
            // Carbon delivers hot keys on the main thread.
            MainActor.assumeIsolated {
                guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
                Unmanaged<HotKeyCenter>.fromOpaque(pointer).takeUnretainedValue().fire(number)
            }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// Whether an enabled system shortcut has the same keys.
    static func isUsedBySystem(_ hotKey: HotKey) -> Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
              let entries = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return entries.contains { entry in
            entry[kHISymbolicHotKeyEnabled] as? Bool == true
                && entry[kHISymbolicHotKeyCode] as? Int == Int(hotKey.keyCode)
                && entry[kHISymbolicHotKeyModifiers] as? Int == Int(hotKey.modifiers.carbonFlags)
        }
    }
}
