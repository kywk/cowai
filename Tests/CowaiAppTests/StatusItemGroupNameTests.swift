import Foundation
import Testing
@testable import CowaiApp
import CowaiCore
import CowaiRecovery

@MainActor
struct StatusItemGroupNameTests {
    private let groupA = GroupID("a")
    private let groupB = GroupID("b")
    private let safariA = WindowID(processID: 42, token: "safari-a")
    private let safariB = WindowID(processID: 42, token: "safari-b")

    @Test func nameFollowsSuccessfulSwitchesAndRenames() throws {
        try withCoordinator { app in
            var updates: [String?] = []
            app.onCurrentGroupNameChange = { updates.append($0) }

            let first = try begin(.focus(.window(safariA), origin: .user), in: app, at: 1)
            #expect(app.currentGroupName == nil)
            app.completeSwitch(first.id, focusedWindow: safariA, at: 2)

            app.rename(groupB, to: "Drafts")
            app.rename(groupA, to: "開發")
            #expect(updates == ["Planning", "開發"])

            let second = try begin(.shortcut(groupB), in: app, at: 3)
            #expect(app.currentGroupName == "開發")
            app.completeSwitch(second.id, focusedWindow: safariB, at: 4)
            #expect(app.currentGroupName == "Drafts")
            #expect(updates == ["Planning", "開發", "Drafts"])
        }
    }

    @Test func losingTheCurrentGroupClearsTheName() throws {
        try withCoordinator { app in
            var updates: [String?] = []
            app.onCurrentGroupNameChange = { updates.append($0) }

            #expect(app.currentGroupName == nil)
            let plan = try begin(.shortcut(groupA), in: app, at: 1)
            app.completeSwitch(plan.id, focusedWindow: safariA, at: 2)
            app.model = GroupSwitchModel()

            #expect(app.currentGroupName == nil)
            try app.model.createGroup(groupA, name: "Planning")
            #expect(updates == ["Planning", nil])
        }
    }

    @Test(arguments: [FocusObservation.applicationActivated, .dialog])
    func activationOrDialogKeepsTheLastConfirmedName(_ observation: FocusObservation) throws {
        try withCoordinator { app in
            let first = try begin(.shortcut(groupA), in: app, at: 1)
            app.completeSwitch(first.id, focusedWindow: safariA, at: 2)
            let interrupted = try begin(.focus(.window(safariB), origin: .user), in: app, at: 3)
            app.model.handle(.focus(observation, origin: .user), at: 4)
            app.completeSwitch(interrupted.id, focusedWindow: safariB, at: 5)

            #expect(app.currentGroupName == "Planning")
        }
    }

    @Test func rapidSameAppReversalPublishesOnlyTheLastCompletedName() throws {
        try withCoordinator { app in
            var updates: [String?] = []
            app.onCurrentGroupNameChange = { updates.append($0) }

            let first = try begin(.focus(.window(safariA), origin: .user), in: app, at: 1)
            let second = try begin(.focus(.window(safariB), origin: .user), in: app, at: 2)
            let last = try begin(.focus(.window(safariA), origin: .user), in: app, at: 3)
            app.completeSwitch(first.id, focusedWindow: safariA, at: 4)
            app.completeSwitch(second.id, focusedWindow: safariB, at: 5)
            #expect(updates.isEmpty)

            app.completeSwitch(last.id, focusedWindow: safariA, at: 6)
            #expect(updates == ["Planning"])
        }
    }

    @Test func failedAndExpiredSwitchesLeaveTheNameEmpty() throws {
        try withCoordinator { app in
            let failed = try begin(.shortcut(groupA), in: app, at: 1)
            app.completeSwitch(failed.id, focusedWindow: safariB, at: 2)
            #expect(app.currentGroupName == nil)

            let expired = try begin(.shortcut(groupB), in: app, at: 3)
            app.completeSwitch(expired.id, focusedWindow: safariB, at: expired.deadlineMilliseconds)
            #expect(app.currentGroupName == nil)
        }
    }

    private func begin(_ event: SwitchEvent, in app: CowaiCoordinator, at now: UInt64) throws -> SwitchPlan {
        let plan = app.model.handle(event, at: now)
        return try #require(plan)
    }

    private func withCoordinator(_ exercise: (CowaiCoordinator) throws -> Void) throws {
        let suite = "cowai-status-item-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        let state = AppState(groups: [
            .init(id: groupA.rawValue, name: "Planning", shortcut: nil),
            .init(id: groupB.rawValue, name: "Writing", shortcut: nil)
        ])
        let store = AppStateStore(defaults: defaults)
        store.save(state)
        let recovery = RecoveryStore(fileURL: directory.appendingPathComponent("recovery.json"))
        let app = CowaiCoordinator(store: store, recoveryStore: recovery)

        try app.model.assign(safariA, to: groupA)
        try app.model.assign(safariB, to: groupB)
        let space = SpaceID("desktop")
        let observation = WindowObservation(spaceID: space, displayID: DisplayID("main"))
        app.model.handle(.workspaceChanged(.init(activeSpaceID: space, windows: [safariA: observation, safariB: observation])), at: 0)
        try exercise(app)
    }
}
