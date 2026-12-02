import AppKit
import CowwaiCore
import CowwaiRecovery
import Testing
@testable import CowwaiApp

@MainActor
struct GroupMenuTests {
    @Test func shortcutsKeepOrderingAvailabilityAndTargetsAcrossOpenings() throws {
        let a = GroupID("a")
        let b = GroupID("b")
        let focused = WindowID(processID: 42, token: "a")
        var model = GroupSwitchModel()
        try model.createGroup(b, name: "Work")
        try model.createGroup(a, name: "Work")
        try model.assign(focused, to: a)
        try model.assign(WindowID(processID: 42, token: "b"), to: b)
        let groups = try [#require(model.groups[b]), #require(model.groups[a])]
        var settings: [AppState.Group] = [
            .init(id: a.rawValue, name: "Work", shortcut: 1),
            .init(id: b.rawValue, name: "Work", shortcut: 2),
            .init(id: "hidden", name: "Hidden", shortcut: 4),
            .init(id: a.rawValue, name: "Duplicate", shortcut: 5)
        ]
        var changedGroups: [GroupID] = []
        var changedSlots: [Int?] = []

        func openMenu() -> NSMenu {
            let menu = NSMenu()
            menu.autoenablesItems = false
            let shortcuts = GroupMenu.ShortcutIndex(groups: settings)
            GroupMenu.populate(menu, groups: groups, active: a, windowGroup: a,
                               windowAvailable: true, canSwitch: true, create: {}, rename: { _ in },
                               delete: { _ in }, assign: { _ in }, remove: {}, select: { _ in }) { group, actions in
                GroupMenu.addShortcuts(for: group.id, to: actions, shortcuts: shortcuts,
                                       isRegistered: { $0 == 1 }) { slot, id in
                    changedGroups.append(id)
                    changedSlots.append(slot)
                }
            }
            return menu
        }

        let first = openMenu()
        #expect(first.items.map(\.title) == ["建立群組…", "Work (1)", "Work (1)", "將目前視窗移出群組"])
        #expect(first.items.map(\.state) == [.off, .on, .off, .off])
        let aOptions = try #require(first.item(at: 1)?.submenu)
        let bOptions = try #require(first.item(at: 2)?.submenu)
        #expect(aOptions.items.map(\.title) == [
            "切換至此群組", "將目前視窗移至此群組", "重新命名…", "群組快捷鍵（⌃⌥1）", "", "刪除群組"
        ])
        #expect(bOptions.item(at: 3)?.title == "群組快捷鍵（⌃⌥2 無法註冊）")
        let aShortcuts = try #require(aOptions.item(at: 3)?.submenu)
        let bShortcuts = try #require(bOptions.item(at: 3)?.submenu)
        expectShortcuts(aShortcuts, selected: 1, disabled: [2, 4, 5])
        expectShortcuts(bShortcuts, selected: 2, disabled: [1, 4, 5])
        try invoke(bShortcuts.item(at: 3))
        try invoke(aShortcuts.item(at: 0))
        #expect(changedGroups == [b, a])
        #expect(changedSlots == [3, nil])

