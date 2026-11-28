import AppKit
import ApplicationServices
import Carbon

enum AcceptanceResult: Int32 {
    case passed = 0
    case failed = 1
    case notRun = 2
}

struct AcceptanceError: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) { self.description = description }
}

func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw AcceptanceError(message) }
}

func log(_ message: String) {
    FileHandle.standardOutput.write(Data("\(message)\n".utf8))
}

func uptime() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

func pump(_ seconds: TimeInterval) {
    RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
}

final class Wait {
    private let deadline = uptime() + 150
    var interrupted = false

    func until<T>(_ description: String, timeout: TimeInterval = 6, cleanup: Bool = false,
                  _ read: () -> T?) throws -> T {
        let end = cleanup ? uptime() + timeout : min(deadline, uptime() + timeout)
        while uptime() < end {
            if interrupted && !cleanup { throw AcceptanceError("Interrupted during \(description)") }
            if let value = read() { return value }
            pump(0.025)
        }
        throw AcceptanceError("Timed out waiting for \(description)")
    }

    func check(_ description: String, timeout: TimeInterval = 6, cleanup: Bool = false,
               _ condition: () -> Bool) throws {
        let _: Bool = try until(description, timeout: timeout, cleanup: cleanup) { condition() ? true : nil }
    }
}

struct EditorReadback {
    let marker: String
    let previousTarget: String
    let previousSibling: String
    let selection: NSRange?

    func matches(target: String?, sibling: String?) -> Bool {
        guard var target, sibling == previousSibling else { return false }
        if let selection, selection.length > 0 {
            let previous = previousTarget as NSString
            if (0...previous.length).contains(selection.location),
               selection.length <= previous.length - selection.location,
               target == previous.replacingCharacters(in: selection, with: marker) { return true }
        }
        guard let range = target.range(of: marker) else { return false }
        target.removeSubrange(range)
        return target == previousTarget
    }
}

enum AX {
    static let system = AXUIElementCreateSystemWide()

    static func app(_ pid: pid_t) -> AXUIElement { AXUIElementCreateApplication(pid) }

