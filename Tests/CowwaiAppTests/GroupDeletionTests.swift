import CoreGraphics
import Foundation
import Testing
@testable import CowwaiApp
import CowwaiCore
import CowwaiRecovery

@MainActor
struct GroupDeletionTests {
    @Test func deletingGroupsClearsSelectionAndRecoveryAcrossRestart() async throws {
        try await withStores { settings, store in
            let a = GroupID("a")
            let b = GroupID("b")
            let safariA = WindowID(processID: 42, token: "safari-a")
            let safariB = WindowID(processID: 42, token: "safari-b")
            let memberA = SavedMember(identity: .init(appID: "com.apple.Safari", documentID: "file:///a"))
            let memberB = SavedMember(identity: .init(appID: "com.apple.Safari", documentID: "file:///b"))
            let missing = SavedMember(identity: .init(appID: "com.apple.Safari", documentID: "file:///missing"))
            let site = RecoveryLocation.desktop(space: UUID(), display: UUID())
            let area = CGRect(x: 0, y: 24, width: 800, height: 600)
            let layout = SavedLayout(location: site.placementLocation, visibleFrame: area,
                                     placements: [.init(memberID: memberA.id, frame: area)],
                                     splitTree: .pane(memberA.id))
            let planning = SavedGroup(id: a.rawValue, name: "Planning", members: [memberA, missing],
                                      layouts: [layout], recentMemberIDs: [memberA.id])
            let writing = SavedGroup(id: b.rawValue, name: "Writing", members: [memberB])
            settings.save(AppState(groups: [.init(id: a.rawValue, name: planning.name, shortcut: 1)]))
            try store.save(RecoveryState(groups: [planning, writing]))
            let app = CowwaiCoordinator(store: settings, recoveryStore: store)

            let census = RecoveryCensus(windows: [safariA: .init(identity: memberA.identity),
                                                  safariB: .init(identity: memberB.identity)])
            app.recovery.reconcile(census)
            #expect(app.recovery.rebinder.unresolved.map(\.member.id) == [missing.id])
            try app.model.assign(safariA, to: a)
            try app.model.assign(safariB, to: b)
            let location = LayoutLocation(spaceID: SpaceID("1"), displayID: DisplayID(site.displayID))
            let observation = WindowObservation(spaceID: location.spaceID, displayID: location.displayID)
            let workspace = WorkspaceSnapshot(activeSpaceID: location.spaceID,
                                              windows: [safariA: observation, safariB: observation])
            app.model.handle(.workspaceChanged(workspace), at: 0)

            let session = RecoveryLocation.session(location)
            let key = CoordinatorRecovery.LayoutKey(group: a, location: session)
            let sessionLayout = SavedLayout(location: session.placementLocation, visibleFrame: area,
                                            placements: layout.placements, splitTree: layout.splitTree)
            #expect(app.recovery.capture(sessionLayout, at: key, members: [memberA.id]))
            let placement = CoordinatorRecovery.PlacementKey(layout: key, memberID: memberA.id)
            let home = CoordinatorRecovery.Home(placement: placement, windowID: safariA)
            app.recovery.observedHomes[memberA.id] = home
            app.recovery.displaced[memberA.id] = .init(home: home, fallback: nil)
            app.recovery.restored[placement] = safariA

            @MainActor func beginSwitch(to group: GroupID, at time: UInt64) throws -> SwitchPlan {
                let plan = app.model.handle(.shortcut(group), at: time)
                return try #require(plan)
            }

            var names: [String?] = []
            app.onCurrentGroupNameChange = { names.append($0) }
            let current = try beginSwitch(to: a, at: 1)
            app.completeSwitch(current.id, focusedWindow: safariA, at: 2)
            let pending = try beginSwitch(to: b, at: 3)

            app.delete(a)

            #expect(app.currentGroupName == nil)
            #expect(app.model.pendingSwitch == pending)
            #expect(app.model.group(containing: safariA) == nil)
            #expect(app.model.group(containing: safariB) == b)
            #expect(app.recovery.rebinder.bindings == [memberB.id: safariB])
            #expect(app.recovery.rebinder.unresolved.isEmpty)
            #expect(app.recovery.excludedAutomaticWindows.contains(safariA))
            #expect(app.recovery.sessionLayouts.isEmpty)
            #expect(app.recovery.observedHomes.isEmpty)
            #expect(app.recovery.displaced.isEmpty)
            #expect(app.recovery.restored.isEmpty)
            let firstSaved = await app.recovery.flush()
            #expect(firstSaved)
            #expect(try store.load()?.groups == [writing])
            #expect(settings.load().groups.map(\.id) == [b.rawValue])
            #expect(settings.load().groups.compactMap(\.shortcut).isEmpty)

            app.completeSwitch(pending.id, focusedWindow: safariB, at: 4)
            #expect(app.model.handle(.focus(.window(safariA), origin: .user), at: 5) == nil)
            #expect(app.currentGroupName == writing.name)
            let canceled = try beginSwitch(to: b, at: 6)

            app.delete(b)
            app.completeSwitch(canceled.id, focusedWindow: safariB, at: 7)

            #expect(names == [planning.name, nil, writing.name, nil])
            #expect(app.model.groups.isEmpty)
            #expect(app.model.activeGroupID == nil)
            #expect(app.model.pendingSwitch == nil)
            #expect(app.model.workspace.windows == workspace.windows)
            #expect(!app.model.canPerform(.focus(safariB), for: canceled.id, at: 7))
            #expect(settings.load().groups.isEmpty)
            let deletionSaved = await app.recovery.flush()
            #expect(deletionSaved)
            #expect(try store.load()?.groups.isEmpty == true)

            let restarted = CowwaiCoordinator(store: settings, recoveryStore: store)
            restarted.recovery.reconcile(census)
            #expect(restarted.currentGroupName == nil)
            #expect(restarted.model.groups.isEmpty)
            #expect(restarted.recovery.rebinder.bindings.isEmpty)
            #expect(restarted.recovery.rebinder.unresolved.isEmpty)
        }
    }

