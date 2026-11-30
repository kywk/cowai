import AppKit
import ApplicationServices
import Testing
@testable import CowwaiApp
import CowwaiCore
import CowwaiFocus
import CowwaiRecovery

@MainActor
struct ObservedFocusTests {
    @Test func keepsRecencyForListedWindowsAndExpiresACloseWithinARunningApp() throws {
        let windows = VisibleWindows()
        let app = NSRunningApplication.current
        let handle = try #require(FocusWindow(element: AXUIElementCreateApplication(92_000)))
        let companionHandle = try #require(FocusWindow(element: AXUIElementCreateApplication(92_001)))
        let member = windows.recoveryID(for: handle, in: app, useWindowNumbers: false)
        let companion = windows.recoveryID(for: companionHandle, in: app, useWindowNumbers: false)
        windows.recordObservedFocus(member, at: 10)
        windows.recordObservedFocus(companion, at: 10)

        #expect(windows.mostRecentlyFocused(in: [member, companion]) == member)
        #expect(windows.mostRecentlyFocused(in: [companion, member]) == companion)
        windows.recordObservedFocus(member, at: 20)
        windows.clearFocusMissing(processID: handle.processIdentifier, keeping: [handle.element])
        #expect(windows.mostRecentlyFocused(in: [companion, member]) == member)
        #expect(windows.mostRecentlyFocused(in: [companion]) == companion)

        windows.clearFocusMissing(processID: handle.processIdentifier, keeping: [])
        #expect(windows.mostRecentlyFocused(in: [member, companion]) == companion)

        windows.recordObservedFocus(member, at: 30)
        #expect(windows.forgetMissing(processID: handle.processIdentifier, keeping: []) == [member])
        let replacement = windows.recoveryID(for: handle, in: app, useWindowNumbers: false)
        #expect(replacement != member)
        #expect(windows.mostRecentlyFocused(in: [member, replacement]) == nil)
    }

    @Test func keepsTheCurrentFocusWhenItBecomesAMemberAndClearsItOnGroupDeletion() throws {
        let suite = "cowwai-observed-focus-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let recovery = RecoveryStore(fileURL: directory.appendingPathComponent("recovery.json"))
        let coordinator = CowwaiCoordinator(store: AppStateStore(defaults: defaults), recoveryStore: recovery)
        let group = GroupID("planning")
        try coordinator.model.createGroup(group, name: "Planning")

        let app = NSRunningApplication.current
        let handle = try #require(FocusWindow(element: AXUIElementCreateApplication(92_000)))
        let member = coordinator.windows.recoveryID(for: handle, in: app, useWindowNumbers: false)
        coordinator.recordUserFocus(handle, registeredID: member, at: 10)
        #expect(coordinator.windows.mostRecentlyFocused(in: [member]) == nil)

        try coordinator.model.assign(member, to: group)
        coordinator.preserveUnassignedFocus { $0 == handle ? member : nil }
        #expect(coordinator.windows.mostRecentlyFocused(in: [member]) == member)

        coordinator.windows.clearObservedFocus(member)
        coordinator.recordUserFocus(handle, registeredID: member, at: 20)
        #expect(coordinator.windows.mostRecentlyFocused(in: [member]) == member)

        coordinator.delete(group)
        #expect(coordinator.windows.recoveryID(for: handle, in: app, useWindowNumbers: false) == member)
        #expect(coordinator.windows.mostRecentlyFocused(in: [member]) == nil)
        coordinator.recordUserFocus(handle, registeredID: member, at: 30)
        #expect(coordinator.windows.mostRecentlyFocused(in: [member]) == nil)
    }

    @Test func detectsTransientEmptyAXWindowListWhenQuartzWindowRemainsLive() throws {
        let windows = VisibleWindows()
        let app = NSRunningApplication.current
        let handle = try #require(FocusWindow(element: AXUIElementCreateApplication(92_000)))
        let pid = handle.processIdentifier
        _ = windows.recoveryID(for: handle, in: app, useWindowNumbers: false)

        // All handles present: complete without querying Quartz.
        var queried = false
        #expect(!windows.hasLiveMissingWindow(processID: pid, keeping: [handle], elementsEmpty: false) {
            queried = true
            return [:]
        })
        #expect(!queried)

        // Empty AX list while WindowServer still has a layer-0 window for this PID -> incomplete.
        #expect(windows.hasLiveMissingWindow(processID: pid, keeping: [], elementsEmpty: true) {
            [pid: [101]]
        })

        // Empty AX list when WindowServer also has no windows for this PID -> truly closed.
        #expect(!windows.hasLiveMissingWindow(processID: pid, keeping: [], elementsEmpty: true) {
            [:]
        })

        // Empty AX list when Quartz read fails -> conservative incomplete.
        #expect(windows.hasLiveMissingWindow(processID: pid, keeping: [], elementsEmpty: true) {
            nil
        })
    }
}
