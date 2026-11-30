import Testing
import CowwaiCore

struct GroupSwitchReplayTests {
    private let a = GroupID("A")
    private let b = GroupID("B")
    private let desk1 = SpaceID("desk-1")
    private let desk2 = SpaceID("desk-2")
    private let mainDisplay = DisplayID("built-in")
    private let secondDisplay = DisplayID("external")

    private let safariA = (id: WindowID(processID: 42, token: "window-1"), title: "Start Page")
    private let safariB = (id: WindowID(processID: 42, token: "window-2"), title: "Start Page")
    private let editor = WindowID(processID: 67, token: "window-1")
    private let notes = WindowID(processID: 84, token: "window-1")

    @Test func testSameAppWithDuplicateTitlesSwitchesByWindowAndRemovalLeavesWindowOpen() throws {
        var model = try makeModel()
        try model.renameGroup(a, to: "Development")
        try model.renameGroup(b, to: "Writing")
        let layout = split(.leftRight, ratio: 0.6, safariB.id, notes)
        try model.setLayout(layout, for: b, at: mainOnDesk1)

        #expect(safariA.title == safariB.title)
        #expect(safariA.id.processID == safariB.id.processID)
        #expect(model.group(containing: safariA.id) == a)
        #expect(model.group(containing: safariB.id) == b)

        let planACandidate = model.handle(.focus(.window(safariA.id), origin: .user), at: 1)

        let planA = try #require(planACandidate)
        #expect(planA.windowsToRaise == [editor, safariA.id])
        model.handle(.completed(planA.id, focusedWindow: safariA.id), at: 2)

        let planBCandidate = model.handle(.focus(.window(safariB.id), origin: .user), at: 3)

        let planB = try #require(planBCandidate)
        #expect(planB.groupID == b)
        #expect(planB.windowsToRaise == [notes, safariB.id])
        #expect(planB.focusTarget == safariB.id)
        #expect(planB.layouts[mainDisplay] == layout)
        model.handle(.completed(planB.id, focusedWindow: safariB.id), at: 4)

        let backToACandidate = model.handle(.focus(.window(safariA.id), origin: .user), at: 5)

        let backToA = try #require(backToACandidate)
        model.handle(.completed(backToA.id, focusedWindow: safariA.id), at: 6)
        model.remove(safariB.id)

        #expect(model.group(containing: safariB.id) == nil)
        #expect(model.groups[b]?.members == [notes])
        #expect(model.groups[b]?.recentMembers == [])
        #expect(model.groups[b]?.layouts[mainOnDesk1] == split(.leftRight, ratio: 0.6, nil, notes))
        #expect(model.workspace.windows[safariB.id]?.availability == .available)
        #expect(model.handle(.focus(.window(safariB.id), origin: .user), at: 7) == nil)
        #expect(model.activeGroupID == a)
        #expect(model.groups[a]?.name == "Development")
        #expect(model.groups[b]?.name == "Writing")
    }

    @Test func testRapidABAReplayIgnoresAppOnlyEventsAndLateExecutorFeedback() throws {
        var model = try makeModel()
        let events: [SwitchEvent] = [
            .focus(.applicationActivated, origin: .unknown),
            .focus(.window(safariA.id), origin: .user),
            .focus(.unresolved, origin: .unknown),
            .focus(.window(safariB.id), origin: .user),
            .focus(.window(safariA.id), origin: .user)
        ]
        let plans = events.enumerated().map { index, event in model.handle(event, at: UInt64(index + 1)) }

        #expect(plans.map { $0?.groupID } == [nil, a, nil, b, a])
        let firstA = try #require(plans[1])
        let planB = try #require(plans[3])
        let lastA = try #require(plans[4])
        #expect(firstA.id.sequence < planB.id.sequence)
        #expect(planB.id.sequence < lastA.id.sequence)
        #expect(!model.isCurrent(firstA.id, at: 5))
        #expect(!model.canPerform(.focus(safariB.id), for: planB.id, at: 5))
        #expect(model.canPerform(.focus(safariA.id), for: lastA.id, at: 5))

        #expect(model.handle(.focus(.window(safariB.id), origin: .executor(planB.id)), at: 6) == nil)
        #expect(model.handle(.focus(.window(editor), origin: .executor(lastA.id)), at: 7) == nil)
        model.handle(.completed(planB.id, focusedWindow: safariB.id), at: 8)
        #expect(model.pendingSwitch == lastA)
        #expect(model.activeGroupID == nil)
        #expect(model.groups[a]?.recentMembers == [safariA.id])

        model.handle(.completed(lastA.id, focusedWindow: safariA.id), at: 9)
        #expect(model.pendingSwitch == nil)
        #expect(model.activeGroupID == a)
    }

