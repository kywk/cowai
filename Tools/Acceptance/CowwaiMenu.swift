import AppKit
import ApplicationServices
import Carbon

struct CowwaiStatusUnavailable: Error, CustomStringConvertible {
    let reason: String

    var description: String {
        "\(reason). Reveal the menu bar or use a display with room for the cowwai status item."
    }
}

@MainActor
final class CowwaiMenu {
    private static let createCommand = "建立群組…"
    private let pid: pid_t
    private let app: AXUIElement
    private let wait: Wait

    init(pid: pid_t, wait: Wait) {
        self.pid = pid
        app = AX.app(pid)
        self.wait = wait
    }

    func inspect<T>(_ read: ([AXUIElement]) throws -> T) throws -> T {
        try withMenu { try read(AX.children($0)) }
    }

    func perform(_ path: [String]) throws {
        let command = path.joined(separator: " / ")
        log("cowwai command \(command)")
        try withMenu { menu in
            let item = try item(at: path, in: menu)
            try require(AX.get(item, kAXEnabledAttribute, as: Bool.self) == true,
                        "cowwai menu command disabled: \(command)")
            try AX.perform(kAXPressAction, on: item)
            pump(0.2)
        }
    }

    func create(_ name: String) throws {
        try perform([Self.createCommand])
        let controls = try wait.until("cowwai naming dialog") {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == self.pid,
                  let dialog = AX.focusedWindow(app),
                  AX.title(dialog) == "建立群組" || AX.first(dialog, limit: 30, where: {
                      AX.role($0) == kAXStaticTextRole && AX.value($0) == "建立群組"
                  }) != nil,
                  let field = AX.first(dialog, limit: 30, where: { AX.role($0) == kAXTextFieldRole }),
                  let save = AX.first(dialog, limit: 30, where: { AX.role($0) == kAXButtonRole && AX.title($0) == "儲存" })
            else { return nil as (AXUIElement, AXUIElement, AXUIElement)? }
            return (dialog, field, save)
        }
        let (dialog, field, save) = controls
        func isNamingDialogFrontmost() -> Bool {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == pid && AX.equals(AX.focusedWindow(app), dialog)
        }
        if !AX.equals(AX.focusedElement(app), field) {
            _ = AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        }
        try wait.check("cowwai name field focus") { isNamingDialogFrontmost() && AX.equals(AX.focusedElement(app), field) }
        try Input.text(name)
        try wait.check("typed cowwai group name") { isNamingDialogFrontmost() && AX.value(field) == name }
        try AX.perform(kAXPressAction, on: save)
        try wait.check("cowwai naming dialog to close") { !AX.equals(AX.focusedWindow(app), dialog) }
    }

    func checkShortcut(group: String, slot: Int) throws {
        try withMenu { menu in
            _ = try item(at: [group, "群組快捷鍵（⌃⌥\(slot)）"], in: menu)
        }
    }

    private func withMenu<T>(_ read: (AXUIElement) throws -> T) throws -> T {
        let (menu, entry) = try open()
        let value: T
        do {
            value = try read(menu)
        } catch {
            try? dismiss(menu, from: entry)
            throw error
        }
        try dismiss(menu, from: entry)
        return value
    }

    private func open() throws -> (menu: AXUIElement, entry: AXUIElement) {
        var extrasResult = AXError.noValue
        let status: AXUIElement
        do {
            status = try wait.until("cowwai status item") {
                var value: CFTypeRef?
                extrasResult = AXUIElementCopyAttributeValue(app, kAXExtrasMenuBarAttribute as CFString, &value)
                guard extrasResult == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
                    return nil
                }
                return AX.children(value as! AXUIElement).first {
                    AX.pid($0) == pid && [kAXMenuBarItemRole, kAXButtonRole].contains(AX.role($0))
                        && (AX.get($0, kAXIdentifierAttribute, as: String.self) == "CowwaiStatusItem"
                            || AX.title($0) == "cowwai"
                            || AX.get($0, kAXDescriptionAttribute, as: String.self) == "cowwai"
                            || AX.get($0, kAXHelpAttribute, as: String.self) == "cowwai 視窗群組")
                }
            }
        } catch {
            guard !wait.interrupted, NSRunningApplication(processIdentifier: pid)?.isTerminated == false else {
                throw error
            }
            throw CowwaiStatusUnavailable(reason: "macOS exposed no owned cowwai status item (pid \(pid), AXExtrasMenuBar \(extrasResult.rawValue))")
        }

