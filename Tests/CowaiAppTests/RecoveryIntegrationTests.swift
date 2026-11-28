import CoreGraphics
import Foundation
@testable import CowaiApp
import CowaiCore
import CowaiRecovery
import Testing

@MainActor
struct RecoveryIntegrationTests {
    private let groupID = GroupID("work")
    private let area = CGRect(x: 0, y: 24, width: 800, height: 600)

    @Test func startupPreservesAnIncompatibleFile() throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        let member = SavedMember(identity: .init(appID: "example.editor"))
        let sessionID = SavedLayoutLocation(spaceID: "12", displayID: UUID().uuidString)
        let layout = SavedLayout(location: sessionID, visibleFrame: area,
                                 placements: [.init(memberID: member.id, frame: area)])
        try store.save(RecoveryState(groups: [SavedGroup(id: groupID.rawValue, name: "Work", members: [member], layouts: [layout])]))
        let bytes = try Data(contentsOf: store.fileURL)

        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = CowaiCoordinator(store: AppStateStore(defaults: defaults), recoveryStore: store)
        coordinator.recordRecoveryGroups()

        #expect(coordinator.recovery.saved == nil)
        #expect(coordinator.recovery.status != nil)
        #expect(try Data(contentsOf: store.fileURL) == bytes)
    }

    @Test func captureKeepsInactiveLayoutsAndSessionKeysOutOfTheFile() throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        let member = SavedMember(identity: .init(appID: "example.editor", documentID: "file:///work"))
        let activeDisplay = UUID()
        let inactiveSite = SavedLayoutLocation(spaceID: UUID().uuidString, displayID: UUID().uuidString)
        let original = SavedLayout(location: inactiveSite, visibleFrame: area.offsetBy(dx: 800, dy: 0),
                                   placements: [.init(memberID: member.id, frame: area.offsetBy(dx: 800, dy: 0))],
                                   splitTree: .pane(member.id))
        try store.save(RecoveryState(groups: [SavedGroup(id: groupID.rawValue, name: "Work", members: [member], layouts: [original])]))

        let recovery = CoordinatorRecovery(store: store)
        let session = RecoveryLocation.session(.init(spaceID: SpaceID("12"), displayID: DisplayID(activeDisplay.uuidString)))
        let sessionLayout = SavedLayout(location: session.placementLocation, visibleFrame: area,
                                        placements: [.init(memberID: member.id, frame: area)])
        let sessionKey = CoordinatorRecovery.LayoutKey(group: groupID, location: session)
        #expect(recovery.capture(sessionLayout, at: sessionKey, members: [member.id]))
        #expect(recovery.layout(sessionKey) == sessionLayout)

        let active = RecoveryLocation.desktop(space: UUID(), display: activeDisplay)
        let captured = SavedLayout(location: active.placementLocation, visibleFrame: area,
                                   placements: [.init(memberID: member.id, frame: area.insetBy(dx: 40, dy: 30))])
        #expect(recovery.capture(captured, at: .init(group: groupID, location: active), members: [member.id]))
        #expect(try store.load()?.groups.first?.layouts == [original, captured])
    }

    @Test func appOnlyRecoveryWaitsForASettledSingletonAndKeepsAmbiguityExplicit() throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        let identity = RecoveryWindowIdentity(appID: "example.editor")
        let member = SavedMember(identity: identity, title: "Untitled")
        let state = try RecoveryState(groups: [SavedGroup(id: groupID.rawValue, name: "Work", members: [member])])
        let recovery = CoordinatorRecovery(store: store)
        recovery.update(state)
        let first = WindowID(processID: 11, token: "first")
        let second = WindowID(processID: 11, token: "second")
        let window = ObservedRecoveryWindow(identity: identity, title: "Untitled")

        recovery.reconcile(RecoveryCensus(windows: [first: window]), now: 0)
        #expect(recovery.rebinder.bindings.isEmpty)
        recovery.reconcile(RecoveryCensus(windows: [first: window, second: window]), now: 1)
        #expect(recovery.rebinder.unresolved.first?.candidates.count == 2)
        recovery.reconcile(RecoveryCensus(windows: [second: window]), now: 2)
        recovery.reconcile(RecoveryCensus(windows: [second: window]), now: 4)
        #expect(recovery.rebinder.bindings.isEmpty)

        try recovery.rebinder.select(second, for: member.id, in: state, windows: [second: window])
        recovery.reconcile(RecoveryCensus(incompleteAppIDs: [identity.appID]), now: 5)
        #expect(recovery.rebinder.bindings[member.id] == second)
        recovery.reconcile(RecoveryCensus(), now: 6)
        let relaunched = WindowID(processID: 12, token: "replacement")
        recovery.reconcile(RecoveryCensus(windows: [relaunched: window]), now: 7)
        #expect(recovery.rebinder.bindings.isEmpty)
        recovery.reconcile(RecoveryCensus(windows: [relaunched: window]), now: 9)
        #expect(recovery.rebinder.bindings[member.id] == relaunched)
    }

    private func temporaryStore() -> RecoveryStore {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("cowai-recovery-\(UUID().uuidString)")
            .appendingPathComponent("recovery.json")
        return RecoveryStore(fileURL: fileURL)
    }
}
