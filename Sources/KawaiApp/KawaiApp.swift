import AppKit
import KawaiCore

@main
@MainActor
struct KawaiApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = KawaiMenuApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class KawaiMenuApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let coordinator = KawaiCoordinator(store: AppStateStore())
    private var statusItem: NSStatusItem?
    private var commandPanel: NSPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: "Kawai") {
            image.isTemplate = true
            item.button?.image = image
        } else {
            item.button?.title = "Kawai"
        }
        item.button?.toolTip = "Kawai 視窗群組"
        let menu = NSMenu(title: "Kawai")
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        statusItem = item
        coordinator.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, (self.statusItem?.button?.window?.frame.height ?? 0) < 1 else { return }
            self.showCommandPanel()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showCommandPanel()
        return true
    }

    private func showCommandPanel() {
        if let commandPanel { commandPanel.orderFrontRegardless(); return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 210, height: 54),
                            styleMask: [.titled, .closable, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Kawai"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace]
        let button = NSPopUpButton(frame: NSRect(x: 12, y: 12, width: 186, height: 30), pullsDown: true)
        let menu = NSMenu(title: "Kawai 指令")
        menu.autoenablesItems = false
        menu.delegate = self
        menu.addItem(withTitle: "群組與視窗排列", action: nil, keyEquivalent: "")
        button.menu = menu
        button.setAccessibilityLabel("Kawai 指令")
        panel.contentView?.addSubview(button)
        if let area = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: area.maxX - 222, y: area.maxY - 12))
        }
        commandPanel = panel
        panel.orderFrontRegardless()
    }

    func applicationWillTerminate(_ notification: Notification) { coordinator.stop() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let app = coordinator
        app.refreshAccess()
        app.refreshRecovery(applyFrames: false)
        let focused = app.currentWindow()
        let handle = focused?.handle ?? app.focusedHandle()
        let group = focused.flatMap { app.model.group(containing: $0.id) }

        menu.removeAllItems()
        if menu.title == "Kawai 指令" {
            menu.addItem(withTitle: "群組與視窗排列", action: nil, keyEquivalent: "")
        }
        if let feedback = app.feedback { label(feedback, in: menu) }
        if !app.isTrusted {
            GroupMenu.add("開啟輔助使用權限…", to: menu) { app.requestAccess() }
        } else if !app.dragMonitoring {
            GroupMenu.add("啟用拖曳監聽…", to: menu) { app.requestDragAccess() }
        }

        GroupMenu.populate(menu, groups: Array(app.model.groups.values), active: app.model.activeGroupID,
                           windowGroup: group, windowAvailable: focused != nil, canSwitch: app.isTrusted,
                           create: { app.create($0) }, rename: { app.rename($0, to: $1) },
                           assign: { if let focused { app.assign(focused.id, to: $0) } },
                           remove: { if let focused { app.remove(focused.id) } },
                           select: { app.select($0, from: handle) }) { group, actions in
            self.addGroupOptions(group, in: actions, focused: focused)
        }
        app.addRecoveryMenu(to: menu, focused: handle)

        menu.addItem(.separator())
        addTilingCommands(to: GroupMenu.subMenu("視窗排列", in: menu), focused: focused)
        let toggle = GroupMenu.add("實驗性原生桌面識別", to: menu) { app.toggleExperimentalSpaces() }
        toggle.state = app.state.experimentalSpaces ? .on : .off
        toggle.toolTip = "使用 macOS 私有 API 辨識桌面，啟用自動切組與配置復原。"
        switch app.spaceStatus {
        case .identified: label("依原生桌面儲存配置", in: menu)
        case .settling: label("正在確認目前桌面…", in: menu)
        default: label("公開模式 · 可見視窗操作", in: menu)
        }

        menu.addItem(.separator())
        let quit = GroupMenu.add("結束 Kawai", to: menu) { NSApp.terminate(nil) }
        quit.keyEquivalent = "q"
        quit.keyEquivalentModifierMask = .command
    }

    private func addGroupOptions(_ group: WindowGroup, in menu: NSMenu, focused: LiveWindow?) {
        let app = coordinator
        menu.addItem(.separator())
        let assignedSlot = app.state.groups.first { $0.id == group.id.rawValue }?.shortcut
        let binding = assignedSlot.map { app.groupKeys.isRegistered($0) ? "⌃⌥\($0)" : "⌃⌥\($0) 無法註冊" }
        let shortcuts = GroupMenu.subMenu(binding.map { "群組快捷鍵（\($0)）" } ?? "群組快捷鍵", in: menu)
        GroupMenu.add("無", to: shortcuts) { app.setShortcut(nil, for: group.id) }.state = assignedSlot == nil ? .on : .off
        for slot in GroupHotKeys.slots {
            let available = slot == assignedSlot || !app.state.groups.contains { $0.shortcut == slot }
            GroupMenu.add("⌃⌥\(slot)", to: shortcuts, enabled: available) { app.setShortcut(slot, for: group.id) }
                .state = assignedSlot == slot ? .on : .off
        }

        let canEdit = focused.map { group.members.contains($0.id) } == true
        let layout = GroupMenu.subMenu("此顯示器的配置", in: menu)
        GroupMenu.add("儲存目前窗格", to: layout, enabled: canEdit && focused?.location != nil) {
            if let focused { app.capture(group.id, near: focused.id) }
        }
        let canSplit = canEdit && group.members.count >= 2
        GroupMenu.add("左右均分", to: layout, enabled: canSplit) {
            if let focused { app.split(.leftRight, groupID: group.id, near: focused.id) }
        }
        GroupMenu.add("左右 60/40", to: layout, enabled: canSplit) {
            if let focused { app.split(.leftRight, firstShare: 0.6, groupID: group.id, near: focused.id) }
        }
        GroupMenu.add("上下均分", to: layout, enabled: canSplit) {
            if let focused { app.split(.topBottom, groupID: group.id, near: focused.id) }
        }
    }

    private func addTilingCommands(to menu: NSMenu, focused: LiveWindow?) {
        let app = coordinator
        for (title, commands) in TilingCommand.sections {
            let target = title.map { GroupMenu.subMenu($0, in: menu) } ?? menu
            for command in commands {
                let item = GroupMenu.add(command.title, to: target, enabled: focused != nil) {
                    if let focused { app.tiling.perform(command.action, on: focused.tiling) }
                }
                if app.registeredTilingKeys[command.hotKey] != nil {
                    item.keyEquivalent = command.keyEquivalent
                    item.keyEquivalentModifierMask = command.modifiers
                }
            }
        }
    }

    private func label(_ title: String, in menu: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }
}