        settings[0].shortcut = nil
        settings[1].shortcut = 3
        let reopened = openMenu()
        let newA = try #require(reopened.item(at: 1)?.submenu?.item(at: 3))
        let newB = try #require(reopened.item(at: 2)?.submenu?.item(at: 3))
        #expect(newA.title == "群組快捷鍵")
        #expect(newB.title == "群組快捷鍵（⌃⌥3 無法註冊）")
        expectShortcuts(try #require(newA.submenu), selected: 0, disabled: [3, 4, 5])
        expectShortcuts(try #require(newB.submenu), selected: 3, disabled: [4, 5])
    }

    @Test func recoveryKeepsRawTitleDistinctionsCandidateOrderAndTargets() throws {
        let work = GroupID("work")
        let editor = RecoveryWindowIdentity(appID: "example.editor")
        let writer = RecoveryWindowIdentity(appID: "example.writer")
        let first = SavedMember(identity: editor, title: "Twin")
        let last = SavedMember(identity: editor, title: "Twin")
        let otherGroup = SavedMember(identity: writer, title: "Twin")
        let saved = try RecoveryState(groups: [
            SavedGroup(id: work.rawValue, name: "Old name", members: [
                first, SavedMember(identity: editor), SavedMember(identity: editor, title: ""), last
            ]),
            SavedGroup(id: "unlisted", name: "Unlisted", members: [
                otherGroup, SavedMember(identity: .init(appID: "example.missing"))
            ])
        ])
        let empty = WindowID(processID: 99, token: "empty")
        let firstTwin = WindowID(processID: 41, token: "z")
        let focusedTwin = WindowID(processID: 42, token: "a")
        let lastTwin = WindowID(processID: 42, token: "b")
        let single = WindowID(processID: 43, token: "single")
        let twin = ObservedRecoveryWindow(identity: editor, title: "Twin")
        var rebinder = WindowRebinder<WindowID>()
        rebinder.reconcile(saved, windows: [
            empty: .init(identity: editor, title: ""), lastTwin: twin, firstTwin: twin, focusedTwin: twin,
            single: .init(identity: writer)
        ])
        var model = GroupSwitchModel()
        try model.createGroup(work, name: "Work")
        let menu = NSMenu()
        menu.autoenablesItems = false
        let names = [editor.appID: "Editor", writer.appID: "Writer"]
        var selectedMembers: [UUID] = []
        var selectedWindows: [WindowID] = []
        GroupMenu.addRecoveryPicker(to: menu, unresolved: rebinder.unresolved, groups: model.groups,
                                    positions: [firstTwin: CGPoint(x: 12.2, y: -7.8), single: .zero], focusedID: focusedTwin,
                                    appName: { names[$0] ?? $0 }) { memberID, windowID in
            selectedMembers.append(memberID)
            selectedWindows.append(windowID)
        }

        #expect(menu.items.map(\.title) == ["重新綁定視窗（6）"])
        let picker = try #require(menu.item(at: 0)?.submenu)
        #expect(picker.items.map(\.title) == [
            "Work · Twin（1）", "Work · Editor", "Work · Editor", "Work · Twin（4）",
            "unlisted · Twin", "unlisted · example.missing"
        ])
        let firstChoices = try #require(picker.item(at: 0)?.submenu)
        #expect(firstChoices.items.map(\.title) == [
            "使用目前視窗", "Editor（1）", "Twin（2 · 12, -8）", "Twin（3）", "Twin（4）"
        ])
        #expect(firstChoices.items.allSatisfy { $0.isEnabled && $0.state == .off })
        for item in firstChoices.items { try invoke(item) }

        let lastChoices = try #require(picker.item(at: 3)?.submenu)
        try invoke(lastChoices.item(at: 2))
        let singleChoices = try #require(picker.item(at: 4)?.submenu)
        #expect(singleChoices.items.map(\.title) == ["Writer"])
        try invoke(singleChoices.item(at: 0))

        let noChoices = try #require(picker.item(at: 5)?.submenu)
        #expect(noChoices.items.map(\.title) == ["尚無可選視窗（example.missing）"])
        #expect(noChoices.items.map(\.isEnabled) == [false])
        #expect(selectedMembers == Array(repeating: first.id, count: 5) + [last.id, otherGroup.id])
        #expect(selectedWindows == [focusedTwin, empty, firstTwin, focusedTwin, lastTwin, firstTwin, single])
    }

    private func expectShortcuts(_ menu: NSMenu, selected: Int, disabled: Set<Int>) {
        let titles = ["無"] + (1...9).map { "⌃⌥\($0)" }
        #expect(menu.items.map(\.title) == titles)
        #expect(menu.items.map(\.state) == titles.indices.map { $0 == selected ? .on : .off })
        #expect(menu.items.map(\.isEnabled) == titles.indices.map { !disabled.contains($0) })
    }

    private func invoke(_ item: NSMenuItem?) throws {
        let item = try #require(item)
        let target = try #require(item.target as? NSObject)
        let action = try #require(item.action)
        _ = target.perform(action)
    }
}