    static func get<T>(_ element: AXUIElement, _ attribute: String, as: T.Type = T.self) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? T
    }

    static func element(_ parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value: CFTypeRef = get(parent, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement)
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] { get(element, kAXChildrenAttribute) ?? [] }
    static func title(_ element: AXUIElement) -> String { get(element, kAXTitleAttribute) ?? "" }
    static func role(_ element: AXUIElement) -> String { get(element, kAXRoleAttribute) ?? "" }
    static func value(_ element: AXUIElement) -> String? { get(element, kAXValueAttribute) }

    static func selectedTextRange(_ element: AXUIElement) -> NSRange? {
        guard let value: CFTypeRef = get(element, kAXSelectedTextRangeAttribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range), range.location >= 0, range.length >= 0 else {
            return nil
        }
        return NSRange(location: range.location, length: range.length)
    }

    static func equals(_ lhs: AXUIElement?, _ rhs: AXUIElement) -> Bool {
        lhs.map { CFEqual($0, rhs) } ?? false
    }

    static func pid(_ element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : nil
    }

    static func first(_ root: AXUIElement, limit: Int = 100,
                      where predicate: (AXUIElement) -> Bool) -> AXUIElement? {
        var queue = [root]
        var index = 0
        let deadline = uptime() + 1.5
        while index < queue.count && uptime() < deadline {
            let element = queue[index]
            if predicate(element) { return element }
            if queue.count < limit { queue.append(contentsOf: children(element).prefix(limit - queue.count)) }
            index += 1
        }
        return nil
    }

    static func windows(_ app: AXUIElement) -> [AXUIElement]? { get(app, kAXWindowsAttribute) }
    static func focusedWindow(_ app: AXUIElement) -> AXUIElement? { element(app, kAXFocusedWindowAttribute) }
    static func focusedElement(_ app: AXUIElement) -> AXUIElement? { element(app, kAXFocusedUIElementAttribute) }
    static var keyboardApplicationPID: pid_t? { element(system, kAXFocusedApplicationAttribute).flatMap(pid) }

    static func sheets(_ window: AXUIElement) -> [AXUIElement] {
        if let sheets: [AXUIElement] = get(window, "AXSheets"), !sheets.isEmpty { return sheets }
        return children(window).filter { role($0) == kAXSheetRole }
    }

    static func hasDialog(_ window: AXUIElement) -> Bool {
        let subrole: String? = get(window, kAXSubroleAttribute)
        return subrole == kAXDialogSubrole || subrole == kAXSystemDialogSubrole || role(window) == kAXSheetRole
            || get(window, kAXModalAttribute, as: Bool.self) == true || !sheets(window).isEmpty
    }

    static func standard(_ window: AXUIElement) -> Bool {
        role(window) == kAXWindowRole && get(window, kAXSubroleAttribute, as: String.self) == kAXStandardWindowSubrole
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position: CFTypeRef = get(element, kAXPositionAttribute),
              let dimensions: CFTypeRef = get(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(dimensions) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(dimensions as! AXValue, .cgSize, &size),
              [origin.x, origin.y, size.width, size.height].allSatisfy(\.isFinite),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }

    static func place(_ window: AXUIElement, _ frame: CGRect) throws {
        var origin = frame.origin
        var size = frame.size
        guard let position = AXValueCreate(.cgPoint, &origin), let dimensions = AXValueCreate(.cgSize, &size)
        else { throw AcceptanceError("Could not encode fixture geometry") }
        let move = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        let resize = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions)
        let settle = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        try require((move == .success || settle == .success) && resize == .success,
                    "AX could not place fixture window (\(move.rawValue), \(resize.rawValue), \(settle.rawValue))")
    }

    static func perform(_ action: String, on element: AXUIElement) throws {
        let result = AXUIElementPerformAction(element, action as CFString)
        // Opening a menu or modal can defer the reply. Callers verify the visible effect.
        try require(result == .success || result == .cannotComplete, "\(action) returned AX error \(result.rawValue)")
    }
}

extension CGRect {
    func near(_ other: CGRect, tolerance: CGFloat = 2) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance
            && abs(maxX - other.maxX) <= tolerance && abs(maxY - other.maxY) <= tolerance
    }
}

struct QuartzWindow {
    let id: CGWindowID
    let pid: pid_t
    let layer: Int
    let frame: CGRect

    static func onScreen() -> [QuartzWindow] {
        read([.optionOnScreenOnly, .excludeDesktopElements]) ?? []
    }

    static func layerZeroWindows(for pid: pid_t) -> [QuartzWindow]? {
        read(.optionAll)?.filter { $0.pid == pid && $0.layer == 0 }
    }

