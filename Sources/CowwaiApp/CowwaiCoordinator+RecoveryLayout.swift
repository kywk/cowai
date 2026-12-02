import AppKit
import CowwaiCore
import CowwaiFocus
import CowwaiRecovery
import CowwaiSpaces

struct RecoveryWindowFrame {
    let location: RecoveryLocation
    let frame: CGRect
    let minimumSize: CGSize

    func matches(_ requested: CGRect, at destination: RecoveryLocation, in workArea: CGRect) -> Bool {
        guard location == destination, !frame.isEmpty else { return false }
        return frame.matches(requested, tolerance: 1)
            || frame.matches(attainableFrame(for: requested, in: workArea), tolerance: 1)
    }

    func attainableFrame(for requested: CGRect, in workArea: CGRect) -> CGRect {
        let width = max(requested.width, minimumSize.width)
        let height = max(requested.height, minimumSize.height)
        guard width <= workArea.width, height <= workArea.height else { return requested }
        return CGRect(x: min(requested.minX, workArea.maxX - width), y: min(requested.minY, workArea.maxY - height),
                      width: width, height: height)
    }
}

struct RecoveryFrameResult {
    let actual: RecoveryWindowFrame?
    let attemptedWrite: Bool
}

typealias RecoveryFramePlacer = (RecoveryPlacement, WindowID, RecoveryLocation?, RecoveryLocation,
                                  _ allowWrite: Bool) -> RecoveryFrameResult?

extension CowwaiCoordinator {
    func canEditRecoveryLayout(_ group: GroupID, near window: LiveWindow, members: [WindowID],
                               in scene: DesktopScene) -> Bool {
        guard let location = scene.recoveryLocation(on: window.display) else { return true }
        let visible = Set(recovery.rebinder.bindings.compactMap { members.contains($0.value) ? $0.key : nil })
        let connected = Set(scene.spaces.displays.compactMap { $0.uuid?.uuidString })
        let active = Set(scene.spaces.displays.compactMap { scene.recoveryLocation(on: $0) })
        return canEditRecoveryLayout(group, at: location, members: visible, connected: connected, active: active)
    }

    func canEditRecoveryLayout(_ group: GroupID, at location: RecoveryLocation, members visible: Set<UUID>,
                               connected: Set<String>, active: Set<RecoveryLocation>, preservesPanes: Bool = false) -> Bool {
        if !visible.isDisjoint(with: recovery.displaced.keys) { return false }
        for (site, layout) in recovery.layouts(for: group) {
            if !preservesPanes, site == location, let tree = layout.splitTree, !tree.memberIDs.isSubset(of: visible) { return false }
            let protected = !connected.contains(site.displayID) || (site.sharesDesktop(with: location) && !active.contains(site))
            if protected, layout.placements.contains(where: { visible.contains($0.memberID) }) ||
                layout.splitTree?.memberIDs.isDisjoint(with: visible) == false { return false }
        }
        return true
    }

    func recordRecoveryLayout(_ group: GroupID, near window: LiveWindow, in scene: DesktopScene,
                              frames: [(WindowID, CGRect)], tree: SplitTree?) {
        guard let location = scene.recoveryLocation(on: window.display),
              canEditRecoveryLayout(group, near: window, members: frames.map(\.0), in: scene) else { return }
        let key = CoordinatorRecovery.LayoutKey(group: group, location: location)
        let members = Dictionary(uniqueKeysWithValues: recovery.rebinder.bindings.map { ($0.value, $0.key) })
        _ = recordRecoveryLayout(at: key, in: window.display.visibleFrame, frames: frames, members: members,
                                 tree: tree.map { SavedSplitTree($0, members: members) })
    }

    func recordRecoveryLayout(at key: CoordinatorRecovery.LayoutKey, in area: CGRect,
                              frames: [(WindowID, CGRect)], members: [WindowID: UUID],
                              tree: SavedSplitTree?, preservesOtherLayouts: Bool = false) -> Bool {
        let previous = recovery.layout(key)
        let configuredPanes = tree == nil ? previous?.splitTree?.memberIDs ?? [] : []
        var captured = frames.compactMap { id, frame -> SavedPlacement? in
            guard let member = members[id], !configuredPanes.contains(member), !frame.isEmpty,
                  frame.maxX.isFinite, frame.maxY.isFinite else { return nil }
            return SavedPlacement(memberID: member, frame: frame)
        }
        guard !captured.isEmpty || (preservesOtherLayouts && previous != nil) else { return true }
        let location = key.location.placementLocation
        let savedArea = preservesOtherLayouts ? previous?.visibleFrame ?? area : area
        if savedArea != area {
            // Retained placements still use the original capture area, including after a display resize.
            let current = SavedLayout(location: location, visibleFrame: area, placements: captured)
            let topology = RecoveryTopology(visibleFrames: [location.displayID: savedArea])
            captured = topology.placements(for: current).map { SavedPlacement(memberID: $0.memberID, frame: $0.frame) }
        }
        let updated = Set(captured.map(\.memberID))
        let retained = previous?.placements.filter { !updated.contains($0.memberID) } ?? []
        let layout = SavedLayout(location: location, visibleFrame: savedArea, placements: retained + captured,
                                 splitTree: tree ?? previous?.splitTree)

        guard recovery.capture(layout, at: key, members: preservesOtherLayouts ? [] : updated) else { return false }
        for (id, _) in frames {
            guard let memberID = members[id], updated.contains(memberID) else { continue }
            let placement = CoordinatorRecovery.PlacementKey(layout: key, memberID: memberID)
            recovery.restored[placement] = id
            recovery.observedHomes[memberID] = .init(placement: placement, windowID: id)
        }
        return true
    }