    @Test func testNewUserFocusSupersedesPendingTargetAndDialogStopsEffects() throws {
        var model = try makeModel()
        let firstCandidate = model.handle(.focus(.window(safariA.id), origin: .user), at: 1)
        let first = try #require(firstCandidate)

        // The editor can receive executor feedback, but an explicit selection of it wins.
        let secondCandidate = model.handle(.focus(.window(editor), origin: .user), at: 2)
        let second = try #require(secondCandidate)
        #expect(second.groupID == a)
        #expect(second.focusTarget == editor)
        #expect(!model.isCurrent(first.id, at: 2))
        #expect(!model.canPerform(.focus(safariA.id), for: second.id, at: 2))

        #expect(model.handle(.focus(.dialog, origin: .executor(first.id)), at: 3) == nil)
        #expect(model.handle(.focus(.applicationActivated, origin: .unknown), at: 4) == nil)
        #expect(model.pendingSwitch == second)

        #expect(model.handle(.focus(.dialog, origin: .user), at: 5) == nil)
        #expect(model.pendingSwitch == nil)
        #expect(model.activeGroupID == nil)
        #expect(!model.canPerform(.focus(editor), for: second.id, at: 5))

        let recallCandidate = model.handle(.shortcut(b), at: 6)

        let recall = try #require(recallCandidate)
        #expect(model.handle(.focus(.applicationActivated, origin: .user), at: 7) == nil)
        #expect(model.handle(.focus(.unresolved, origin: .unknown), at: 8) == nil)
        #expect(!model.isCurrent(recall.id, at: 8))
        #expect(model.activeGroupID == nil)
    }

    @Test func testClickOnAlreadyFocusedCompanionSupersedesAGroupShortcut() throws {
        var model = try makeModel()
        let shortcut = model.handle(.shortcut(b), at: 1)
        let pending = try #require(shortcut)
        #expect(pending.focusTarget == safariB.id)
        #expect(!model.needsClickConfirmation(for: safariB.id))
        #expect(model.needsClickConfirmation(for: safariA.id))

        // The companion was raised and is already focused. Its click has no new AX window change.
        let confirmed = model.needsClickConfirmation(for: notes)
            ? model.handle(.focus(.window(notes), origin: .user), at: 2) : nil
        let replacement = try #require(confirmed)
        #expect(replacement.groupID == b)
        #expect(replacement.focusTarget == notes)
        #expect(!model.canPerform(.focus(safariB.id), for: pending.id, at: 2))

        model.handle(.completed(replacement.id, focusedWindow: notes), at: 3)
        #expect(!model.needsClickConfirmation(for: notes))
        #expect(model.groups[b]?.recentMembers.first == notes)
    }