        func visibleMenu() -> AXUIElement? {
            let shown = AX.element(status, kAXShownMenuUIElementAttribute).map { [$0] } ?? []
            return (shown + AX.children(status)).first {
                AX.pid($0) == pid && AX.role($0) == kAXMenuRole && isShowing($0, from: status)
            }
        }

        // AX can activate a published status item even when it has no usable coordinates.
        var action = kAXPressAction
        var pressed = AXUIElementPerformAction(status, action as CFString)
        if pressed == .actionUnsupported {
            var actions: CFArray?
            if AXUIElementCopyActionNames(status, &actions) == .success,
               let actions = actions as? [String], actions.contains(kAXShowMenuAction) {
                action = kAXShowMenuAction
                pressed = AXUIElementPerformAction(status, action as CFString)
            }
        }
        if pressed == .success || pressed == .cannotComplete {
            if let menu = try? wait.until("cowwai status menu after \(action)", timeout: 1.5, visibleMenu) {
                return (menu, status)
            }
            try require(!wait.interrupted, "Interrupted opening cowwai's status menu")
        }
        guard let point = verifiedPoint(for: status) else {
            throw CowwaiStatusUnavailable(reason: "cowwai status item has no verified on-screen hit after \(action) returned \(pressed.rawValue)")
        }
        try Input.click(point)
        return (try wait.until("cowwai status menu after a verified click", visibleMenu), status)
    }

    private func isShowing(_ menu: AXUIElement, from entry: AXUIElement) -> Bool {
        guard let row = AX.children(menu).first(where: { AX.title($0) == Self.createCommand }) else { return false }
        // AppKit can retain the menu in AXChildren after tracking ends.
        return AX.equals(AX.element(entry, kAXShownMenuUIElementAttribute), menu) || verifiedPoint(for: row) != nil
    }

    private func verifiedPoint(for element: AXUIElement) -> CGPoint? {
        Self.verifiedPoint(for: element, owner: pid, frame: AX.frame(element)) { point in
            var display: CGDirectDisplayID = 0
            var count: UInt32 = 0
            guard CGGetDisplaysWithPoint(point, 1, &display, &count) == .success, count > 0 else { return nil }
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(AX.system, Float(point.x), Float(point.y), &hit) == .success else { return nil }
            return hit
        }
    }

    static func verifiedPoint(for element: AXUIElement, owner: pid_t, frame: CGRect?,
                              hitTest: (CGPoint) -> AXUIElement?) -> CGPoint? {
        guard AX.pid(element) == owner, let frame, !frame.isEmpty else { return nil }
        let point = CGPoint(x: frame.midX, y: frame.midY)
        guard point.x.isFinite, point.y.isFinite, let hit = hitTest(point),
              AX.pid(hit) == owner, AX.equals(hit, element) else { return nil }
        return point
    }

    private func item(at path: [String], in root: AXUIElement) throws -> AXUIElement {
        var menu = root
        for (index, title) in path.enumerated() {
            let item = try wait.until("cowwai menu item \(title)", timeout: 2) {
                AX.children(menu).first { AX.pid($0) == pid && AX.title($0) == title }
            }
            if index == path.count - 1 { return item }
            if let point = verifiedPoint(for: item),
               let hover = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                                   mouseCursorPosition: point, mouseButton: .left) {
                hover.post(tap: .cghidEventTap)
                pump(0.35)
            } else {
                try AX.perform(kAXPressAction, on: item)
            }
            menu = try wait.until("cowwai submenu \(title)", timeout: 2) {
                AX.children(item).first { AX.pid($0) == pid && AX.role($0) == kAXMenuRole }
            }
        }
        throw AcceptanceError("Missing cowwai menu path")
    }

    private func dismiss(_ menu: AXUIElement, from entry: AXUIElement) throws {
        guard isShowing(menu, from: entry) else { return }
        _ = AXUIElementPerformAction(menu, kAXCancelAction as CFString)
        pump(0.06)
        if isShowing(menu, from: entry) {
            if let point = verifiedPoint(for: entry) {
                try Input.click(point)
            } else {
                try Input.key(kVK_Escape, to: pid)
            }
        }
        try wait.check("cowwai status menu to close", timeout: 2) { !isShowing(menu, from: entry) }
    }
}