    func installRecoveredLayouts(in scene: DesktopScene) {
        let displays = scene.spaces.displays.compactMap { display -> (RecoveryLocation, LayoutLocation, CGRect)? in
            guard let site = scene.recoveryLocation(on: display), let live = scene.location(on: display) else { return nil }
            return (site, live, display.visibleFrame)
        }
        installRecoveredLayouts(in: displays)
    }

    func installRecoveredLayouts(in displays: [(RecoveryLocation, LayoutLocation, CGRect)]) {
        guard let saved = recovery.saved else { return }
        let bindings = recovery.rebinder.bindings
        let bound = Set(bindings.values)
        for (site, live, workArea) in displays {
            for group in saved.groups {
                let groupID = GroupID(group.id)
                guard let tree = recovery.layout(.init(group: groupID, location: site))?.splitTree else { continue }
                if let existing = model.groups[groupID]?.layouts[live],
                   GroupLayoutGeometry.placements(existing, in: workArea).contains(where: { !bound.contains($0.0) }) {
                    // Keep local panes assigned to windows without a durable app identifier.
                    continue
                }
                let available = bindings.filter { memberID, _ in
                    recovery.displaced[memberID].map { $0.home.placement.layout.location == site } ?? true
                }
                try? model.setLayout(tree.liveTree(bindings: available), for: groupID, at: live)
            }
        }
    }

    func restoreRecoveryFrames(in scene: DesktopScene) {
        let displays = scene.spaces.displays
        let connected = Set(displays.compactMap { $0.uuid?.uuidString })
        let identified = displays.compactMap { display -> (site: RecoveryLocation, workArea: CGRect)? in
            scene.recoveryLocation(on: display).map { ($0, display.visibleFrame) }
        }
        let active = Dictionary(uniqueKeysWithValues: identified.map { ($0.site.displayID, $0.site) })
        let visibleFrames = Dictionary(uniqueKeysWithValues: identified.map { ($0.site.displayID, $0.workArea) })
        let primaryID = displays.first { $0.id == CGMainDisplayID() }?.uuid?.uuidString
        let topology = RecoveryTopology(visibleFrames: visibleFrames, primaryDisplayID: primaryID)
        restoreRecoveryFrames(connected: connected, active: active, topology: topology,
                              canPlace: canApplyRecoveryFrames && !WindowOperations.frontmostHasDialog(),
                              locationOf: { id in
            windows.resolve(id, in: scene).flatMap { scene.recoveryLocation(on: $0.display) }
        }, place: { placement, id, source, destination, allowWrite in
            applyRecoveryPlacement(placement, to: id, from: source, to: destination,
                                   workArea: visibleFrames[placement.displayID], allowWrite: allowWrite)
        })
    }