    @Test func testShortcutUsesRecencyAmongAvailableWindowsOnTheCurrentSpace() throws {
        var model = try makeModel()
        let third = WindowID(processID: 90, token: "window-1")
        try model.assign(third, to: a)
        var windows = model.workspace.windows
        windows[third] = observed(on: desk1)
        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: desk1, windows: windows)), at: 1)

        let firstCandidate = model.handle(.focus(.window(safariA.id), origin: .user), at: 2)

        let first = try #require(firstCandidate)
        model.handle(.completed(first.id, focusedWindow: safariA.id), at: 3)
        #expect(model.handle(.focus(.window(editor), origin: .user), at: 4) == nil)
        #expect(model.handle(.focus(.window(third), origin: .user), at: 5) == nil)
        #expect(model.groups[a]?.recentMembers == [third, editor, safariA.id])

        windows[third] = observed(on: desk2)
        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: desk1, windows: windows)), at: 6)
        let recallCandidate = model.handle(.shortcut(a), at: 7)
        let recall = try #require(recallCandidate)
        #expect(recall.focusTarget == editor)
        #expect(recall.windowsToRaise == [safariA.id, editor])

        windows[safariB.id] = observed(on: desk1, availability: .minimized)
        windows[notes] = observed(on: desk2)
        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: desk1, windows: windows)), at: 8)
        #expect(model.handle(.shortcut(b), at: 9) == nil)
        #expect(model.pendingSwitch == nil)
        #expect(model.activeGroupID == a)
    }

    @Test func testSpaceAndDisplayLayoutsPreservePanesForUnavailableWindows() throws {
        var model = try makeModel()
        let closed = WindowID(processID: 90, token: "closed")
        let fullScreen = WindowID(processID: 90, token: "full-screen")
        let external = WindowID(processID: 90, token: "external")
        let remoteA = WindowID(processID: 90, token: "remote-1")
        let remoteB = WindowID(processID: 90, token: "remote-2")
        for window in [closed, fullScreen, external, remoteA, remoteB] {
            try model.assign(window, to: a)
        }

        let externalOnDesk1 = LayoutLocation(spaceID: desk1, displayID: secondDisplay)
        let mainOnDesk2 = LayoutLocation(spaceID: desk2, displayID: mainDisplay)
        let desk1Layout = SplitTree.split(direction: .leftRight, ratio: 0.6, first: .pane(safariA.id),
                                          second: split(.topBottom, ratio: 0.5, editor, closed))
        let externalLayout = split(.topBottom, ratio: 0.4, external, fullScreen)
        let desk2Layout = split(.topBottom, ratio: 0.5, remoteA, remoteB)
        try model.setLayout(desk1Layout, for: a, at: mainOnDesk1)
        try model.setLayout(externalLayout, for: a, at: externalOnDesk1)
        try model.setLayout(desk2Layout, for: a, at: mainOnDesk2)

        let windows: [WindowID: WindowObservation] = [
            safariA.id: observed(on: desk1),
            editor: observed(on: desk1, availability: .minimized),
            closed: observed(on: desk1, availability: .closed),
            fullScreen: observed(on: desk1, display: secondDisplay, availability: .fullScreen),
            external: observed(on: desk1, display: secondDisplay),
            remoteA: observed(on: desk2),
            remoteB: observed(on: desk2)
        ]
        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: desk1, windows: windows)), at: 1)
        let firstCandidate = model.handle(.shortcut(a), at: 2)
        let first = try #require(firstCandidate)
        #expect(first.spaceID == desk1)
        #expect(first.windowsToRaise == [fullScreen, external, safariA.id])
        #expect(first.layouts == [
            mainDisplay: .split(direction: .leftRight, ratio: 0.6, first: .pane(safariA.id),
                                second: split(.topBottom, ratio: 0.5, nil, nil)),
            secondDisplay: split(.topBottom, ratio: 0.4, external, nil)
        ])
        #expect(!model.canPerform(.arrange(fullScreen, on: secondDisplay), for: first.id, at: 2))
        #expect(model.canPerform(.arrange(external, on: secondDisplay), for: first.id, at: 2))

        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: nil, windows: windows)), at: 3)
        #expect(!model.isCurrent(first.id, at: 3))
        #expect(model.handle(.shortcut(a), at: 4) == nil)
        #expect(model.handle(.focus(.window(safariB.id), origin: .user), at: 5) == nil)
        #expect(model.activeGroupID == nil)

        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: desk2, windows: windows)), at: 6)
        let secondCandidate = model.handle(.shortcut(a), at: 7)
        let second = try #require(secondCandidate)
        #expect(second.spaceID == desk2)
        #expect(second.focusTarget == remoteA)
        #expect(second.windowsToRaise == [remoteB, remoteA])
        #expect(second.layouts == [mainDisplay: desk2Layout])
        #expect(model.groups[a]?.layouts == [
            mainOnDesk1: desk1Layout, externalOnDesk1: externalLayout, mainOnDesk2: desk2Layout
        ])
    }

    @Test func testExecutionChecksSkipMovedSiblingsAndStopWhenTheTargetDisappears() throws {
        var model = try makeModel()
        try model.setLayout(split(.leftRight, ratio: 0.6, safariA.id, editor), for: a, at: mainOnDesk1)
        let planCandidate = model.handle(.shortcut(a), at: 1)
        let plan = try #require(planCandidate)
        #expect(model.canPerform(.arrange(editor, on: mainDisplay), for: plan.id, at: 1))
        #expect(!model.canPerform(.raise(notes), for: plan.id, at: 1))

        var windows = model.workspace.windows
        windows[editor] = observed(on: desk1, display: secondDisplay)
        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: desk1, windows: windows)), at: 2)
        #expect(!model.canPerform(.arrange(editor, on: mainDisplay), for: plan.id, at: 2))
        #expect(model.canPerform(.raise(editor), for: plan.id, at: 2))

        windows[editor] = observed(on: desk2)
        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: desk1, windows: windows)), at: 3)
        #expect(!model.canPerform(.raise(editor), for: plan.id, at: 3))
        #expect(model.canPerform(.focus(safariA.id), for: plan.id, at: 3))

        windows.removeValue(forKey: safariA.id)
        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: desk1, windows: windows)), at: 4)
        #expect(model.pendingSwitch == nil)
        #expect(model.group(containing: safariA.id) == a)
        #expect(!model.canPerform(.focus(safariA.id), for: plan.id, at: 4))
    }

    @Test func testReadbackRecordsOnlyTheCurrentSuccessfulFocusBeforeItsDeadline() throws {
        var model = try makeModel(timeout: 10)
        let failedCandidate = model.handle(.shortcut(b), at: 1)
        let failed = try #require(failedCandidate)
        model.handle(.completed(failed.id, focusedWindow: notes), at: 2)
        #expect(model.groups[b]?.recentMembers == [])

        let expiredCandidate = model.handle(.shortcut(b), at: 3)

        let expired = try #require(expiredCandidate)
        #expect(expired.deadlineMilliseconds == 13)
        #expect(model.isCurrent(expired.id, at: 12))
        #expect(!model.canPerform(.focus(safariB.id), for: expired.id, at: 13))
        model.handle(.tick, at: 13)
        #expect(model.pendingSwitch == nil)
        model.handle(.completed(expired.id, focusedWindow: safariB.id), at: 14)
        #expect(model.groups[b]?.recentMembers == [])

        let currentCandidate = model.handle(.shortcut(b), at: 15)

        let current = try #require(currentCandidate)
        #expect(current.focusTarget == safariB.id)
        model.handle(.completed(current.id, focusedWindow: safariB.id), at: 16)
        #expect(model.pendingSwitch == nil)
        #expect(model.groups[b]?.recentMembers == [safariB.id])
    }

    @Test func testLayoutValidationAndMembershipEditsPreserveInvariants() throws {
        var model = try makeModel()
        let original = split(.leftRight, ratio: 0.6, safariA.id, editor)
        let mainOnDesk2 = LayoutLocation(spaceID: desk2, displayID: mainDisplay)
        try model.setLayout(original, for: a, at: mainOnDesk1)
        let planCandidate = model.handle(.focus(.window(safariA.id), origin: .user), at: 1)
        let plan = try #require(planCandidate)

        #expect(throws: GroupModelError.layoutMemberOutsideGroup(self.safariB.id)) { try model.setLayout(.pane(safariB.id), for: a, at: mainOnDesk1) }
        let duplicate = split(.topBottom, ratio: 0.5, safariA.id, safariA.id)
        #expect(throws: GroupModelError.duplicateLayoutMember(self.safariA.id)) { try model.setLayout(duplicate, for: a, at: mainOnDesk1) }
        for ratio in [0.0, 1.0, .infinity, .nan] {
            #expect(throws: GroupModelError.invalidSplitRatio) { try model.setLayout(split(.leftRight, ratio: ratio, safariA.id, editor),
                                                     for: a, at: mainOnDesk1) }
        }
        #expect(throws: GroupModelError.unknownGroup(GroupID("unknown"))) { try model.assign(safariA.id, to: GroupID("unknown")) }
        #expect(model.group(containing: safariA.id) == a)
        #expect(model.groups[a]?.layouts[mainOnDesk1] == original)
        #expect(model.pendingSwitch == plan)

        try model.setLayout(.pane(safariA.id), for: a, at: mainOnDesk2)
        #expect(model.pendingSwitch == plan)
        try model.setLayout(original, for: a, at: mainOnDesk1)
        #expect(model.pendingSwitch == plan)
        try model.setLayout(split(.leftRight, ratio: 0.7, safariA.id, editor), for: a, at: mainOnDesk1)
        #expect(!model.isCurrent(plan.id, at: 2))

        let recallCandidate = model.handle(.shortcut(a), at: 3)

        let recall = try #require(recallCandidate)
        try model.assign(safariA.id, to: b)
        try model.assign(safariA.id, to: b)
        #expect(!model.isCurrent(recall.id, at: 4))
        #expect(model.group(containing: safariA.id) == b)
        #expect(model.groups[b]?.members == [safariB.id, notes, safariA.id])
        #expect(model.groups[a]?.recentMembers == [])
        #expect(model.groups[a]?.layouts[mainOnDesk1] == split(.leftRight, ratio: 0.7, nil, editor))
        #expect(model.groups[a]?.layouts[mainOnDesk2] == .pane(nil))
    }

    private var mainOnDesk1: LayoutLocation {
        LayoutLocation(spaceID: desk1, displayID: mainDisplay)
    }

    private func observed(on spaceID: SpaceID, display: DisplayID? = nil,
                          availability: WindowAvailability = .available) -> WindowObservation {
        WindowObservation(spaceID: spaceID, displayID: display ?? mainDisplay, availability: availability)
    }

    private func split(_ direction: SplitDirection, ratio: Double, _ first: WindowID?, _ second: WindowID?) -> SplitTree {
        .split(direction: direction, ratio: ratio, first: .pane(first), second: .pane(second))
    }

    private func makeModel(timeout: UInt64 = 1_000) throws -> GroupSwitchModel {
        var model = GroupSwitchModel(switchTimeoutMilliseconds: timeout)
        try model.createGroup(a, name: "A")
        try model.createGroup(b, name: "B")
        try model.assign(safariA.id, to: a)
        try model.assign(editor, to: a)
        try model.assign(safariB.id, to: b)
        try model.assign(notes, to: b)
        let windows = [safariA.id, editor, safariB.id, notes]
        let observations = Dictionary(uniqueKeysWithValues: windows.map { ($0, observed(on: desk1)) })
        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: desk1, windows: observations)), at: 0)
        return model
    }
}
