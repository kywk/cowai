import AppKit
import Darwin
import KawaiCore

@main
struct KawaiMenuTests {
    @MainActor static func main() {
        do {
            try removesSafariBFromTheVisibleCommand()
            try fallsBackToAXWithoutARowFrame()
        } catch {
            log("FAIL \(error)")
            exit(1)
        }
    }

    @MainActor private static func removesSafariBFromTheVisibleCommand() throws {
        let a = GroupID("a"), b = GroupID("b")
        let safariA = WindowID(processID: 10, token: "Safari A")
        let safariB = WindowID(processID: 10, token: "Safari B")
        let companionA = WindowID(processID: 20, token: "Companion A")
        let companionB = WindowID(processID: 20, token: "Companion B")
        var model = GroupSwitchModel()
        try model.createGroup(a, name: "Acceptance A")
        try model.createGroup(b, name: "Acceptance B")
        try model.assign(safariA, to: a)
        try model.assign(companionA, to: a)
        try model.assign(safariB, to: b)
        try model.assign(companionB, to: b)
        var delivered: WindowID?

        func panelMenu(for window: WindowID) -> NSMenu {
            let menu = NSMenu(title: "Kawai 指令")
            menu.autoenablesItems = false
            menu.addItem(withTitle: "群組與視窗排列", action: nil, keyEquivalent: "")
            GroupMenu.populate(menu, groups: Array(model.groups.values), active: nil,
                               windowGroup: model.group(containing: window), windowAvailable: true, canSwitch: true,
                               create: { _ in }, rename: { _, _ in }, assign: { _ in },
                               remove: {
                                   delivered = window
                                   model.remove(window)
                               }, select: { _ in }, addOptions: { _, _ in })
            return menu
        }

        let title = "將目前視窗移出群組"
        let menu = panelMenu(for: safariB)
        guard let remove = menu.item(withTitle: title), remove.isEnabled,
              let target = remove.target as? NSObject, let action = remove.action else {
            throw AcceptanceError("The panel did not expose an enabled remove command")
        }
        let row = CGRect(x: 1010, y: 180, width: 200, height: 20)

        try KawaiMenu.activate(frame: row, click: { point in
            try require(point == CGPoint(x: 1110, y: 190), "The click missed the remove command")
            _ = target.perform(action)
        }, press: {
            // Replay a press that returns control without invoking the visible command.
        })

        let reopened = panelMenu(for: safariB)
        let groups = reopened.items.map(\.title).filter { $0.hasPrefix("Acceptance ") }
        try require(groups == ["Acceptance A (2)", "Acceptance B (1)"],
                    "Expected A (2), B (1) after removing Safari B. Observed \(groups)")
        try require(delivered == safariB && model.group(containing: safariB) == nil &&
                    model.groups[a]?.members == [safariA, companionA] && model.groups[b]?.members == [companionB],
                    "The command did not remove exactly Safari B")
        try require(reopened.item(withTitle: title)?.isEnabled == false, "Removed Safari B still has an enabled remove command")
        log("PASS remove command received Safari B, and reopening showed A (2), B (1)")
    }

    @MainActor private static func fallsBackToAXWithoutARowFrame() throws {
        for frame in [nil, CGRect.zero] {
            var pressed = false
            try KawaiMenu.activate(frame: frame, click: { _ in
                throw AcceptanceError("Clicked a command with no usable frame")
            }, press: { pressed = true })
            try require(pressed, "The command without a usable frame did not use AX press")
        }
        log("PASS AX fallback for commands without a usable frame")
    }
}
