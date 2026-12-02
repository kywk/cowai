import CoreGraphics
import Foundation
@testable import CowwaiApp
import CowwaiCore
import CowwaiRecovery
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
        let coordinator = CowwaiCoordinator(store: AppStateStore(defaults: defaults), recoveryStore: store)
        coordinator.recordRecoveryGroups()

        #expect(coordinator.recovery.saved == nil)
        #expect(coordinator.recovery.status != nil)
        #expect(try Data(contentsOf: store.fileURL) == bytes)
    }

    @Test(arguments: ["{broken", #"{"version":99,"groups":[]}"#])
    func incompatibleBytesAreNeverOverwritten(_ contents: String) async throws {
        let store = temporaryStore()
        let parent = store.fileURL.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: parent) }
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let bytes = Data(contents.utf8)
        try bytes.write(to: store.fileURL)

        let recovery = CoordinatorRecovery(store: store)
        recovery.update(try RecoveryState(groups: [SavedGroup(id: groupID.rawValue, name: "Work")]))
        _ = await recovery.flush()
        #expect(recovery.saved == nil)
        #expect(recovery.status != nil)
        #expect(!recovery.canRetrySave)
        #expect(try Data(contentsOf: store.fileURL) == bytes)
    }

    @Test func captureKeepsInactiveLayoutsAndSessionKeysOutOfTheFile() async throws {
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
        let saved = await recovery.flush()
        #expect(saved)
        #expect(try store.load()?.groups.first?.layouts == [original, captured])
    }

    @Test(arguments: [false, true])
    func twoGroupUnplugSwitchReconnect(missSafariBBeforeUnplug: Bool) throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        let desktop = UUID()
        let external = RecoveryLocation.desktop(space: desktop, display: UUID())
        let builtIn = RecoveryLocation.desktop(space: desktop, display: UUID())
        let externalArea = CGRect(x: -1600, y: -96, width: 1600, height: 1200)
        let space = SpaceID("1")
        typealias Display = (site: RecoveryLocation, live: LayoutLocation, workArea: CGRect)
        let unplugged: [Display] = [(builtIn, .init(spaceID: space, displayID: DisplayID(builtIn.displayID)), area)]
        let connected: [Display] = unplugged + [
            (external, .init(spaceID: space, displayID: DisplayID(external.displayID)), externalArea)
        ]

        typealias Member = (id: WindowID, saved: SavedMember, original: CGRect, fallback: CGRect)
        let safariA: Member = (
            .init(processID: 42, token: "safari-a"), .init(identity: .init(appID: "com.apple.Safari", documentID: "file:///a")),
            CGRect(x: -1600, y: -96, width: 960, height: 1200), CGRect(x: 0, y: 24, width: 480, height: 600)
        )
        let safariB: Member = (
            .init(processID: 42, token: "safari-b"), .init(identity: .init(appID: "com.apple.Safari", documentID: "file:///b")),
            CGRect(x: -1600, y: 624, width: 1600, height: 480), CGRect(x: 0, y: 384, width: 800, height: 240)
        )
        let editor: Member = (
            .init(processID: 67, token: "editor"), .init(identity: .init(appID: "example.editor", documentID: "file:///editor")),
            CGRect(x: -640, y: -96, width: 640, height: 1200), CGRect(x: 480, y: 24, width: 320, height: 600)
        )
        let notes: Member = (
            .init(processID: 84, token: "notes"), .init(identity: .init(appID: "com.apple.Notes", documentID: "file:///notes")),
            CGRect(x: -1600, y: -96, width: 1600, height: 720), CGRect(x: 0, y: 24, width: 800, height: 360)
        )
        let members = [safariA, editor, safariB, notes]
        let originalA = [safariA.id: safariA.original, editor.id: editor.original]
        let originalB = [safariB.id: safariB.original, notes.id: notes.original]
        let original = Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0.original) })
        let fallback = Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0.fallback) })

        func savedGroup(_ id: String, _ first: Member, _ second: Member,
                        direction: SavedSplitTree.Direction, ratio: Double) -> SavedGroup {
            let placements = [first, second].map { SavedPlacement(memberID: $0.saved.id, frame: $0.original) }
            let tree = SavedSplitTree.split(direction: direction, ratio: ratio,
                                            first: .pane(first.saved.id), second: .pane(second.saved.id))
            let layout = SavedLayout(location: external.placementLocation, visibleFrame: externalArea,
                                     placements: placements, splitTree: tree)
            return SavedGroup(id: id, name: id, members: [first.saved, second.saved], layouts: [layout])
        }
        let a = savedGroup("A", safariA, editor, direction: .leftRight, ratio: 0.6)
        let b = savedGroup("B", safariB, notes, direction: .topBottom, ratio: 0.4)
        try store.save(RecoveryState(groups: [a, b]))
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = CowwaiCoordinator(store: AppStateStore(defaults: defaults), recoveryStore: store)
        let windows = Dictionary(uniqueKeysWithValues: members.map { ($0.id, ObservedRecoveryWindow(identity: $0.saved.identity)) })
        coordinator.recovery.reconcile(RecoveryCensus(windows: windows))
        let bindings = coordinator.recovery.rebinder.bindings
        #expect(bindings == Dictionary(uniqueKeysWithValues: members.map { ($0.saved.id, $0.id) }))
        for group in [a, b] {
            for member in group.members {
                try coordinator.model.assign(#require(bindings[member.id]), to: GroupID(group.id))
            }
        }

        var frames = original
        var unavailable: Set<WindowID> = []
        func display(containing id: WindowID, in displays: [Display]) -> Display? {
            guard let frame = frames[id], !unavailable.contains(id) else { return nil }
            return displays.first { $0.workArea.contains(frame) }
        }
        func recover(in displays: [Display]) {
            let active = Dictionary(uniqueKeysWithValues: displays.map { ($0.site.displayID, $0.site) })
            let areas = Dictionary(uniqueKeysWithValues: displays.map { ($0.site.displayID, $0.workArea) })
            let topology = RecoveryTopology(visibleFrames: areas, primaryDisplayID: builtIn.displayID)
            coordinator.restoreRecoveryFrames(connected: Set(active.keys), active: active, topology: topology,
                                              canPlace: true, locationOf: { display(containing: $0, in: displays)?.site },
                                              place: { placement, id, _, destination, allowWrite in
                guard allowWrite, !unavailable.contains(id) else { return nil }
                frames[id] = placement.frame
                let actual = RecoveryWindowFrame(location: destination, frame: placement.frame, minimumSize: .zero)
                return RecoveryFrameResult(actual: actual, attemptedWrite: true)
            })
            coordinator.installRecoveredLayouts(in: displays)
        }
        func recall(_ group: SavedGroup, safari: Member, companion: Member, in displays: [Display],
                    at now: UInt64) -> [WindowID: CGRect] {
            var observations: [WindowID: WindowObservation] = [:]
            for id in frames.keys {
                guard let location = display(containing: id, in: displays)?.live else { continue }
                observations[id] = WindowObservation(spaceID: location.spaceID, displayID: location.displayID)
            }
            coordinator.model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: space, windows: observations)), at: now)
            let id = GroupID(group.id)
            guard let plan = coordinator.model.handle(.shortcut(id), at: now) else {
                Issue.record("Missing recall plan for group \(group.id)")
                return [:]
            }
            #expect(plan.windowsToRaise == [companion.id, safari.id])
            #expect(plan.focusTarget == safari.id)
            coordinator.model.handle(.completed(plan.id, focusedWindow: safari.id), at: now + 1)
            #expect(coordinator.model.activeGroupID == id)
            coordinator.recordRecoveryFocus(safari.id, in: id)
            return Dictionary(uniqueKeysWithValues: displays.flatMap { display in
                plan.layouts[display.live.displayID].map { GroupLayoutGeometry.placements($0, in: display.workArea) } ?? []
            })
        }

        recover(in: connected)
        #expect(recall(a, safari: safariA, companion: editor, in: connected, at: 1) == originalA)
        if missSafariBBeforeUnplug {
            // A connected sample cannot resolve Safari B, although its recovery binding still exists.
            unavailable = [safariB.id]
            recover(in: connected)
            unavailable = []
        }

        // Simulate macOS relocating the windows before recovery observes the unplug.
        frames = fallback.mapValues { $0.insetBy(dx: 30, dy: 20) }
        recover(in: unplugged)
        #expect(frames == fallback)
        #expect(frames.values.allSatisfy { area.contains($0) })
        #expect(recall(b, safari: safariB, companion: notes, in: unplugged, at: 3).isEmpty)
        recover(in: unplugged)
        #expect(try store.load()?.groups.map(\.layouts) == [a.layouts, b.layouts])

        recover(in: connected)
        #expect(frames == original)
        #expect(recall(a, safari: safariA, companion: editor, in: connected, at: 5) == originalA)
        #expect(recall(b, safari: safariB, companion: notes, in: connected, at: 7) == originalB)
        #expect(try store.load()?.groups.map(\.layouts) == [a.layouts, b.layouts])
    }

    @Test func partialResizeRetriesAcrossTopologyChanges() throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        let desktop = UUID()
        let builtIn = RecoveryLocation.desktop(space: desktop, display: UUID())
        let external = RecoveryLocation.desktop(space: desktop, display: UUID())
        let externalArea = CGRect(x: 800, y: 24, width: 1600, height: 1200)
        let original = CGRect(x: 1600, y: 224, width: 800, height: 600)
        let member = SavedMember(identity: .init(appID: "example.editor", documentID: "file:///work"))
        let layout = SavedLayout(location: external.placementLocation, visibleFrame: externalArea,
                                 placements: [.init(memberID: member.id, frame: original)])
        let group = SavedGroup(id: groupID.rawValue, name: "Work", members: [member], layouts: [layout])
        try store.save(RecoveryState(groups: [group]))

        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = CowwaiCoordinator(store: AppStateStore(defaults: defaults), recoveryStore: store)
        let window = WindowID(processID: 42, token: "editor")
        coordinator.recovery.reconcile(RecoveryCensus(windows: [window: .init(identity: member.identity)]))
        let key = CoordinatorRecovery.PlacementKey(layout: .init(group: groupID, location: external), memberID: member.id)

        let unplugged = [builtIn.displayID: area]
        let connected = [builtIn.displayID: area, external.displayID: externalArea]
        var location = external
        var frame = original
        var minimumSize = CGSize.zero
        var writes = 0
        func recover(in areas: [String: CGRect], resize: (CGRect) -> CGRect = { $0 }) {
            let sites = [builtIn, external].filter { areas[$0.displayID] != nil }
            let topology = RecoveryTopology(visibleFrames: areas, primaryDisplayID: builtIn.displayID)
            coordinator.restoreRecoveryFrames(connected: Set(areas.keys),
                                              active: Dictionary(uniqueKeysWithValues: sites.map { ($0.displayID, $0) }),
                                              topology: topology, canPlace: true, locationOf: { _ in location },
                                              place: { placement, _, _, destination, allowWrite in
                let didWrite = allowWrite && (location != destination || frame != placement.frame)
                if didWrite {
                    writes += 1
                    location = destination
                    frame = resize(placement.frame)
                }
                let actual = RecoveryWindowFrame(location: location, frame: frame, minimumSize: minimumSize)
                return RecoveryFrameResult(actual: actual, attemptedWrite: didWrite)
            })
        }
        func resizeHeightOnly(_ requested: CGRect) -> CGRect {
            CGRect(x: requested.minX, y: requested.minY, width: frame.width, height: requested.height)
        }

        recover(in: connected)
        #expect(coordinator.recovery.restored[key] == window)

        location = builtIn
        frame = CGRect(x: 460, y: 170, width: 340, height: 250)
        recover(in: unplugged, resize: resizeHeightOnly)
        #expect(writes == 1)
        #expect(frame == CGRect(x: 400, y: 124, width: 340, height: 300))
        try #require(coordinator.recovery.displaced[member.id]?.fallback == nil)

        minimumSize = CGSize(width: 500, height: 0)
        let attainable = CGRect(x: 300, y: 124, width: 500, height: 300)
        recover(in: unplugged) { _ in attainable }
        #expect(writes == 2)
        #expect(frame == attainable)
        #expect(coordinator.recovery.displaced[member.id]?.fallback == builtIn)

        for _ in 0..<8 { recover(in: connected, resize: resizeHeightOnly) }
        #expect(writes == 5)
        #expect(location == external)
        #expect(frame != original)
        #expect(coordinator.recovery.restored[key] == nil)
        #expect(coordinator.recovery.displaced[member.id] != nil)

        // The home request is unchanged when only the other display's work area changes.
        recover(in: [builtIn.displayID: area.insetBy(dx: 0, dy: 10), external.displayID: externalArea])
        #expect(writes == 6)
        #expect(frame == original)
        #expect(coordinator.recovery.restored[key] == window)
        #expect(coordinator.recovery.displaced[member.id] == nil)
    }

    @Test func recoveryPollingBacksOffAndWakesForLifecycleChanges() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        let recovery = CoordinatorRecovery(store: store)
        let member = SavedMember(identity: .init(appID: "example.editor", documentID: "file:///work"))
        let id = WindowID(processID: 11, token: "editor")
        var census = RecoveryCensus(windows: [id: .init(identity: member.identity)])
        var polls = 0
        recovery.startPolling { [unowned recovery] in
            polls += 1
            recovery.reconcile(census)
        }
        defer { recovery.stopPolling() }
        #expect(recovery.pollTask == nil)

        recovery.update(try RecoveryState(groups: [SavedGroup(id: groupID.rawValue, name: "Work", members: [member])]))
        let firstFallback = try #require(recovery.pollTask)
        recovery.requestPoll(for: member.identity.appID)
        #expect(firstFallback.isCancelled)
        let launchPoll = try #require(recovery.pollTask)
        await launchPoll.value
        #expect(polls == 1)
        #expect(recovery.rebinder.bindings[member.id] == id)
        #expect(recovery.nextPollDelay == .seconds(1))

        for _ in 0..<3 { recovery.reconcile(census) }
        #expect(recovery.nextPollDelay == .seconds(5))
        recovery.scheduleNextPoll()
        let idlePoll = try #require(recovery.pollTask)
        recovery.requestPoll(for: "example.unrelated")
        #expect(!idlePoll.isCancelled)

        let relaunched = WindowID(processID: 12, token: "replacement")
        census = RecoveryCensus(windows: [relaunched: .init(identity: member.identity)])
        recovery.applicationTerminated(id.processID, appID: member.identity.appID)
        #expect(idlePoll.isCancelled)
        let terminationPoll = try #require(recovery.pollTask)
        recovery.requestPoll(for: member.identity.appID)
        #expect(terminationPoll.isCancelled)
        let relaunchPoll = try #require(recovery.pollTask)
        await relaunchPoll.value
        #expect(polls == 2)
        #expect(recovery.rebinder.bindings[member.id] == relaunched)
        #expect(recovery.nextPollDelay == .seconds(1))

        let nextPoll = try #require(recovery.pollTask)
        recovery.refreshAfterDesktopSettles()
        #expect(polls == 3)
        #expect(nextPoll.isCancelled)
        let finalFallback = try #require(recovery.pollTask)
        recovery.deleteGroups([groupID.rawValue])
        #expect(finalFallback.isCancelled)
        #expect(recovery.pollTask == nil)
        _ = await recovery.flush()
    }

    @Test(arguments: [false, true])
    func appOnlyRecoveryWaitsForASettledSingletonAndKeepsAmbiguityExplicit(separateProcesses: Bool) async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        let identity = RecoveryWindowIdentity(appID: "example.editor")
        let member = SavedMember(identity: identity, title: "Untitled")
        let state = try RecoveryState(groups: [SavedGroup(id: groupID.rawValue, name: "Work", members: [member])])
        let recovery = CoordinatorRecovery(store: store)
        recovery.update(state)
        let first = WindowID(processID: 11, token: "first")
        let second = WindowID(processID: separateProcesses ? 12 : 11, token: "second")
        let window = ObservedRecoveryWindow(identity: identity, title: "Untitled")

        recovery.reconcile(RecoveryCensus(windows: [first: window]), now: 0)
        #expect(recovery.rebinder.bindings.isEmpty)
        recovery.reconcile(RecoveryCensus(windows: [first: window, second: window]), now: 1)
        #expect(recovery.rebinder.unresolved.first?.candidates.count == 2)
        if separateProcesses { recovery.applicationTerminated(first.processID, appID: identity.appID) }
        recovery.reconcile(RecoveryCensus(windows: [second: window]), now: 2)
        recovery.invalidateCensus()
        for time in 3...5 { recovery.reconcile(RecoveryCensus(windows: [second: window]), now: TimeInterval(time)) }
        #expect(recovery.rebinder.bindings.isEmpty)
        #expect(recovery.nextPollDelay == .seconds(5))

        try recovery.rebinder.select(second, for: member.id, in: state, windows: [second: window])
        recovery.reconcile(RecoveryCensus(incompleteAppIDs: [identity.appID]), now: 6)
        #expect(recovery.rebinder.bindings[member.id] == second)
        recovery.applicationTerminated(second.processID, appID: identity.appID)
        let relaunched = WindowID(processID: 13, token: "replacement")
        recovery.reconcile(RecoveryCensus(windows: [relaunched: window]), now: 7)
        #expect(recovery.rebinder.bindings.isEmpty)
        #expect(recovery.nextPollDelay == .seconds(1))
        recovery.reconcile(RecoveryCensus(windows: [relaunched: window]), now: 8)
        #expect(recovery.rebinder.bindings.isEmpty)
        recovery.reconcile(RecoveryCensus(windows: [relaunched: window]), now: 8.5)
        #expect(recovery.rebinder.bindings[member.id] == relaunched)
        _ = await recovery.flush()
    }

    @Test func recoverySelectionUsesFreshCandidatesAndRecordsTheirAmbiguity() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        let identity = RecoveryWindowIdentity(appID: "example.editor")
        let member = SavedMember(identity: identity, title: "Untitled")
        try store.save(RecoveryState(groups: [SavedGroup(id: groupID.rawValue, name: "Work", members: [member])]))
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let app = CowwaiCoordinator(store: AppStateStore(defaults: defaults), recoveryStore: store)
        let expired = WindowID(processID: 11, token: "expired")
        let remaining = WindowID(processID: 11, token: "remaining")
        let window = ObservedRecoveryWindow(identity: identity, title: "Untitled")
        app.recovery.reconcile(RecoveryCensus(windows: [expired: window], positions: [expired: .zero]))
        #expect(app.recovery.rebinder.unresolved.first?.candidates[expired] == window)

        let fresh = RecoveryCensus(windows: [remaining: window], positions: [remaining: CGPoint(x: 50, y: 50)])
        #expect(!app.applyRecoverySelection(member.id, to: expired, from: fresh))
        #expect(app.recovery.rebinder.bindings.isEmpty)
        #expect(app.recovery.rebinder.unresolved.first?.candidates == fresh.windows)
        #expect(app.recovery.candidatePositions == fresh.positions)
        #expect(app.model.group(containing: expired) == nil)

        let sibling = WindowID(processID: 11, token: "sibling")
        let withSibling = RecoveryCensus(windows: [remaining: window, sibling: window])
        #expect(app.applyRecoverySelection(member.id, to: remaining, from: withSibling))
        #expect(app.recovery.rebinder.bindings[member.id] == remaining)
        #expect(app.model.group(containing: remaining) == groupID)

        let now = ProcessInfo.processInfo.systemUptime
        let afterClosingSelected = RecoveryCensus(windows: [sibling: window])
        app.recovery.reconcile(afterClosingSelected, now: now)
        app.recovery.reconcile(afterClosingSelected, now: now + 2)
        #expect(app.recovery.rebinder.bindings.isEmpty)
        #expect(app.recovery.rebinder.unresolved.first?.candidates == afterClosingSelected.windows)
        _ = await app.recovery.flush()
    }

    private func temporaryStore() -> RecoveryStore {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("cowwai-recovery-\(UUID().uuidString)")
            .appendingPathComponent("recovery.json")
        return RecoveryStore(fileURL: fileURL)
    }
}
