import AppKit
import CowwaiCore

@main
@MainActor
struct CowwaiApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = CowwaiMenuApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class CowwaiMenuApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let coordinator = CowwaiCoordinator(store: AppStateStore())
    private var statusItem: NSStatusItem?
    private var showingQuitFailure = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "local.cowwai.WindowManager.statusItem"
        let image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: "Cowwai")
        image?.isTemplate = true
        item.button?.image = image ?? NSImage(named: NSImage.actionTemplateName)
        item.button?.imagePosition = .imageLeading
        item.button?.title = coordinator.currentGroupName ?? ""
        coordinator.onCurrentGroupNameChange = { [weak button = item.button] name in
            button?.title = name ?? ""
        }
        item.button?.setAccessibilityLabel("Cowwai")
        item.button?.setAccessibilityIdentifier("CowwaiStatusItem")
        item.button?.toolTip = "Cowwai 視窗群組"
        let menu = NSMenu(title: "Cowwai")
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        statusItem = item
        coordinator.start()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !showingQuitFailure else { return .terminateCancel }
        statusItem?.button?.isEnabled = false
        return coordinator.requestQuit { [weak self] success in
            if !success { self?.showingQuitFailure = true }
            sender.reply(toApplicationShouldTerminate: success)
            if !success {
                // Present the choices after AppKit leaves its deferred-termination loop.
                RunLoop.main.perform(inModes: [.default]) { [weak self] in
                    MainActor.assumeIsolated { self?.offerFailedQuitChoices(sender) }
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { coordinator.stop() }

    private func offerFailedQuitChoices(_ app: NSApplication) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "無法儲存復原配置"
        alert.informativeText = "仍有復原變更待儲存。放棄後，這些變更將無法於重啟時復原。"
        alert.addButton(withTitle: "重試並結束")
        alert.addButton(withTitle: "繼續使用").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "放棄未存變更並結束")
        if #available(macOS 14, *) {
            app.activate()
        } else {
            app.activate(ignoringOtherApps: true)
        }

        let choice = alert.runModal()
        showingQuitFailure = false
        switch choice {
        case .alertFirstButtonReturn:
            app.terminate(nil)
        case .alertThirdButtonReturn:
            coordinator.discardAfterFailedQuit()
            app.terminate(nil)
        default:
            coordinator.continueAfterFailedQuit()
            statusItem?.button?.isEnabled = true
            coordinator.start()
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        coordinator.namingDialog.interrupt()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let app = coordinator
        guard !app.isQuitting else { menu.removeAllItems(); return }
        app.refreshAccess()
        let focused = app.currentWindow()
        let handle = focused?.handle ?? app.focusedHandle()
        let group = focused.flatMap { app.model.group(containing: $0.id) }

        menu.removeAllItems()
        if let feedback = app.feedback { label(feedback, in: menu) }
        if !app.isTrusted {
            GroupMenu.add("開啟輔助使用權限…", to: menu, symbol: "accessibility") { app.requestAccess() }
        } else if !app.dragMonitoring {
            GroupMenu.add("啟用拖曳監聽…", to: menu) { app.requestDragAccess() }
        }

        GroupMenu.populate(menu, groups: Array(app.model.groups.values), active: app.model.activeGroupID,
                           windowGroup: group, windowAvailable: focused != nil, canSwitch: app.isTrusted,
                           create: { app.nameGroup("建立群組", save: app.create) },
                           rename: { group in
                               app.nameGroup("重新命名群組", initial: group.name) { app.rename(group.id, to: $0) }
                           },
                           delete: { app.delete($0) },
                           assign: { if let focused { app.assign(focused.id, to: $0) } },
                           remove: { if let focused { app.remove(focused.id) } },
                           select: { app.select($0, from: handle) }) { group, actions in
            self.addGroupOptions(group, in: actions, focused: focused)
        }
        app.addRecoveryMenu(to: menu, focused: handle)

        menu.addItem(.separator())
        addTilingCommands(to: menu, focused: focused)
        menu.addItem(.separator())
        let toggle = GroupMenu.add("實驗性原生桌面識別", to: menu) { app.toggleExperimentalSpaces() }
        toggle.state = app.state.experimentalSpaces ? .on : .off
        toggle.toolTip = "使用 macOS 私有 API 辨識桌面，啟用自動切組與配置復原。"
        switch app.spaceStatus {
        case .identified: label("依原生桌面儲存配置", in: menu)
        case .settling: label("正在確認目前桌面…", in: menu)
        default: label("公開模式 · 可見視窗操作", in: menu)
        }

        menu.addItem(.separator())
        let quit = GroupMenu.add("結束 Cowwai", to: menu) { NSApp.terminate(nil) }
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
                let symbol: String?
                switch command.action {
                case .maximize: symbol = "arrow.up.left.and.arrow.down.right"
                case .restore: symbol = "arrow.uturn.backward"
                default: symbol = nil
                }
                let item = GroupMenu.add(command.title, to: target, enabled: focused != nil, symbol: symbol) {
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