    @Test func restartPrunesAStaleSnapshotAfterRecoveryWriteFails() async throws {
        try await withStores { settings, store in
            let group = SavedGroup(id: "a", name: "Planning")
            let snapshot = try RecoveryState(groups: [group])
            try store.save(snapshot)
            let app = CowwaiCoordinator(store: settings, recoveryStore: store)
            let fileManager = FileManager.default
            let backup = store.fileURL.appendingPathExtension("backup")
            try fileManager.moveItem(at: store.fileURL, to: backup)
            try fileManager.createDirectory(at: store.fileURL, withIntermediateDirectories: false)
            try Data().write(to: store.fileURL.appendingPathComponent("blocker"))

            app.delete(GroupID(group.id))

            let deletionSaved = await app.recovery.flush()
            #expect(!deletionSaved)
            #expect(app.recovery.status != nil)
            #expect(app.recovery.saved?.groups.isEmpty == true)
            try fileManager.removeItem(at: store.fileURL)
            try fileManager.moveItem(at: backup, to: store.fileURL)
            #expect(try store.load() == snapshot)

            let restarted = CowwaiCoordinator(store: settings, recoveryStore: store)
            #expect(restarted.model.groups.isEmpty)
            let pruningSaved = await restarted.recovery.flush()
            #expect(pruningSaved)
            #expect(restarted.recovery.status == nil)
            #expect(try store.load()?.groups.isEmpty == true)
        }
    }

    private func withStores(_ exercise: @MainActor (AppStateStore, RecoveryStore) async throws -> Void) async throws {
        let suite = "cowwai-group-deletion-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        try await exercise(AppStateStore(defaults: defaults), RecoveryStore(fileURL: directory.appendingPathComponent("recovery.json")))
    }
}
