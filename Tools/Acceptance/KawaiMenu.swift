import AppKit
import ApplicationServices
import Carbon

@MainActor
final class KawaiMenu {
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
        log("Kawai command \(command)")
        try withMenu { menu in
            let item = try item(at: path, in: menu)
            try require(AX.get(item, kAXEnabledAttribute, as: Bool.self) == true,
                        "Kawai menu command disabled: \(command)")
            try AX.perform(kAXPressAction, on: item)
            pump(0.2)
        }
    }

    func create(_ name: String) throws {
        try perform([Self.createCommand])
        let controls = try wait.until("Kawai naming dialog") {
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
        try wait.check("Kawai name field focus") { isNamingDialogFrontmost() && AX.equals(AX.focusedElement(app), field) }
        try Input.text(name)
        try wait.check("typed Kawai group name") { isNamingDialogFrontmost() && AX.value(field) == name }
        try AX.perform(kAXPressAction, on: save)
        try wait.check("Kawai naming dialog to close") { !AX.equals(AX.focusedWindow(app), dialog) }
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
        let status = try wait.until("Kawai command entry (pid \(pid), windows \(AX.windows(app)?.map(AX.title) ?? []))") {
            if let bar = AX.element(app, kAXExtrasMenuBarAttribute) {
                let items = AX.children(bar).filter { [kAXMenuBarItemRole, kAXButtonRole].contains(AX.role($0)) }
                if let item = items.first(where: { AX.title($0).contains("Kawai")
                    || AX.get($0, kAXDescriptionAttribute, as: String.self)?.contains("Kawai") == true })
                    ?? (items.count == 1 ? items.first : nil) { return item }
            }
            for panel in AX.windows(app) ?? [] where AX.title(panel) == "Kawai" {
                if let button = AX.children(panel).first(where: { AX.role($0) == kAXMenuButtonRole }) { return button }
            }
            return nil as AXUIElement?
        }
        func visibleMenu() -> AXUIElement? {
            let shown = AX.element(status, kAXShownMenuUIElementAttribute).map { [$0] } ?? []
            return (shown + AX.children(status)).first { AX.role($0) == kAXMenuRole && isShowing($0) }
        }
        if let frame = AX.frame(status) {
            try Input.click(CGPoint(x: frame.midX, y: frame.midY))
        } else {
            try AX.perform(kAXPressAction, on: status)
        }
        return (try wait.until("Kawai's open command menu", visibleMenu), status)
    }

    private func isShowing(_ menu: AXUIElement) -> Bool {
        // AppKit can expose the previous menu's AX children after tracking has ended.
        guard let row = AX.children(menu).first(where: { AX.title($0) == Self.createCommand }),
              let frame = AX.frame(row) else { return false }
        var hit: AXUIElement?
        return AXUIElementCopyElementAtPosition(AX.system, Float(frame.midX), Float(frame.midY), &hit) == .success
            && AX.equals(hit, row)
    }

    private func item(at path: [String], in root: AXUIElement) throws -> AXUIElement {
        var menu = root
        for (index, title) in path.enumerated() {
            let item = try wait.until("Kawai menu item \(title)", timeout: 2) {
                AX.children(menu).first { AX.title($0) == title }
            }
            if index == path.count - 1 { return item }
            if let frame = AX.frame(item), !frame.isEmpty,
               let hover = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                                   mouseCursorPosition: CGPoint(x: frame.midX, y: frame.midY), mouseButton: .left) {
                hover.post(tap: .cghidEventTap)
                pump(0.35)
            } else {
                try AX.perform(kAXPressAction, on: item)
            }
            menu = try wait.until("Kawai submenu \(title)", timeout: 2) {
                AX.children(item).first { AX.role($0) == kAXMenuRole }
            }
        }
        throw AcceptanceError("Missing Kawai menu path")
    }

    private func dismiss(_ menu: AXUIElement, from entry: AXUIElement) throws {
        guard isShowing(menu) else { return }
        let result = AXUIElementPerformAction(menu, kAXCancelAction as CFString)
        pump(0.06)
        if isShowing(menu) {
            // A successful AXCancel can leave the floating menu tracking. Clicking its
            // entry releases tracking and lets AppKit deliver the selected command.
            if let frame = AX.frame(entry) {
                try Input.click(CGPoint(x: frame.midX, y: frame.midY))
            } else if result != .success {
                try Input.key(kVK_Escape, to: pid)
            }
        }
        try wait.check("Kawai command menu to close", timeout: 2) { !isShowing(menu) }
    }
}
