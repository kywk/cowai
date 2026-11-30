import Dispatch
import Testing
@testable import CowwaiApp
import CowwaiCore

@MainActor
struct SwitchExecutorTests {
    private let previousGroup = GroupID("previous")
    private let nextGroup = GroupID("next")
    private let previouslyFocused = WindowID(processID: 42, token: "previous")

    @Test func largeGroupCompletesBeforeDeadlineWithVerifiedFocus() async throws {
        let (initialModel, plan, members) = try makeSwitch(memberCount: 50)
        var model = initialModel
        var now: UInt64 = 0
        var arranged: [WindowID] = []
        var raised: [WindowID] = []
        var focusRequestedAt: UInt64?
        var readbacks: [WindowID] = []

        let outcome = await SwitchExecutor.run(
            plan, placements: members, isCurrent: { model.isCurrent(plan.id, at: now) },
            arrange: { arranged.append($0) }, raise: { raised.append($0) },
            requestFocus: {
                #expect(arranged == members)
                #expect(raised == Array(members.dropFirst()))
                focusRequestedAt = now
                return plan.focusTarget
            },
            verifyFocus: { target in
                let activationSettled = focusRequestedAt.map { now - $0 >= 40 } ?? false
                let observed = activationSettled ? plan.focusTarget : previouslyFocused
                readbacks.append(observed)
                return observed == target
            },
            sleep: { now += $0 }
        )

        guard case .focused(let confirmed) = outcome else {
            Issue.record("Focus never verified after \(now) ms and \(raised.count) of \(members.count - 1) raises")
            return
        }
        #expect(readbacks == [previouslyFocused, plan.focusTarget])
        #expect(now < plan.deadlineMilliseconds)
        model.handle(.completed(plan.id, focusedWindow: confirmed), at: now)
        #expect(model.activeGroupID == nextGroup)
    }

    enum Interruption: CaseIterable {
        case dialog
        case cancellation
    }

    @Test(arguments: Interruption.allCases)
    func stopsBeforeNextWindow(_ interruption: Interruption) async throws {
        let (model, plan, members) = try makeSwitch(memberCount: 2)
        var dialogIsOpen = false
        var arranged: [WindowID] = []
        let task = Task {
            await SwitchExecutor.run(
                plan, placements: members, isCurrent: { !dialogIsOpen && model.isCurrent(plan.id, at: 0) },
                arrange: { id in
                    arranged.append(id)
                    guard arranged.count == 1 else { return }
                    switch interruption {
                    case .dialog:
                        DispatchQueue.main.async { dialogIsOpen = true }
                    case .cancellation:
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                },
                raise: { _ in Issue.record("Raised a window after interruption") },
                requestFocus: {
                    Issue.record("Requested focus after interruption")
                    return plan.focusTarget
                },
                verifyFocus: { _ in false },
                sleep: { _ in }
            )
        }

        guard case .interrupted = await task.value else {
            Issue.record("Switch continued after interruption")
            return
        }
        #expect(arranged == Array(members.prefix(1)))
    }

    private func makeSwitch(memberCount: Int) throws -> (GroupSwitchModel, SwitchPlan, [WindowID]) {
        let members = (0..<memberCount).map { WindowID(processID: 42, token: "member-\($0)") }
        var model = GroupSwitchModel()
        try model.createGroup(previousGroup, name: "Previous")
        try model.createGroup(nextGroup, name: "Next")
        try model.assign(previouslyFocused, to: previousGroup)
        for member in members { try model.assign(member, to: nextGroup) }
        let space = SpaceID("desktop")
        let observation = WindowObservation(spaceID: space, displayID: DisplayID("main"))
        let windows = Dictionary(uniqueKeysWithValues: ([previouslyFocused] + members).map { ($0, observation) })
        model.handle(.workspaceChanged(.init(activeSpaceID: space, windows: windows)), at: 0)
        let previous = model.handle(.shortcut(previousGroup), at: 0)
        let first = try #require(previous)
        model.handle(.completed(first.id, focusedWindow: previouslyFocused), at: 0)
        let pending = model.handle(.shortcut(nextGroup), at: 0)
        return (model, try #require(pending), members)
    }
}