    private static func read(_ options: CGWindowListOption) -> [QuartzWindow]? {
        guard let rows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        return rows.compactMap { row in
            guard let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let layer = (row[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            if options.contains(.optionOnScreenOnly) {
                guard !frame.isEmpty, ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0
                else { return nil }
            }
            return QuartzWindow(id: id, pid: pid, layer: layer, frame: frame)
        }
    }
}

struct FixtureWindow {
    let label: String
    let element: AXUIElement
    let pid: pid_t
    let id: CGWindowID

    var app: AXUIElement { AX.app(pid) }
    var frame: CGRect? { AX.frame(element) }

    @MainActor var isFocused: Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == pid && AX.equals(AX.focusedWindow(app), element)
    }

    static func identify(_ element: AXUIElement, pid: pid_t, label: String,
                         excluding existingIDs: Set<CGWindowID> = []) -> FixtureWindow? {
        guard AX.pid(element) == pid, AX.standard(element), let frame = AX.frame(element),
              let id = matchingID(in: QuartzWindow.onScreen(), pid: pid, frame: frame, excluding: existingIDs)
        else { return nil }
        return FixtureWindow(label: label, element: element, pid: pid, id: id)
    }

    static func matchingID(in windows: [QuartzWindow], pid: pid_t, frame: CGRect,
                           excluding existingIDs: Set<CGWindowID>) -> CGWindowID? {
        let matches = windows.filter { $0.pid == pid && $0.layer == 0 && $0.frame.near(frame) }
        guard matches.count == 1, let id = matches.first?.id, !existingIDs.contains(id) else { return nil }
        return id
    }

    func click(_ target: AXUIElement) throws {
        guard let bounds = AX.frame(target), let frame, !AX.hasDialog(element) else {
            throw AcceptanceError("No usable click target in \(label)")
        }
        let region = frame.intersection(bounds).insetBy(dx: 4, dy: 4)
        let windows = QuartzWindow.onScreen()
        try require(!region.isEmpty && windows.contains { $0.id == id && $0.pid == pid }, "\(label) is off screen")
        // Check each point against WindowServer z-order, including windows owned by other apps.
        for y in [0.5, 0.2, 0.8] {
            for x in [0.5, 0.08, 0.92, 0.02, 0.98] {
                let point = CGPoint(x: region.minX + region.width * x, y: region.minY + region.height * y)
                if windows.first(where: { $0.frame.contains(point) })?.id == id {
                    try Input.click(point)
                    return
                }
            }
        }
        throw AcceptanceError("No exposed part of the requested control in \(label)")
    }
}

enum Input {
    static func key(_ key: Int, flags: CGEventFlags = [], to pid: pid_t? = nil) throws {
        guard pid == nil && !flags.isEmpty else { post(try keyPair(key, flags: flags), to: pid); return }
        let modifiers: [(CGEventFlags, Int)] = [(.maskControl, kVK_Control), (.maskAlternate, kVK_Option),
                                                (.maskShift, kVK_Shift), (.maskCommand, kVK_Command)]
        let used = modifiers.filter { flags.contains($0.0) }
        var held: CGEventFlags = []
        for (flag, code) in used {
            held.insert(flag)
            let event = try keyPair(code, flags: held)[0]
            event.type = .flagsChanged
            post([event], to: nil)
        }
        var actual = flags
        if [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow].contains(key) {
            actual.formUnion([.maskSecondaryFn, .maskNumericPad])
        }
        post(try keyPair(key, flags: actual), to: nil)
        for (flag, code) in used.reversed() {
            held.remove(flag)
            let event = try keyPair(code, flags: held)[1]
            event.type = .flagsChanged
            post([event], to: nil)
        }
    }

    static func text(_ text: String) throws {
        let units = Array(text.utf16)
        var events: [CGEvent] = []
        for offset in stride(from: 0, to: units.count, by: 12) {
            let chunk = Array(units[offset..<min(offset + 12, units.count)])
            let pair = try keyPair(0)
            for event in pair {
                event.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
            }
            events.append(contentsOf: pair)
        }
        post(events, to: nil)
    }

    static func commandTab() throws {
        let command = try keyPair(kVK_Command, flags: .maskCommand)
        command[0].type = .flagsChanged
        command[1].type = .flagsChanged
        command[1].flags = []
        let tab = try keyPair(kVK_Tab, flags: .maskCommand)
        post([command[0]] + tab, to: nil)
        pump(0.09)
        post([command[1]], to: nil)
    }

    static func click(_ point: CGPoint) throws {
        guard let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point,
                                 mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point,
                               mouseButton: .left) else { throw AcceptanceError("Could not create mouse events") }
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState, value: 1)
        }
        post([down, up], to: nil)
    }

    private static func keyPair(_ key: Int, flags: CGEventFlags = []) throws -> [CGEvent] {
        try [true, false].map { down in
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: down) else {
                throw AcceptanceError("Could not create keyboard events")
            }
            event.flags = flags
            return event
        }
    }

    private static func post(_ events: [CGEvent], to pid: pid_t?) {
        for event in events {
            if let pid { event.postToPid(pid) } else { event.post(tap: .cghidEventTap) }
        }
    }
}
