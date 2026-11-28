import XCTest
import KawaiCore

final class GroupSwitchReplayTests: XCTestCase {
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

    func testSameAppWithDuplicateTitlesSwitchesByWindowAndRemovalLeavesWindowOpen() throws {
        var model = try makeModel()
        try model.renameGroup(a, to: "Development")
        try model.renameGroup(b, to: "Writing")
        let layout = split(.leftRight, ratio: 0.6, safariB.id, notes)
        try model.setLayout(layout, for: b, at: mainOnDesk1)

        XCTAssertEqual(safariA.title, safariB.title)
        XCTAssertEqual(safariA.id.processID, safariB.id.processID)
        XCTAssertEqual(model.group(containing: safariA.id), a)
        XCTAssertEqual(model.group(containing: safariB.id), b)

        let planA = try XCTUnwrap(model.handle(.focus(.window(safariA.id), origin: .user), at: 1))
        XCTAssertEqual(planA.windowsToRaise, [editor, safariA.id])
        model.handle(.completed(planA.id, focusedWindow: safariA.id), at: 2)

        let planB = try XCTUnwrap(model.handle(.focus(.window(safariB.id), origin: .user), at: 3))
        XCTAssertEqual(planB.groupID, b)
        XCTAssertEqual(planB.windowsToRaise, [notes, safariB.id])
        XCTAssertEqual(planB.focusTarget, safariB.id)
        XCTAssertEqual(planB.layouts[mainDisplay], layout)
        model.handle(.completed(planB.id, focusedWindow: safariB.id), at: 4)

        let backToA = try XCTUnwrap(model.handle(.focus(.window(safariA.id), origin: .user), at: 5))
        model.handle(.completed(backToA.id, focusedWindow: safariA.id), at: 6)
        model.remove(safariB.id)

        XCTAssertNil(model.group(containing: safariB.id))
        XCTAssertEqual(model.groups[b]?.members, [notes])
        XCTAssertEqual(model.groups[b]?.recentMembers, [])
        XCTAssertEqual(model.groups[b]?.layouts[mainOnDesk1], split(.leftRight, ratio: 0.6, nil, notes))
        XCTAssertEqual(model.workspace.windows[safariB.id]?.availability, .available)
        XCTAssertNil(model.handle(.focus(.window(safariB.id), origin: .user), at: 7))
        XCTAssertEqual(model.activeGroupID, a)
        XCTAssertEqual(model.groups[a]?.name, "Development")
        XCTAssertEqual(model.groups[b]?.name, "Writing")
    }

    func testRapidABAReplayIgnoresAppOnlyEventsAndLateExecutorFeedback() throws {
        var model = try makeModel()
        let events: [SwitchEvent] = [
            .focus(.applicationActivated, origin: .unknown),
            .focus(.window(safariA.id), origin: .user),
            .focus(.unresolved, origin: .unknown),
            .focus(.window(safariB.id), origin: .user),
            .focus(.window(safariA.id), origin: .user)
        ]
        let plans = events.enumerated().map { index, event in model.handle(event, at: UInt64(index + 1)) }

        XCTAssertEqual(plans.map { $0?.groupID }, [nil, a, nil, b, a])
        let firstA = try XCTUnwrap(plans[1])
        let planB = try XCTUnwrap(plans[3])
        let lastA = try XCTUnwrap(plans[4])
        XCTAssertLessThan(firstA.id.sequence, planB.id.sequence)
        XCTAssertLessThan(planB.id.sequence, lastA.id.sequence)
        XCTAssertFalse(model.isCurrent(firstA.id, at: 5))
        XCTAssertFalse(model.canPerform(.focus(safariB.id), for: planB.id, at: 5))
        XCTAssertTrue(model.canPerform(.focus(safariA.id), for: lastA.id, at: 5))

        XCTAssertNil(model.handle(.focus(.window(safariB.id), origin: .executor(planB.id)), at: 6))
        XCTAssertNil(model.handle(.focus(.window(editor), origin: .executor(lastA.id)), at: 7))
        model.handle(.completed(planB.id, focusedWindow: safariB.id), at: 8)
        XCTAssertEqual(model.pendingSwitch, lastA)
        XCTAssertEqual(model.activeGroupID, a)
        XCTAssertEqual(model.groups[a]?.recentMembers, [safariA.id])

        model.handle(.completed(lastA.id, focusedWindow: safariA.id), at: 9)
        XCTAssertNil(model.pendingSwitch)
        XCTAssertEqual(model.activeGroupID, a)
    }

