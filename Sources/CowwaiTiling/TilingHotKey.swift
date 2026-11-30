import AppKit
import Carbon

public struct TilingHotKey: Hashable, Sendable {
    /// A macOS virtual key code, such as `kVK_LeftArrow`.
    public let keyCode: UInt32
    /// Command, Option, Control, and Shift are supported.
    public let modifiers: NSEvent.ModifierFlags

    public init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(keyCode)
        hasher.combine(modifiers.rawValue)
    }

    fileprivate func carbonModifiers() throws -> UInt32 {
        let flags: [(NSEvent.ModifierFlags, Int)] = [(.command, cmdKey), (.option, optionKey),
                                                   (.control, controlKey), (.shift, shiftKey)]
        var remaining = modifiers
        var result: UInt32 = 0
        for (flag, carbonFlag) in flags where remaining.contains(flag) {
            remaining.remove(flag)
            result |= UInt32(carbonFlag)
        }
        guard remaining.isEmpty else { throw TilingInputError.unsupportedHotKeyModifiers(self) }
        return result
    }
}

public enum TilingInputError: Error {
    case unsupportedHotKeyModifiers(TilingHotKey)
    case hotKeyHandlerFailed(OSStatus)
    case hotKeyRegistrationFailed(TilingHotKey, status: OSStatus)
    case dragMonitorUnavailable
}

@MainActor
final class TilingHotKeyRegistry {
    private struct Registration {
        let id: UInt32
        let reference: EventHotKeyRef
        var action: TilingAction
    }

    private static let signature: OSType = 0x4B57544C // KWTL
    private static var nextID: UInt32 = 1

    private var handler: EventHandlerRef?
    private var registrations: [TilingHotKey: Registration] = [:]
    private var onAction: ((TilingAction) -> Void)?

    func set(_ bindings: [TilingHotKey: TilingAction], onAction: @escaping (TilingAction) -> Void) throws {
        guard !bindings.isEmpty else {
            stop()
            return
        }
        try installHandler()

        var staged: [TilingHotKey: Registration] = [:]
        do {
            for (key, action) in bindings {
                if var existing = registrations[key] {
                    existing.action = action
                    staged[key] = existing
                } else {
                    staged[key] = try register(key, action: action)
                }
            }
        } catch {
            for (key, registration) in staged where registrations[key] == nil {
                UnregisterEventHotKey(registration.reference)
            }
            if registrations.isEmpty { stop() }
            throw error
        }

        for (key, registration) in registrations where staged[key] == nil {
            UnregisterEventHotKey(registration.reference)
        }
        registrations = staged
        self.onAction = onAction
    }

    func stop() {
        registrations.values.forEach { UnregisterEventHotKey($0.reference) }
        registrations.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        onAction = nil
    }

    private func installHandler() throws {
        guard handler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), tilingHotKeyHandler, 1, &type,
                                         Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr, handler != nil else { throw TilingInputError.hotKeyHandlerFailed(status) }
    }

    private func register(_ key: TilingHotKey, action: TilingAction) throws -> Registration {
        let modifiers = try key.carbonModifiers()
        let id = Self.nextID
        Self.nextID &+= 1
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(key.keyCode, modifiers, EventHotKeyID(signature: Self.signature, id: id),
                                         GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &reference)
        guard status == noErr, let reference else { throw TilingInputError.hotKeyRegistrationFailed(key, status: status) }
        return Registration(id: id, reference: reference, action: action)
    }

    fileprivate func handle(_ id: EventHotKeyID) -> OSStatus {
        guard id.signature == Self.signature,
              let action = registrations.values.first(where: { $0.id == id.id })?.action else {
            return OSStatus(eventNotHandledErr)
        }
        onAction?(action)
        return noErr
    }
}

private let tilingHotKeyHandler: EventHandlerUPP = { _, event, context in
    guard let event, let context else { return OSStatus(eventNotHandledErr) }
    var id = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                   nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
    guard status == noErr else { return OSStatus(eventNotHandledErr) }
    // The AppKit application event target dispatches on the main thread.
    let registry = Unmanaged<TilingHotKeyRegistry>.fromOpaque(context).takeUnretainedValue()
    return withMainRunLoop { registry.handle(id) }
}
