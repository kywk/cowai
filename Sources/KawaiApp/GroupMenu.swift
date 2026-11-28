import AppKit
import KawaiCore

/// Build a fresh menu on each opening so actions capture the selected window's context.
@MainActor
enum GroupMenu {
    static func populate(_ menu: NSMenu, groups: [WindowGroup], active: GroupID?,
                         create: @escaping (String) -> Void,
                         rename: @escaping (GroupID, String) -> Void,
                         assign: @escaping (GroupID) -> Void,
                         remove: @escaping () -> Void,
                         select: @escaping (GroupID) -> Void) {
        add("建立群組…", to: menu) {
            if let name = askName("建立群組") { create(name) }
        }
        for group in groups.sorted(by: { ($0.name, $0.id.rawValue) < ($1.name, $1.id.rawValue) }) {
            let item = NSMenuItem(title: group.name, action: nil, keyEquivalent: "")
            item.state = group.id == active ? .on : .off
            let actions = NSMenu()
            add("切換至此群組", to: actions) { select(group.id) }
            add("將目前視窗加入此群組", to: actions) { assign(group.id) }
            add("重新命名…", to: actions) {
                if let name = askName("重新命名群組", initial: group.name) { rename(group.id, name) }
            }
            item.submenu = actions
            menu.addItem(item)
        }
        add("將目前視窗移出群組", to: menu, perform: remove)
    }

    static func add(_ title: String, to menu: NSMenu, perform: @escaping () -> Void) {
        menu.addItem(CommandItem(title, perform: perform))
    }

    private static func askName(_ title: String, initial: String = "") -> String? {
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(string: initial)
        field.frame.size = NSSize(width: 250, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "儲存")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

@MainActor
private final class CommandItem: NSMenuItem {
    private let performCommand: () -> Void
    init(_ title: String, perform: @escaping () -> Void) {
        self.performCommand = perform
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("Programmatic menu item") }
    @objc private func invoke() { performCommand() }
}
