import AppKit
import CowwaiCore
import CowwaiRecovery

/// Build a fresh menu on each opening so actions capture the selected window's context.
@MainActor
enum GroupMenu {
    struct ShortcutIndex {
        private var assignedSlots: [GroupID: Int?] = [:]
        private var occupiedSlots: Set<Int> = []

        init(groups: [AppState.Group]) {
            assignedSlots.reserveCapacity(groups.count)
            for group in groups {
                let id = GroupID(group.id)
                if assignedSlots[id] == nil {
                    // Keep the first setting for a group, including an unassigned slot.
                    assignedSlots[id] = .some(group.shortcut)
                }
                if let slot = group.shortcut { occupiedSlots.insert(slot) }
            }
        }

        func slot(for groupID: GroupID) -> Int? {
            assignedSlots[groupID] ?? nil
        }

        func isAvailable(_ slot: Int, assignedSlot: Int?) -> Bool {
            slot == assignedSlot || !occupiedSlots.contains(slot)
        }
    }

    private struct RecoveryTitle: Hashable {
        let groupID: String
        let rawTitle: String?
    }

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

    static func addShortcuts(for groupID: GroupID, to menu: NSMenu, shortcuts: ShortcutIndex,
                             isRegistered: (Int) -> Bool, setShortcut: @escaping (Int?, GroupID) -> Void) {
        let assignedSlot = shortcuts.slot(for: groupID)
        let binding = assignedSlot.map { isRegistered($0) ? "⌃⌥\($0)" : "⌃⌥\($0) 無法註冊" }
        let choices = subMenu(binding.map { "群組快捷鍵（\($0)）" } ?? "群組快捷鍵", in: menu)
        add("無", to: choices) { setShortcut(nil, groupID) }.state = assignedSlot == nil ? .on : .off
        for slot in GroupHotKeys.slots {
            let available = shortcuts.isAvailable(slot, assignedSlot: assignedSlot)
            add("⌃⌥\(slot)", to: choices, enabled: available) { setShortcut(slot, groupID) }
                .state = assignedSlot == slot ? .on : .off
        }
    }

    static func addRecoveryPicker(to menu: NSMenu, unresolved: [UnresolvedMember<WindowID>],
                                  groups: [GroupID: WindowGroup], positions: [WindowID: CGPoint], focusedID: WindowID?,
                                  appName: (String) -> String, rebind: @escaping (UUID, WindowID) -> Void) {
        // RecoveryState guarantees unique member IDs. Count raw titles before applying display fallbacks.
        var titleCounts: [RecoveryTitle: Int] = [:]
        titleCounts.reserveCapacity(unresolved.count)
        for entry in unresolved {
            let key = RecoveryTitle(groupID: entry.groupID, rawTitle: entry.member.title)
            titleCounts[key, default: 0] += 1
        }

        let picker = subMenu("重新綁定視窗（\(unresolved.count)）", in: menu)
        for (slot, entry) in unresolved.enumerated() {
            let group = groups[GroupID(entry.groupID)]?.name ?? entry.groupID
            let memberID = entry.member.id
            let appName = appName(entry.member.identity.appID)
            let title = entry.member.title.flatMap { $0.isEmpty ? nil : $0 } ?? appName
            let key = RecoveryTitle(groupID: entry.groupID, rawTitle: entry.member.title)
            let hasDuplicateTitle = titleCounts[key, default: 0] > 1
            let memberLabel = hasDuplicateTitle ? "\(title)（\(slot + 1)）" : title
            let submenu = subMenu("\(group) · \(memberLabel)", in: picker)
            if let focusedID, entry.candidates[focusedID] != nil {
                add("使用目前視窗", to: submenu) { rebind(memberID, focusedID) }
            }
            if entry.candidates.isEmpty {
                add("尚無可選視窗（\(appName)）", to: submenu, enabled: false) {}
            }
            let candidates = entry.candidates.sorted { lhs, rhs in
                (lhs.value.title ?? "", lhs.key.processID, lhs.key.token) <
                    (rhs.value.title ?? "", rhs.key.processID, rhs.key.token)
            }
            for (index, candidate) in candidates.enumerated() {
                let (windowID, window) = candidate
                let title = window.title.flatMap { $0.isEmpty ? nil : $0 } ?? appName
                let label: String
                if candidates.count == 1 {
                    label = title
                } else if let origin = positions[windowID] {
                    let position = String(format: "%.0f, %.0f", Double(origin.x), Double(origin.y))
                    label = "\(title)（\(index + 1) · \(position)）"
                } else {
                    label = "\(title)（\(index + 1)）"
                }
                add(label, to: submenu) { rebind(memberID, windowID) }
            }
        }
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