    func testNewUserFocusSupersedesPendingTargetAndDialogStopsEffects() throws {
        var model = try makeModel()
        let first = try XCTUnwrap(model.handle(.focus(.window(safariA.id), origin: .user), at: 1))

        // The editor can receive executor feedback, but an explicit selection of it wins.
        let second = try XCTUnwrap(model.handle(.focus(.window(editor), origin: .user), at: 2))
        XCTAssertEqual(second.groupID, a)
        XCTAssertEqual(second.focusTarget, editor)
        XCTAssertFalse(model.isCurrent(first.id, at: 2))
        XCTAssertFalse(model.canPerform(.focus(safariA.id), for: second.id, at: 2))

        XCTAssertNil(model.handle(.focus(.dialog, origin: .executor(first.id)), at: 3))
        XCTAssertNil(model.handle(.focus(.applicationActivated, origin: .unknown), at: 4))
        XCTAssertEqual(model.pendingSwitch, second)

        XCTAssertNil(model.handle(.focus(.dialog, origin: .user), at: 5))
        XCTAssertNil(model.pendingSwitch)
        XCTAssertEqual(model.activeGroupID, a)
        XCTAssertFalse(model.canPerform(.focus(editor), for: second.id, at: 5))

        let recall = try XCTUnwrap(model.handle(.shortcut(b), at: 6))
        XCTAssertNil(model.handle(.focus(.applicationActivated, origin: .user), at: 7))
        XCTAssertNil(model.handle(.focus(.unresolved, origin: .unknown), at: 8))
        XCTAssertFalse(model.isCurrent(recall.id, at: 8))
        XCTAssertEqual(model.activeGroupID, b)
    }