    func restoreRecoveryFrames(connected: Set<String>, active: [String: RecoveryLocation], topology: RecoveryTopology,
                               canPlace: Bool, locationOf: (WindowID) -> RecoveryLocation?,
                               place: RecoveryFramePlacer) {
        guard let saved = recovery.saved else { return }
        recovery.updatePlacementTopology(connected: connected, topology: topology)
        let bindings = recovery.rebinder.bindings
        for (member, home) in recovery.observedHomes where bindings[member] == home.windowID &&
            !connected.contains(home.placement.layout.location.displayID) {
            if recovery.displaced[member] == nil {
                recovery.displaced[member] = .init(home: home, fallback: nil)
                recovery.restored.removeValue(forKey: home.placement)
            }
        }
        var observedHomes: [UUID: CoordinatorRecovery.Home] = [:]

        for group in saved.groups {
            let groupID = GroupID(group.id)
            let layouts = recovery.layouts(for: groupID).filter { active[$0.0.displayID] == $0.0 }
            for member in group.members {
                guard let id = bindings[member.id] else { continue }
                let source = locationOf(id)
                if let displaced = recovery.displaced[member.id] {
                    if canPlace, restoreDisplaced(displaced, windowID: id, source: source,
                                                  connected: connected, active: active, topology: topology, place: place) {
                        observedHomes[member.id] = .init(placement: displaced.home.placement, windowID: id)
                    }
                    continue
                }
                guard let source else {
                    // The window can drop out of the visible scene before its display disconnects.
                    if let home = recovery.observedHomes[member.id], home.windowID == id {
                        observedHomes[member.id] = home
                    }
                    continue
                }
                let matches = layouts.filter { site, layout in
                    site.sharesDesktop(with: source) && layout.placements.contains { $0.memberID == member.id }
                }
                guard let (site, layout) = matches.first(where: { $0.0 == source }) ??
                        (matches.count == 1 ? matches.first : nil) else { continue }
                let key = CoordinatorRecovery.PlacementKey(layout: .init(group: groupID, location: site), memberID: member.id)
                let home = CoordinatorRecovery.Home(placement: key, windowID: id)
                if source == site { observedHomes[member.id] = home }
                guard canPlace, recovery.restored[key] != id,
                      let proposal = topology.placements(for: layout).first(where: { $0.memberID == member.id }),
                      recovery.confirmPlacement(proposal, at: key, for: id, from: source, to: site,
                                                topology: topology, place: place)
                else { continue }
                recovery.restored[key] = id
                observedHomes[member.id] = home
            }
        }
        recovery.observedHomes = observedHomes
    }

    private func restoreDisplaced(_ displaced: CoordinatorRecovery.Displaced, windowID: WindowID, source: RecoveryLocation?,
                                  connected: Set<String>, active: [String: RecoveryLocation],
                                  topology: RecoveryTopology, place: RecoveryFramePlacer) -> Bool {
        let key = displaced.home.placement
        let origin = key.layout.location
        let member = key.memberID
        guard let layout = recovery.layout(key.layout),
              let proposal = topology.placements(for: layout).first(where: { $0.memberID == member }),
              let destination = active[proposal.displayID] else { return false }
        let sameWindow = displaced.home.windowID == windowID
        if connected.contains(origin.displayID) {
            guard !proposal.isFallback, destination == origin,
                  source?.sharesDesktop(with: origin) == true ||
                    displaced.fallback.map({ $0 == source }) == true || (displaced.fallback == nil && sameWindow),
                  recovery.confirmPlacement(proposal, at: key, for: windowID, from: source, to: origin,
                                            topology: topology, place: place) else { return false }
            recovery.displaced.removeValue(forKey: member)
            recovery.restored[key] = windowID
            return true
        }
        guard proposal.isFallback, sameWindow,
              displaced.fallback.map({ !connected.contains($0.displayID) }) ?? true,
              recovery.confirmPlacement(proposal, at: key, for: windowID, from: source, to: destination,
                                        topology: topology, place: place) else { return false }
        recovery.displaced[member]?.fallback = destination
        return false
    }

    private func applyRecoveryPlacement(_ placement: RecoveryPlacement, to windowID: WindowID,
                                        from source: RecoveryLocation?, to destination: RecoveryLocation,
                                        workArea: CGRect?, allowWrite: Bool) -> RecoveryFrameResult? {
        guard canApplyRecoveryFrames, !WindowOperations.frontmostHasDialog(), let workArea,
              let current = scene(),
              let display = current.spaces.displays.first(where: { $0.uuid?.uuidString == destination.displayID }),
              current.recoveryLocation(on: display) == destination, display.visibleFrame == workArea else { return nil }
        let handle: FocusWindow
        var target = placement.frame
        if let source {
            guard let window = windows.resolve(windowID, in: current), current.recoveryLocation(on: window.display) == source
            else { return nil }
            let actual = RecoveryWindowFrame(location: source, frame: window.frame, minimumSize: window.minimumSize)
            if !allowWrite || actual.matches(placement.frame, at: destination, in: workArea) {
                return RecoveryFrameResult(actual: actual, attemptedWrite: false)
            }
            if source == destination { target = actual.attainableFrame(for: placement.frame, in: workArea) }
            handle = window.handle
        } else {
            guard allowWrite, let displaced = windows.displacedWindowOutsideDisplays(windowID, in: current) else { return nil }
            handle = displaced
        }

        // The position and size writes can succeed independently. Confirm from the resulting frame.
        WindowOperations.place(handle.element, in: current.flip(target))
        guard let after = scene(), let placed = windows.resolve(windowID, in: after),
              placed.display.visibleFrame == workArea,
              let location = after.recoveryLocation(on: placed.display) else {
            return RecoveryFrameResult(actual: nil, attemptedWrite: true)
        }
        let actual = RecoveryWindowFrame(location: location, frame: placed.frame, minimumSize: placed.minimumSize)
        return RecoveryFrameResult(actual: actual, attemptedWrite: true)
    }
}
