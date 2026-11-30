import AppKit
import Carbon

@MainActor
final class GroupHotKeys {
    static let slots = 1...9
    private static let signature: OSType = 0x4B574752 // KWGR
    private static let keyCodes = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                                   kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

    private let onPress: (Int) -> Void
    private var handler: EventHandlerRef?
    private var keys: [Int: EventHotKeyRef] = [:]

    init(onPress: @escaping (Int) -> Void) { self.onPress = onPress }

    func isRegistered(_ slot: Int) -> Bool { keys[slot] != nil }

    func update(_ slots: Set<Int>) {
        guard !slots.isEmpty else { stop(); return }
        let target = GetApplicationEventTarget()
        if handler == nil {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            guard InstallEventHandler(target, groupHotKeyHandler, 1, &type,
                                      Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr else { return }
        }
        for slot in Array(keys.keys) where !slots.contains(slot) {
            if let key = keys.removeValue(forKey: slot) { UnregisterEventHotKey(key) }
        }
        for slot in slots where Self.slots.contains(slot) && keys[slot] == nil {
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(slot))
            var key: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(Self.keyCodes[slot - 1]), UInt32(controlKey | optionKey),
                                             id, target, UInt32(kEventHotKeyExclusive), &key)
            if status == noErr, let key { keys[slot] = key }
        }
    }

    func stop() {
        for key in keys.values { UnregisterEventHotKey(key) }
        keys.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    fileprivate func handle(_ id: EventHotKeyID) -> OSStatus {
        guard id.signature == Self.signature, isRegistered(Int(id.id)) else { return OSStatus(eventNotHandledErr) }
        onPress(Int(id.id))
        return noErr
    }
}

private let groupHotKeyHandler: EventHandlerUPP = { _, event, context in
    guard let event, let context else { return OSStatus(eventNotHandledErr) }
    var id = EventHotKeyID()
    guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                            nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr else {
        return OSStatus(eventNotHandledErr)
    }
    return MainActor.assumeIsolated {
        Unmanaged<GroupHotKeys>.fromOpaque(context).takeUnretainedValue().handle(id)
    }
}