    func testShortcutUsesRecencyAmongAvailableWindowsOnTheCurrentSpace() throws {
        var model = try makeModel()
        let third = WindowID(processID: 90, token: "window-1")
        try model.assign(third, to: a)
        var windows = model.workspace.windows
        windows[third] = observed(on: desk1)
        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: desk1, windows: windows)), at: 1)

        let first = try XCTUnwrap(model.handle(.focus(.window(safariA.id), origin: .user), at: 2))
        model.handle(.completed(first.id, focusedWindow: safariA.id), at: 3)
        XCTAssertNil(model.handle(.focus(.window(editor), origin: .user), at: 4))
        XCTAssertNil(model.handle(.focus(.window(third), origin: .user), at: 5))
        XCTAssertEqual(model.groups[a]?.recentMembers, [third, editor, safariA.id])

        windows[third] = observed(on: desk2)
        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: desk1, windows: windows)), at: 6)
        let recall = try XCTUnwrap(model.handle(.shortcut(a), at: 7))
        XCTAssertEqual(recall.focusTarget, editor)
        XCTAssertEqual(recall.windowsToRaise, [safariA.id, editor])

        windows[safariB.id] = observed(on: desk1, availability: .minimized)
        windows[notes] = observed(on: desk2)
        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: desk1, windows: windows)), at: 8)
        XCTAssertNil(model.handle(.shortcut(b), at: 9))
        XCTAssertNil(model.pendingSwitch)
        XCTAssertEqual(model.activeGroupID, a)
    }

    func testSpaceAndDisplayLayoutsPreservePanesForUnavailableWindows() throws {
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
        let first = try XCTUnwrap(model.handle(.shortcut(a), at: 2))
        XCTAssertEqual(first.spaceID, desk1)
        XCTAssertEqual(first.windowsToRaise, [fullScreen, external, safariA.id])
        XCTAssertEqual(first.layouts, [
            mainDisplay: .split(direction: .leftRight, ratio: 0.6, first: .pane(safariA.id),
                                second: split(.topBottom, ratio: 0.5, nil, nil)),
            secondDisplay: split(.topBottom, ratio: 0.4, external, nil)
        ])
        XCTAssertFalse(model.canPerform(.arrange(fullScreen, on: secondDisplay), for: first.id, at: 2))
        XCTAssertTrue(model.canPerform(.arrange(external, on: secondDisplay), for: first.id, at: 2))

        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: nil, windows: windows)), at: 3)
        XCTAssertFalse(model.isCurrent(first.id, at: 3))
        XCTAssertNil(model.handle(.shortcut(a), at: 4))
        XCTAssertNil(model.handle(.focus(.window(safariB.id), origin: .user), at: 5))
        XCTAssertEqual(model.activeGroupID, a)

        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: desk2, windows: windows)), at: 6)
        let second = try XCTUnwrap(model.handle(.shortcut(a), at: 7))
        XCTAssertEqual(second.spaceID, desk2)
        XCTAssertEqual(second.focusTarget, remoteA)
        XCTAssertEqual(second.windowsToRaise, [remoteB, remoteA])
        XCTAssertEqual(second.layouts, [mainDisplay: desk2Layout])
        XCTAssertEqual(model.groups[a]?.layouts, [
            mainOnDesk1: desk1Layout, externalOnDesk1: externalLayout, mainOnDesk2: desk2Layout
        ])
    }

    func testExecutionChecksSkipMovedSiblingsAndStopWhenTheTargetDisappears() throws {
        var model = try makeModel()
        try model.setLayout(split(.leftRight, ratio: 0.6, safariA.id, editor), for: a, at: mainOnDesk1)
        let plan = try XCTUnwrap(model.handle(.shortcut(a), at: 1))
        XCTAssertTrue(model.canPerform(.arrange(editor, on: mainDisplay), for: plan.id, at: 1))
        XCTAssertFalse(model.canPerform(.raise(notes), for: plan.id, at: 1))

        var windows = model.workspace.windows
        windows[editor] = observed(on: desk1, display: secondDisplay)
        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: desk1, windows: windows)), at: 2)
        XCTAssertFalse(model.canPerform(.arrange(editor, on: mainDisplay), for: plan.id, at: 2))
        XCTAssertTrue(model.canPerform(.raise(editor), for: plan.id, at: 2))

        windows[editor] = observed(on: desk2)
        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: desk1, windows: windows)), at: 3)
        XCTAssertFalse(model.canPerform(.raise(editor), for: plan.id, at: 3))
        XCTAssertTrue(model.canPerform(.focus(safariA.id), for: plan.id, at: 3))

        windows.removeValue(forKey: safariA.id)
        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: desk1, windows: windows)), at: 4)
        XCTAssertNil(model.pendingSwitch)
        XCTAssertEqual(model.group(containing: safariA.id), a)
        XCTAssertFalse(model.canPerform(.focus(safariA.id), for: plan.id, at: 4))
    }

    func testReadbackRecordsOnlyTheCurrentSuccessfulFocusBeforeItsDeadline() throws {
        var model = try makeModel(timeout: 10)
        let failed = try XCTUnwrap(model.handle(.shortcut(b), at: 1))
        model.handle(.completed(failed.id, focusedWindow: notes), at: 2)
        XCTAssertEqual(model.groups[b]?.recentMembers, [])

        let expired = try XCTUnwrap(model.handle(.shortcut(b), at: 3))
        XCTAssertEqual(expired.deadlineMilliseconds, 13)
        XCTAssertTrue(model.isCurrent(expired.id, at: 12))
        XCTAssertFalse(model.canPerform(.focus(safariB.id), for: expired.id, at: 13))
        model.handle(.tick, at: 13)
        XCTAssertNil(model.pendingSwitch)
        model.handle(.completed(expired.id, focusedWindow: safariB.id), at: 14)
        XCTAssertEqual(model.groups[b]?.recentMembers, [])

        let current = try XCTUnwrap(model.handle(.shortcut(b), at: 15))
        XCTAssertEqual(current.focusTarget, safariB.id)
        model.handle(.completed(current.id, focusedWindow: safariB.id), at: 16)
        XCTAssertNil(model.pendingSwitch)
        XCTAssertEqual(model.groups[b]?.recentMembers, [safariB.id])
    }

    func testLayoutValidationAndMembershipEditsPreserveInvariants() throws {
        var model = try makeModel()
        let original = split(.leftRight, ratio: 0.6, safariA.id, editor)
        let mainOnDesk2 = LayoutLocation(spaceID: desk2, displayID: mainDisplay)
        try model.setLayout(original, for: a, at: mainOnDesk1)
        let plan = try XCTUnwrap(model.handle(.focus(.window(safariA.id), origin: .user), at: 1))

        XCTAssertThrowsError(try model.setLayout(.pane(safariB.id), for: a, at: mainOnDesk1)) {
            XCTAssertEqual($0 as? GroupModelError, .layoutMemberOutsideGroup(self.safariB.id))
        }
        let duplicate = split(.topBottom, ratio: 0.5, safariA.id, safariA.id)
        XCTAssertThrowsError(try model.setLayout(duplicate, for: a, at: mainOnDesk1)) {
            XCTAssertEqual($0 as? GroupModelError, .duplicateLayoutMember(self.safariA.id))
        }
        for ratio in [0.0, 1.0, .infinity, .nan] {
            XCTAssertThrowsError(try model.setLayout(split(.leftRight, ratio: ratio, safariA.id, editor),
                                                     for: a, at: mainOnDesk1)) {
                XCTAssertEqual($0 as? GroupModelError, .invalidSplitRatio)
            }
        }
        XCTAssertThrowsError(try model.assign(safariA.id, to: GroupID("unknown")))
        XCTAssertEqual(model.group(containing: safariA.id), a)
        XCTAssertEqual(model.groups[a]?.layouts[mainOnDesk1], original)
        XCTAssertEqual(model.pendingSwitch, plan)

        try model.setLayout(.pane(safariA.id), for: a, at: mainOnDesk2)
        XCTAssertEqual(model.pendingSwitch, plan)
        try model.setLayout(original, for: a, at: mainOnDesk1)
        XCTAssertEqual(model.pendingSwitch, plan)
        try model.setLayout(split(.leftRight, ratio: 0.7, safariA.id, editor), for: a, at: mainOnDesk1)
        XCTAssertFalse(model.isCurrent(plan.id, at: 2))

        let recall = try XCTUnwrap(model.handle(.shortcut(a), at: 3))
        try model.assign(safariA.id, to: b)
        try model.assign(safariA.id, to: b)
        XCTAssertFalse(model.isCurrent(recall.id, at: 4))
        XCTAssertEqual(model.group(containing: safariA.id), b)
        XCTAssertEqual(model.groups[b]?.members, [safariB.id, notes, safariA.id])
        XCTAssertEqual(model.groups[a]?.recentMembers, [])
        XCTAssertEqual(model.groups[a]?.layouts[mainOnDesk1], split(.leftRight, ratio: 0.7, nil, editor))
        XCTAssertEqual(model.groups[a]?.layouts[mainOnDesk2], .pane(nil))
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
