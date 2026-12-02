import AppKit
import ApplicationServices
import Foundation
import Testing
@testable import CowwaiApp
import CowwaiCore
import CowwaiFocus
import CowwaiRecovery

@MainActor
struct StatusItemGroupNameTests {
    private let groupA = GroupID("a")
    private let groupB = GroupID("b")
    private let safariA = WindowID(processID: 42, token: "safari-a")
    private let safariB = WindowID(processID: 42, token: "safari-b")
    private let notes = WindowID(processID: 84, token: "notes")

    @Test func nameFollowsSuccessfulSwitchesAndRenames() async throws {
        try await withCoordinator { app in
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

    @Test func losingTheCurrentGroupClearsTheName() async throws {
        try await withCoordinator { app in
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

    enum SwitchInterruption: CaseIterable {
        case failedReadback, applicationActivated, dialog
    }

    @Test(arguments: SwitchInterruption.allCases)
    func interruptedSwitchKeepsConfirmedGroupAndRetriesOnExplicitSameAppFocus(_ interruption: SwitchInterruption) async throws {
        try await withCoordinator { app in
            var now: UInt64 { UInt64(ProcessInfo.processInfo.systemUptime * 1_000) }
            let first = try begin(.focus(.window(safariA), origin: .user), in: app, at: now)
            app.completeSwitch(first.id, focusedWindow: safariA, at: now)
            let workspace = app.model.workspace

            let interrupted = try begin(.shortcut(groupB), in: app, at: now)
            #expect(app.model.activeGroupID == groupA)
            switch interruption {
            case .failedReadback:
                app.completeSwitch(interrupted.id, focusedWindow: nil, at: now)
            case .applicationActivated:
                app.cancelSwitch(as: .applicationActivated)
            case .dialog:
                app.cancelSwitch(as: .dialog)
            }
            app.completeSwitch(interrupted.id, focusedWindow: safariB, at: now)

            #expect(app.model.pendingSwitch == nil)
            #expect(app.model.activeGroupID == groupA)
            #expect(app.currentGroupName == "Planning")

            app.model.handle(.workspaceChanged(workspace), at: now)
            #expect(app.model.needsClickConfirmation(for: safariB))
            let retry = try begin(.focus(.window(safariB), origin: .user), in: app, at: now)
            #expect(retry.id != interrupted.id)
            #expect(retry.groupID == groupB)
            #expect(retry.focusTarget == safariB)
            #expect(retry.windowsToRaise == [notes, safariB])
            app.completeSwitch(retry.id, focusedWindow: safariB, at: now)

            #expect(app.model.activeGroupID == groupB)
            #expect(app.currentGroupName == "Writing")
        }
    }

    @Test func rapidSameAppReversalPublishesOnlyTheLastCompletedName() async throws {
        try await withCoordinator { app in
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

    @Test func failedAndExpiredSwitchesLeaveTheNameEmpty() async throws {
        try await withCoordinator { app in
            let failed = try begin(.shortcut(groupA), in: app, at: 1)
            app.completeSwitch(failed.id, focusedWindow: safariB, at: 2)
            #expect(app.currentGroupName == nil)

            let expired = try begin(.shortcut(groupB), in: app, at: 3)
            app.completeSwitch(expired.id, focusedWindow: safariB, at: expired.deadlineMilliseconds)
            #expect(app.currentGroupName == nil)
        }
    }

    @Test func focusingWindowOutsideGroupsClearsNameAndReturningToActiveGroupRestoresIt() async throws {
        try await withCoordinator { app in
            var updates: [String?] = []
            app.onCurrentGroupNameChange = { updates.append($0) }

            let runningApp = try #require(
                NSWorkspace.shared.runningApplications.first { !$0.isTerminated && $0.processIdentifier != getpid() }
            )
            let groupedHandle = try #require(FocusWindow(element: AXUIElementCreateApplication(runningApp.processIdentifier)))
            let groupedID = app.windows.recoveryID(for: groupedHandle, in: runningApp, useWindowNumbers: false)
            try app.model.assign(groupedID, to: groupA)
            let space = SpaceID("desktop")
            let observation = WindowObservation(spaceID: space, displayID: DisplayID("main"))
            var windows = app.model.workspace.windows
            windows[groupedID] = observation
            app.model.handle(.workspaceChanged(.init(activeSpaceID: space, windows: windows)), at: 0)

            let first = try begin(.focus(.window(groupedID), origin: .user), in: app, at: 1)
            app.completeSwitch(first.id, focusedWindow: groupedID, at: 2)
            #expect(app.currentGroupName == "Planning")

            let ungroupedHandle = try #require(FocusWindow(element: AXUIElementCreateApplication(93_001)))
            app.receive(.windowFocused(ungroupedHandle))
            #expect(app.currentGroupName == nil)
            #expect(app.model.activeGroupID == groupA)

            app.receive(.windowFocused(groupedHandle))
            #expect(app.currentGroupName == "Planning")
            #expect(updates == ["Planning", nil, "Planning"])
        }
    }

    private func begin(_ event: SwitchEvent, in app: CowwaiCoordinator, at now: UInt64) throws -> SwitchPlan {
        let plan = app.model.handle(event, at: now)
        return try #require(plan)
    }

    private func withCoordinator(_ exercise: @MainActor (CowwaiCoordinator) throws -> Void) async throws {
        let suite = "cowwai-status-item-\(UUID().uuidString)"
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
        let app = CowwaiCoordinator(store: store, recoveryStore: recovery)

        try app.model.assign(safariA, to: groupA)
        try app.model.assign(safariB, to: groupB)
        try app.model.assign(notes, to: groupB)
        let space = SpaceID("desktop")
        let observation = WindowObservation(spaceID: space, displayID: DisplayID("main"))
        let windows = [safariA: observation, safariB: observation, notes: observation]
        app.model.handle(.workspaceChanged(.init(activeSpaceID: space, windows: windows)), at: 0)
        try exercise(app)
        _ = await app.recovery.flush()
    }
}
