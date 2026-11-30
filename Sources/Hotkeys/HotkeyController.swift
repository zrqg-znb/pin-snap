import Cocoa
import Carbon

final class HotkeyController {
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandlerRef: EventHandlerRef?
    private let handlers: [UInt32: () -> Void]

    init(handlers: [UInt32: () -> Void]) { self.handlers = handlers }
    convenience init(handler: @escaping () -> Void) {
        self.init(handlers: [1: handler])
    }

    func registerDefaultShortcut() {
        let eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            HotkeyController.handleHotKey,
            1,
            [eventType],
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandlerRef
        )
        guard installStatus == noErr else {
            NSLog("PinSnap: InstallEventHandler failed with status \(installStatus)")
            return
        }

        let hotKeyID = EventHotKeyID(signature: 0x50534E50, id: 1)
        register(keyCode: UInt32(kVK_ANSI_2), modifiers: UInt32(cmdKey | shiftKey), id: hotKeyID)
        let repeatID = EventHotKeyID(signature: 0x50534E50, id: 2)
        register(keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(cmdKey | shiftKey), id: repeatID)
    }

    private func register(keyCode: UInt32, modifiers: UInt32, id: EventHotKeyID) {
        var ref: EventHotKeyRef?
        let registerStatus = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if registerStatus != noErr {
            NSLog("PinSnap: RegisterEventHotKey failed with status \(registerStatus)")
        } else if let ref {
            hotKeyRefs.append(ref)
        }
    }

    deinit {
        hotKeyRefs.forEach { UnregisterEventHotKey($0) }
        if let eventHandlerRef { RemoveEventHandler(eventHandlerRef) }
    }

    private static let handleHotKey: EventHandlerUPP = { _, event, userData in
        guard let userData, let event else { return noErr }
        let controller = Unmanaged<HotkeyController>.fromOpaque(userData).takeUnretainedValue()
        var hotKeyID = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
        DispatchQueue.main.async { controller.handlers[hotKeyID.id]?() }
        return noErr
    }
}
