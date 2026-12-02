import CoreGraphics
import CowwaiCore
import CowwaiRecovery
import CowwaiTiling
import Foundation
import Testing
@testable import CowwaiApp

@MainActor
struct DividerReplayTests {
    enum MissingPane: Equatable, Sendable { case minimized, unbound, empty }

    private let a = WindowID(processID: 42, token: "a")
    private let b = WindowID(processID: 42, token: "b")
    private let c = WindowID(processID: 43, token: "c")
    private let area = CGRect(x: -900, y: -70, width: 900, height: 900)

    @Test(arguments: [SplitDirection.leftRight, .topBottom], [MissingPane.minimized, .unbound, .empty])
    func crossSubtreeDividerSurvivesRecall(_ direction: SplitDirection, missing: MissingPane) async throws {
        let replay = try fixture(direction: direction, missing: missing)
        defer { replay.cleanUp() }
        let vertical = direction == .leftRight
        let requested = vertical ? area.minX + 600 : area.maxY - 600
        // The app reveals B's minimum only when the first resize is attempted.
        let applied = try #require(replay.adjust(to: requested) { id, frame in
            var actual = frame
            if id == AnyHashable(b) {
                if vertical { actual.size.width = max(240, frame.width) }
                else { actual.size.height = max(240, frame.height) }
            }
            replay.frames[id] = actual
            return actual
        })
        let attained = vertical ? area.minX + 345 : area.maxY - 345
        #expect(applied.position == attained)
        #expect(replay.writes == [AnyHashable(b), AnyHashable(b), AnyHashable(a)])
        #expect(replay.failures.isEmpty)

        let originalTree = try #require(replay.original.splitTree)
        let previousC = try #require(GroupLayoutGeometry.panes(originalTree, in: area).last?.frame)
        let saved = try #require(replay.savedLayout)
        let savedTree = try #require(saved.splitTree)
        let savedPanes = GroupLayoutGeometry.panes(savedTree, in: area)
        let expectedC: UUID? = missing == .empty ? nil : replay.third.id
        #expect(savedPanes.count == 3)
        #expect(savedPanes.first(where: { $0.member == expectedC })?.frame == previousC)
        #expect(saved.placements.first { $0.memberID == replay.third.id } ==
                replay.original.placements.first { $0.memberID == replay.third.id })
        #expect(replay.coordinator.recovery.layout(replay.otherKey) == replay.otherLayout)
        #expect(replay.coordinator.model.groups[replay.group]?.layouts[replay.otherLocation] == replay.otherTree)
        let written = await replay.coordinator.recovery.flush()
        #expect(written)
        #expect(try replay.store.load() == replay.coordinator.recovery.saved)

        let pair = [a, b]
        let liveFrames = Dictionary(uniqueKeysWithValues: pair.compactMap { id in
            replay.frames[AnyHashable(id)].map { (id, $0) }
        })
        #expect(try replay.recalledFrames(for: pair) == liveFrames)
        if missing != .empty {
            if missing == .unbound {
                let state = try #require(replay.coordinator.recovery.saved)
                var visible = replay.census
                visible[c] = ObservedRecoveryWindow(identity: replay.third.identity)
                replay.coordinator.recovery.rebinder.reconcile(state, windows: visible)
                try replay.coordinator.model.assign(c, to: replay.group)
            }
            replay.coordinator.installRecoveredLayouts(in: [(replay.key.location, replay.location, area)])
            #expect(try replay.recalledFrames(for: pair + [c]) == liveFrames.merging([c: previousC]) { _, new in new })
        }
    }

    @Test(arguments: [true, false])
    func readsBothPanesAfterTheSecondWrite(_ pairStaysAligned: Bool) async throws {
        let replay = try fixture()
        defer { replay.cleanUp() }
        let request: CGFloat = -460
        let final = try #require(TilingGeometry.dividerLayout(for: replay.divider, position: -480))
        let requested = try #require(TilingGeometry.dividerLayout(for: replay.divider, position: request))
        let result = replay.adjust(to: request) { id, frame in
            replay.frames[id] = frame
            if id == AnyHashable(a), frame == requested.leadingFrame {
                replay.frames[AnyHashable(b)] = final.trailingFrame
                if pairStaysAligned { replay.frames[id] = final.leadingFrame }
            }
            return frame
        }
        let written = await replay.coordinator.recovery.flush()
        #expect(written)
        if pairStaysAligned {
            #expect(result == final)
            let saved = try #require(replay.savedLayout)
            #expect(saved.placements.first { $0.memberID == replay.first.id }?.frame == final.leadingFrame)
            #expect(saved.placements.first { $0.memberID == replay.second.id }?.frame == final.trailingFrame)
            #expect(try replay.recalledFrames(for: [a, b]) == [a: final.leadingFrame, b: final.trailingFrame])
        } else {
            #expect(result == nil)
            try replay.expectRollback()
        }
    }

    @Test func restoresBothPanesWhenTheSecondWritePartiallyFails() throws {
        let replay = try fixture()
        defer { replay.cleanUp() }
        let result = replay.adjust(to: -460) { id, frame in
            if id == AnyHashable(a), frame != replay.originalFrames[id] {
                replay.frames[id] = frame.offsetBy(dx: -12, dy: 0)
                return nil
            }
            replay.frames[id] = frame
            return frame
        }
        #expect(result == nil)
        #expect(replay.writes == [AnyHashable(b), AnyHashable(a), AnyHashable(a), AnyHashable(b)])
        try replay.expectRollback()
    }

    @Test func rebuildsAcrossAnExistingGridWithoutChangingTheOtherRow() async throws {
        let replay = try fixture { first, second, third in
            .split(direction: .leftRight, ratio: 0.5,
                   first: .split(direction: .topBottom, ratio: 0.5, first: .pane(first), second: .pane(third)),
                   second: .split(direction: .topBottom, ratio: 0.5, first: .pane(second), second: .pane(nil)))
        }
        defer { replay.cleanUp() }
        let applied = try #require(replay.adjust(to: -350.5))
        let written = await replay.coordinator.recovery.flush()
        #expect(written)
        let saved = try #require(replay.savedLayout?.splitTree)
        let panes = GroupLayoutGeometry.panes(saved, in: area)
        let original = GroupLayoutGeometry.panes(try #require(replay.original.splitTree), in: area)
        for member in [Optional(replay.third.id), nil] {
            #expect(panes.first { $0.member == member }?.frame == original.first { $0.member == member }?.frame)
        }
        let leading = try #require(panes.first { $0.member == replay.first.id }?.frame)
        let trailing = try #require(panes.first { $0.member == replay.second.id }?.frame)
        #expect(leading.matches(applied.leadingFrame, tolerance: 1))
        #expect(trailing.matches(applied.trailingFrame, tolerance: 1))
    }

    @Test func rejectsASeamThatLeavesNoRecursivePartition() throws {
        let replay = try fixture { first, second, third in
            // Moving A/B breaks the only cut through the work area, leaving interlocking rectangles.
            .split(direction: .leftRight, ratio: 1.0 / 3,
                   first: .split(direction: .topBottom, ratio: 1.0 / 3, first: .pane(first), second: .pane(nil)),
                   second: .split(direction: .topBottom, ratio: 2.0 / 3,
                       first: .split(direction: .leftRight, ratio: 0.5,
                           first: .split(direction: .topBottom, ratio: 0.5, first: .pane(second), second: .pane(third)),
                           second: .pane(nil)), second: .pane(nil)))
        }
        defer { replay.cleanUp() }
        #expect(replay.adjust(to: -500) == nil)
        #expect(replay.writes.count == 4)
        try replay.expectRollback()
    }

    @Test(arguments: [true, false])
    func rollsBackOnlyOnTheOriginalDesktop(_ wholeDisplaySwitched: Bool) throws {
        let replay = try fixture()
        defer { replay.cleanUp() }
        let result = replay.adjust(to: -460) { id, frame in
            replay.frames[id] = frame
            if id == AnyHashable(b), frame != replay.originalFrames[id] {
                if wholeDisplaySwitched { replay.active = [replay.otherKey.location] }
                else { replay.sites[AnyHashable(a)] = replay.otherKey.location }
            }
            return frame
        }
        #expect(result == nil)
        #expect(replay.failures == [false])
        #expect(replay.writes == (wholeDisplaySwitched ? [AnyHashable(b)] : [AnyHashable(b), AnyHashable(b)]))
        if !wholeDisplaySwitched { #expect(replay.frames == replay.originalFrames) }
        #expect(try replay.store.load() == replay.initialState)
        #expect(replay.liveTree == replay.snapshot.tree)
    }

    @Test(arguments: [true, false])
    func rejectsAChangedLayoutOrMembership(_ membershipChanged: Bool) throws {
        let replay = try fixture()
        defer { replay.cleanUp() }
        if membershipChanged { replay.coordinator.model.remove(c) }
        else { try replay.coordinator.model.setLayout(.pane(a), for: replay.group, at: replay.location) }
        let revised = replay.liveTree
        #expect(replay.adjust(to: -460) == nil)
        #expect(replay.writes.isEmpty)
        #expect(replay.liveTree == revised)
        #expect(try replay.store.load() == replay.initialState)
    }

    @Test func protectsAWindowTemporarilyDisplacedFromItsHomeDisplay() throws {
        let replay = try fixture()
        defer { replay.cleanUp() }
        let unplugged = CoordinatorRecovery.LayoutKey(group: replay.group, location: .desktop(space: UUID(), display: UUID()))
        let home = CoordinatorRecovery.Home(placement: .init(layout: unplugged, memberID: replay.second.id), windowID: b)
        replay.coordinator.recovery.displaced[replay.second.id] = .init(home: home, fallback: replay.key.location)
        #expect(replay.adjust(to: -460) == nil)
        #expect(replay.writes.isEmpty)
        #expect(replay.coordinator.recovery.displaced[replay.second.id]?.home.placement.layout == unplugged)
        #expect(replay.liveTree == replay.snapshot.tree)
        #expect(try replay.store.load() == replay.initialState)
    }

    private func fixture(direction: SplitDirection = .leftRight, missing: MissingPane = .minimized,
                         tree: ((UUID, UUID, UUID) -> SavedSplitTree)? = nil) throws -> Replay {
        let group = GroupID("work")
        let displayID = UUID()
        let site = RecoveryLocation.desktop(space: UUID(), display: displayID)
        let other = RecoveryLocation.desktop(space: UUID(), display: displayID)
        let location = LayoutLocation(spaceID: SpaceID("7"), displayID: DisplayID(site.displayID))
        let otherLocation = LayoutLocation(spaceID: SpaceID("8"), displayID: location.displayID)
        let first = SavedMember(identity: .init(appID: "com.apple.Safari", documentID: "file:///a"))
        let second = SavedMember(identity: .init(appID: "com.apple.Safari", documentID: "file:///b"))
        let third = SavedMember(identity: .init(appID: "example.editor", documentID: "file:///c"))
        let axis: SavedSplitTree.Direction = direction == .leftRight ? .leftRight : .topBottom
        let savedTree = tree?(first.id, second.id, third.id) ??
            .split(direction: axis, ratio: 0.3, first: .pane(first.id),
                   second: .split(direction: axis, ratio: 0.5, first: .pane(second.id),
                                  second: .pane(missing == .empty ? nil : third.id)))
        func layout(at site: RecoveryLocation, tree: SavedSplitTree) -> SavedLayout {
            let placements = GroupLayoutGeometry.panes(tree, in: area).compactMap { pane in
                pane.member.map { SavedPlacement(memberID: $0, frame: pane.frame) }
            }
            return SavedLayout(location: site.placementLocation, visibleFrame: area, placements: placements, splitTree: tree)
        }
        let original = layout(at: site, tree: savedTree)
        let otherLayout = layout(at: other, tree: .split(direction: .topBottom, ratio: 0.4, first: .pane(second.id), second: .pane(first.id)))
        let members = missing == .empty ? [first, second] : [first, second, third]
        let state = try RecoveryState(groups: [.init(id: group.rawValue, name: "Work", members: members, layouts: [original, otherLayout])])
        let store = RecoveryStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("recovery.json"))
        try store.save(state)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let coordinator = CowwaiCoordinator(store: AppStateStore(defaults: defaults), recoveryStore: store)
        var census = [a: ObservedRecoveryWindow(identity: first.identity), b: ObservedRecoveryWindow(identity: second.identity)]
        if missing == .minimized { census[c] = ObservedRecoveryWindow(identity: third.identity) }
        coordinator.recovery.reconcile(RecoveryCensus(windows: census))
        for id in [a, b, c] where census[id] != nil { try coordinator.model.assign(id, to: group) }
        coordinator.installRecoveredLayouts(in: [(site, location, area), (other, otherLocation, area)])
        let snapshot = try #require(coordinator.dividerLayoutSnapshot(for: group, at: location, recoverySite: site, area: area))
        let frames = Dictionary(uniqueKeysWithValues: GroupLayoutGeometry.placements(try #require(snapshot.tree), in: area))
        let firstWindow = TilingWindow(id: a, frame: try #require(frames[a]))
        let secondWindow = TilingWindow(id: b, frame: try #require(frames[b]))
        let divider = direction == .leftRight ? TilingDivider(orientation: .vertical, leading: firstWindow, trailing: secondWindow)
            : TilingDivider(orientation: .horizontal, leading: secondWindow, trailing: firstWindow)
        return try Replay(coordinator: coordinator, store: store, state: state, snapshot: snapshot, divider: divider,
                          otherKey: .init(group: group, location: other), otherLocation: otherLocation,
                          first: first, second: second, third: third, census: census)
    }

    @MainActor
    private final class Replay {
        let coordinator: CowwaiCoordinator
        let store: RecoveryStore
        let initialState: RecoveryState
        let snapshot: DividerLayoutSnapshot
        let divider: TilingDivider
        let otherKey: CoordinatorRecovery.LayoutKey
        let otherLocation: LayoutLocation
        let otherTree: SplitTree?
        let first: SavedMember
        let second: SavedMember
        let third: SavedMember
        let census: [WindowID: ObservedRecoveryWindow]
        let key: CoordinatorRecovery.LayoutKey
        let original: SavedLayout
        let otherLayout: SavedLayout
        let location: LayoutLocation
        let originalFrames: [AnyHashable: CGRect]
        var frames: [AnyHashable: CGRect]
        var active: Set<RecoveryLocation>
        var sites: [AnyHashable: RecoveryLocation]
        var writes: [AnyHashable] = []
        var failures: [Bool] = []

        var group: GroupID { snapshot.group }
        var liveTree: SplitTree? { coordinator.model.groups[group]?.layouts[location] }
        var savedLayout: SavedLayout? { coordinator.recovery.layout(key) }

        init(coordinator: CowwaiCoordinator, store: RecoveryStore, state: RecoveryState, snapshot: DividerLayoutSnapshot,
             divider: TilingDivider, otherKey: CoordinatorRecovery.LayoutKey, otherLocation: LayoutLocation,
             first: SavedMember, second: SavedMember, third: SavedMember, census: [WindowID: ObservedRecoveryWindow]) throws {
            self.coordinator = coordinator
            self.store = store
            initialState = state
            self.snapshot = snapshot
            self.divider = divider
            self.otherKey = otherKey
            self.otherLocation = otherLocation
            otherTree = coordinator.model.groups[snapshot.group]?.layouts[otherLocation]
            self.first = first
            self.second = second
            self.third = third
            self.census = census
            let key = try #require(snapshot.recoveryKey)
            self.key = key
            original = try #require(snapshot.saved)
            otherLayout = try #require(coordinator.recovery.layout(otherKey))
            location = try #require(snapshot.location)
            let initialFrames = [divider.leading.id: divider.leading.frame, divider.trailing.id: divider.trailing.frame]
            originalFrames = initialFrames
            frames = initialFrames
            active = [key.location]
            sites = [divider.leading.id: key.location, divider.trailing.id: key.location]
        }

        func adjust(to position: CGFloat, write: ((AnyHashable, CGRect) -> CGRect?)? = nil) -> TilingDividerLayout? {
            let origin = key.location
            let connected = Set([origin.displayID])
            let members = [divider.leading.id, divider.trailing.id].compactMap { $0.base as? WindowID }
            return coordinator.tiling.adjustDivider(divider, to: position, using: .init(isCurrent: {
                self.active.contains(origin) && self.coordinator.dividerLayoutIsCurrent(self.snapshot) &&
                self.coordinator.canEditDividerRecovery(self.snapshot, members: members, connected: connected,
                                                        active: self.active, preservesPanes: true)
            }, readFrames: {
                self.frames.filter { self.active.contains(origin) && self.sites[$0.key] == origin }
            }, setFrame: { id, frame in
                guard self.active.contains(origin), self.sites[id] == origin else { return nil }
                self.writes.append(id)
                if let write { return write(id, frame) }
                self.frames[id] = frame
                return frame
            }, commit: { layout in
                self.coordinator.commitDividerLayout(self.divider, layout: layout, from: self.snapshot,
                    connected: connected, active: self.active, otherVisibleFrames: { [] })
            }, didReject: { self.failures.append($0) }))
        }

        func recalledFrames(for windows: [WindowID]) throws -> [WindowID: CGRect] {
            let observation = WindowObservation(spaceID: location.spaceID, displayID: location.displayID)
            let available = Dictionary(uniqueKeysWithValues: windows.map { ($0, observation) })
            coordinator.model.handle(.workspaceChanged(.init(activeSpaceID: location.spaceID, windows: available)), at: 0)
            let recalled = coordinator.model.handle(.shortcut(group), at: 0)
            let plan = try #require(recalled)
            let tree = try #require(plan.layouts[location.displayID])
            return Dictionary(uniqueKeysWithValues: GroupLayoutGeometry.placements(tree, in: snapshot.area))
        }

        func expectRollback() throws {
            #expect(failures == [true])
            #expect(frames == originalFrames)
            #expect(liveTree == snapshot.tree)
            #expect(try store.load() == initialState)
        }

        func cleanUp() {
            try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent())
        }
    }
}
