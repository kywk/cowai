import AppKit
import ApplicationServices
import Carbon

@MainActor
final class KawaiMenu {
    private let pid: pid_t
    private let app: AXUIElement
    private let wait: Wait

    init(pid: pid_t, wait: Wait) {
        self.pid = pid
        app = AX.app(pid)
        self.wait = wait
    }

    func inspect<T>(_ read: ([AXUIElement]) throws -> T) throws -> T {
        let menu = try open()
        defer { dismiss(menu) }
        return try read(AX.children(menu))
    }

    func perform(_ path: [String]) throws {
        log("Kawai command " + path.joined(separator: " / "))
        let menu = try open()
        do {
            let item = try item(at: path, in: menu)
            try require(AX.get(item, kAXEnabledAttribute, as: Bool.self) == true,
                        "Kawai menu command disabled: \(path.joined(separator: " / "))")
            // Use the normal menu-tracking path when the command has a visible row.
            try Self.activate(frame: AX.frame(item), click: Input.click) {
                log("Kawai command has no row frame, sending AXPress")
                try AX.perform(kAXPressAction, on: item)
            }
            pump(0.2)
        } catch {
            dismiss(menu)
            throw error
        }
    }

    static func activate(frame: CGRect?, click: (CGPoint) throws -> Void, press: () throws -> Void) throws {
        if let frame, !frame.isEmpty {
            try click(CGPoint(x: frame.midX, y: frame.midY))
        } else {
            try press()
        }
    }

    func create(_ name: String) throws {
        try perform(["建立群組…"])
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
        let menu = try open()
        defer { dismiss(menu) }
        _ = try item(at: [group, "群組快捷鍵（⌃⌥\(slot)）"], in: menu)
    }

    private func open() throws -> AXUIElement {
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
            return (shown + AX.children(status)).first { AX.role($0) == kAXMenuRole
                && AX.children($0).contains { AX.title($0) == "建立群組…" } }
        }
        try Self.activate(frame: AX.frame(status), click: Input.click) {
            try AX.perform(kAXPressAction, on: status)
        }
        return try wait.until("Kawai's open command menu", visibleMenu)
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

    private func dismiss(_ menu: AXUIElement) {
        if AXUIElementPerformAction(menu, kAXCancelAction as CFString) != .success {
            try? Input.key(kVK_Escape, to: pid)
        }
        pump(0.06)
    }
}
