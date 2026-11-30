import AppKit
import CowwaiCore

/// Build a fresh menu on each opening so actions capture the selected window's context.
@MainActor
enum GroupMenu {
    static func populate(_ menu: NSMenu, groups: [WindowGroup], active: GroupID?,
                         windowGroup: GroupID?, windowAvailable: Bool, canSwitch: Bool,
                         create: @escaping () -> Void,
                         rename: @escaping (WindowGroup) -> Void,
                         delete: @escaping (GroupID) -> Void,
                         assign: @escaping (GroupID) -> Void,
                         remove: @escaping () -> Void,
                         select: @escaping (GroupID) -> Void,
                         addOptions: (WindowGroup, NSMenu) -> Void) {
        add("建立群組…", to: menu, symbol: "rectangle.stack.badge.plus", perform: create)
        for group in groups.sorted(by: { ($0.name, $0.id.rawValue) < ($1.name, $1.id.rawValue) }) {
            let item = NSMenuItem(title: "\(group.name) (\(group.members.count))", action: nil, keyEquivalent: "")
            item.state = group.id == active ? .on : .off
            let actions = NSMenu()
            actions.autoenablesItems = false
            add("切換至此群組", to: actions, enabled: canSwitch && !group.members.isEmpty) { select(group.id) }
            let assignTitle = windowGroup == nil ? "將目前視窗加入此群組" : "將目前視窗移至此群組"
            add(assignTitle, to: actions, enabled: windowAvailable && windowGroup != group.id) { assign(group.id) }
            add("重新命名…", to: actions) { rename(group) }
            addOptions(group, actions)
            actions.addItem(.separator())
            add("刪除群組", to: actions) { delete(group.id) }
            item.submenu = actions
            menu.addItem(item)
        }
        add("將目前視窗移出群組", to: menu, enabled: windowGroup != nil, perform: remove)
    }

    @discardableResult
    static func add(_ title: String, to menu: NSMenu, enabled: Bool = true, symbol: String? = nil,
                    perform: @escaping () -> Void) -> NSMenuItem {
        let item = CommandItem(title, perform: perform)
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        item.isEnabled = enabled
        menu.addItem(item)
        return item
    }

    static func subMenu(_ title: String, in menu: NSMenu) -> NSMenu {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let actions = NSMenu()
        actions.autoenablesItems = false
        item.submenu = actions
        menu.addItem(item)
        return actions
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
