import AppKit
import CowwaiCore
import CowwaiRecovery
import CowwaiTiling

struct DividerLayoutSnapshot: Equatable {
    let group: GroupID
    let members: [WindowID]
    let location: LayoutLocation?
    let area: CGRect
    let tree: SplitTree?
    let recoveryKey: CoordinatorRecovery.LayoutKey?
    let saved: SavedLayout?
    let bindings: [WindowID: UUID]
}

extension CowwaiCoordinator {
    func capture(_ group: GroupID, near id: WindowID) {
        guard let scene = scene(), let window = windows.resolve(id, in: scene),
              capture(group, near: window, in: scene, saveFramesWithoutPanes: false) else {
            feedback = "無法儲存配置。請確認成員可見、位於工作區內且窗格沒有重疊。"
            return
        }
        if case .session = scene.recoveryLocation(on: window.display) {
            feedback = "已儲存此桌面的配置（本次執行）"
        } else {
            feedback = "已儲存此桌面與顯示器的配置"
        }
    }

    @discardableResult
    func capture(_ groupID: GroupID, near window: LiveWindow, in scene: DesktopScene,
                 saveFramesWithoutPanes: Bool = true) -> Bool {
        guard let location = window.location, let group = model.groups[groupID] else { return false }
        let frames = members(of: group, near: window, in: scene).map { ($0.id, $0.frame) }
        guard canEditRecoveryLayout(groupID, near: window, members: frames.map(\.0), in: scene) else { return false }
        let area = window.display.visibleFrame
        if let saved = group.layouts[location] {
            let visible = Set(frames.map(\.0))
            // Keep the panes of minimized, closed or otherwise unavailable windows.
            guard GroupLayoutGeometry.placements(saved, in: area).allSatisfy({ visible.contains($0.0) }) else { return false }
        }
        guard !frames.isEmpty else { return false }
        guard let tree = GroupLayoutGeometry.capture(frames, in: area) else {
            if saveFramesWithoutPanes { recordRecoveryLayout(groupID, near: window, in: scene, frames: frames, tree: nil) }
            return false
        }
        guard (try? model.setLayout(tree, for: groupID, at: location)) != nil else { return false }
        recordRecoveryLayout(groupID, near: window, in: scene, frames: frames, tree: tree)
        return true
    }

    func resolveOverlapIfNeeded(for groupID: GroupID, near window: LiveWindow, in scene: DesktopScene) {
        guard let group = model.groups[groupID] else { return }
        let visibleMembers = members(of: group, near: window, in: scene)
        guard visibleMembers.count >= 2,
              GroupLayoutGeometry.hasOverlap(visibleMembers.map(\.frame)),
              canEditRecoveryLayout(groupID, near: window, members: visibleMembers.map(\.id), in: scene) else { return }
        if let location = window.location, let saved = group.layouts[location] {
            let visible = Set(visibleMembers.map(\.id))
            guard GroupLayoutGeometry.placements(saved, in: window.display.visibleFrame)
                .allSatisfy({ visible.contains($0.0) }) else { return }
        }
        split(.leftRight, groupID: groupID, near: window.id)
    }

    func split(_ direction: SplitDirection, firstShare: Double? = nil, groupID: GroupID, near id: WindowID) {
        cancelSwitch(as: .unresolved)
        guard let scene = scene(), let window = windows.resolve(id, in: scene), let group = model.groups[groupID] else { return }
        let members = members(of: group, near: window, in: scene).sorted {
            direction == .leftRight ? ($0.frame.midX, $0.frame.midY) < ($1.frame.midX, $1.frame.midY)
                : (-$0.frame.midY, $0.frame.midX) < (-$1.frame.midY, $1.frame.midX)
        }
        guard members.count >= 2 else { feedback = "此顯示器至少需要兩個可見成員"; return }
        guard canEditRecoveryLayout(groupID, near: window, members: members.map(\.id), in: scene) else {
            feedback = "請先恢復原顯示器的配置並顯示所有窗格"
            return
        }
        if let location = window.location, let saved = group.layouts[location] {
            let visible = Set(members.map(\.id))
            guard GroupLayoutGeometry.placements(saved, in: window.display.visibleFrame)
                .allSatisfy({ visible.contains($0.0) }) else { feedback = "請先顯示此配置的所有窗格"; return }
        }
        tiling.cancelDrag()
        let tree = GroupLayoutGeometry.split(members.map(\.id), direction: direction, firstShare: firstShare)
        let area = window.display.visibleFrame
        let frames = GroupLayoutGeometry.placements(tree, in: area)
        var placed: [(WindowID, CGRect)] = []
        var attempted: [LiveWindow] = []
        for (member, target) in zip(members, frames) {
            guard let current = self.scene(), let verified = windows.resolve(member.id, in: current),
                  verified.location == member.location, verified.display.id == member.display.id,
                  verified.display.visibleFrame == area else { break }
            attempted.append(member)
            guard let actual = place(verified, in: target.1, scene: current) else { break }
            placed.append((member.id, actual))
        }
        guard placed.count == members.count, let layout = GroupLayoutGeometry.capture(placed, in: area) else {
            for original in attempted.reversed() {
                guard let current = self.scene(), let verified = windows.resolve(original.id, in: current),
                      verified.location == original.location, verified.display.id == original.display.id else { continue }
                _ = place(verified, in: original.frame, scene: current)
            }
            feedback = "無法在此工作區套用分割比例"
            return
        }
        if let location = window.location, (try? model.setLayout(layout, for: groupID, at: location)) != nil {
            recordRecoveryLayout(groupID, near: window, in: scene, frames: placed, tree: layout)
        }
        feedback = nil
    }

    func place(id: AnyHashable, frame: CGRect) -> CGRect? {
        cancelSwitch(as: .unresolved)
        guard let id = id.base as? WindowID, let scene = scene(), let window = windows.resolve(id, in: scene),
              let destination = scene.display(for: frame),
              scene.spaces.status != .identified || scene.location(on: destination) != nil else { return nil }
        return place(window, in: frame, scene: scene)
    }

    func place(_ window: LiveWindow, in frame: CGRect, scene: DesktopScene) -> CGRect? {
        guard WindowOperations.place(window.handle.element, in: scene.flip(frame)),
              let actual = WindowOperations.frame(of: window.handle.element) else { return nil }
        return scene.flip(actual)
    }

    func dragTarget(at point: CGPoint) -> TilingDragTarget? {
        guard NSApp.modalWindow == nil, let scene = scene(), let window = windows.window(at: point, in: scene) else { return nil }
        if let id = model.group(containing: window.id), let group = model.groups[id] {
            for partner in members(of: group, near: window, in: scene) where partner.id != window.id {
                if let divider = divider(between: window, and: partner, at: point),
                   let placement = dividerPlacement(for: divider, in: id, near: window, scene: scene) {
                    return .divider(divider, placement: placement)
                }
            }
        }
        // Window chrome varies by app. Leave the traffic lights and embedded controls to the app.
        guard point.y >= window.frame.maxY - 28, point.x >= window.frame.minX + 65,
              WindowOperations.draggableChrome(at: scene.flip(CGRect(origin: point, size: .zero)).origin) else { return nil }
        return .move(window.tiling)
    }

    func tilingDidApply(_ change: TilingChange) {
        guard case .window(let key, _) = change, let scene = scene(), let id = key.base as? WindowID,
              let window = windows.resolve(id, in: scene), let group = model.group(containing: id) else { return }
        _ = capture(group, near: window, in: scene)
    }

    private func dividerPlacement(for divider: TilingDivider, in group: GroupID, near window: LiveWindow,
                                  scene: DesktopScene) -> TilingDividerPlacement? {
        let display = window.display
        let site = scene.recoveryLocation(on: display)
        let status = scene.spaces.status
        guard let leading = divider.leading.id.base as? WindowID, let trailing = divider.trailing.id.base as? WindowID,
              let snapshot = dividerLayoutSnapshot(for: group, at: window.location, recoverySite: site,
                                                   area: display.visibleFrame) else { return nil }
        let pair = [leading, trailing]

        func originalScene(_ coordinator: CowwaiCoordinator) -> DesktopScene? {
            guard let current = coordinator.scene(), current.spaces.status == status,
                  let originalDisplay = current.spaces.displays.first(where: { $0.id == display.id && $0.uuid == display.uuid }),
                  originalDisplay.frame == display.frame, originalDisplay.visibleFrame == display.visibleFrame,
                  current.location(on: originalDisplay) == snapshot.location,
                  current.recoveryLocation(on: originalDisplay) == site else { return nil }
            return current
        }

        func resolve(_ id: WindowID, in current: DesktopScene, using coordinator: CowwaiCoordinator) -> LiveWindow? {
            guard let window = coordinator.windows.resolve(id, in: current), window.location == snapshot.location,
                  window.display.id == display.id, window.display.uuid == display.uuid else { return nil }
            return window
        }

        return TilingDividerPlacement(isCurrent: { [weak self] in
            guard let self, let current = originalScene(self), dividerLayoutIsCurrent(snapshot) else { return false }
            return canEditDividerRecovery(snapshot, members: pair,
                connected: Set(current.spaces.displays.compactMap { $0.uuid?.uuidString }),
                active: Set(current.spaces.displays.compactMap { current.recoveryLocation(on: $0) }), preservesPanes: true)
        }, readFrames: { [weak self] in
            guard let self, let current = originalScene(self) else { return [:] }
            return Dictionary(uniqueKeysWithValues: pair.compactMap { id in
                resolve(id, in: current, using: self).map { (AnyHashable(id), $0.frame) }
            })
        }, setFrame: { [weak self] key, frame in
            guard let self, let id = key.base as? WindowID, pair.contains(id), let current = originalScene(self),
                  let verified = resolve(id, in: current, using: self), let destination = current.display(for: frame),
                  destination.id == display.id, destination.uuid == display.uuid else { return nil }
            cancelSwitch(as: .unresolved)
            return place(verified, in: frame, scene: current)
        }, commit: { [weak self] layout in
            guard let self, let current = originalScene(self) else { return false }
            return commitDividerLayout(divider, layout: layout, from: snapshot,
                connected: Set(current.spaces.displays.compactMap { $0.uuid?.uuidString }),
                active: Set(current.spaces.displays.compactMap { current.recoveryLocation(on: $0) }),
                otherVisibleFrames: {
                    snapshot.members.filter { !pair.contains($0) }.compactMap { id in
                        resolve(id, in: current, using: self).map { (id, $0.frame) }
                    }
                })
        }, didReject: { [weak self] restored in
            self?.feedback = restored ? "無法套用分隔線，已回復原窗框" : "無法套用分隔線，部分窗框無法確認已回復"
        })
    }

    func dividerLayoutSnapshot(for id: GroupID, at location: LayoutLocation?, recoverySite: RecoveryLocation?,
                               area: CGRect) -> DividerLayoutSnapshot? {
        guard let group = model.groups[id] else { return nil }
        let key = recoverySite.map { CoordinatorRecovery.LayoutKey(group: id, location: $0) }
        let members = Set(group.members)
        let bindings = Dictionary(uniqueKeysWithValues: recovery.rebinder.bindings.compactMap { member, window in
            members.contains(window) ? (window, member) : nil
        })
        return DividerLayoutSnapshot(group: id, members: group.members, location: location, area: area,
                                     tree: location.flatMap { group.layouts[$0] }, recoveryKey: key,
                                     saved: key.flatMap { recovery.layout($0) }, bindings: bindings)
    }

    func dividerLayoutIsCurrent(_ snapshot: DividerLayoutSnapshot) -> Bool {
        dividerLayoutSnapshot(for: snapshot.group, at: snapshot.location, recoverySite: snapshot.recoveryKey?.location,
                              area: snapshot.area) == snapshot
    }

    func commitDividerLayout(_ divider: TilingDivider, layout: TilingDividerLayout, from snapshot: DividerLayoutSnapshot,
                             connected: Set<String>, active: Set<RecoveryLocation>,
                             otherVisibleFrames: () -> [(WindowID, CGRect)]) -> Bool {
        guard dividerLayoutIsCurrent(snapshot), let leading = divider.leading.id.base as? WindowID,
              let trailing = divider.trailing.id.base as? WindowID,
              snapshot.members.contains(leading), snapshot.members.contains(trailing),
              canEditDividerRecovery(snapshot, members: [leading, trailing], connected: connected,
                                     active: active, preservesPanes: true) else { return false }
        guard let location = snapshot.location else { feedback = nil; return true }
        guard let key = snapshot.recoveryKey, active.contains(key.location) else { return false }
        let committed = [(leading, layout.leadingFrame), (trailing, layout.trailingFrame)]
        let saved = snapshot.saved?.splitTree
        let original = snapshot.tree ?? saved?.liveTree(bindings: recovery.rebinder.bindings)
        let trees: (live: SplitTree, saved: SavedSplitTree)
        let frames: [(WindowID, CGRect)]
        let preservesOtherLayouts: Bool
        if let original, let updated = GroupLayoutGeometry.updatingDivider(in: original, saved: saved,
            bindings: snapshot.bindings, divider: divider, layout: layout, in: snapshot.area) {
            trees = updated
            frames = committed
            preservesOtherLayouts = true
        } else {
            frames = committed + otherVisibleFrames()
            let visible = Set(frames.map(\.0))
            // Full capture is only safe when it can account for every existing pane.
            guard original.map({ GroupLayoutGeometry.panes($0, in: snapshot.area).allSatisfy {
                $0.member.map(visible.contains) == true
            } }) ?? true,
                canEditDividerRecovery(snapshot, members: frames.map(\.0), connected: connected,
                                       active: active, preservesPanes: false),
                let captured = GroupLayoutGeometry.capture(frames, in: snapshot.area) else { return false }
            trees = (captured, SavedSplitTree(captured, members: snapshot.bindings))
            preservesOtherLayouts = false
        }

        var updated = model
        guard (try? updated.setLayout(trees.live, for: snapshot.group, at: location)) != nil,
              recordRecoveryLayout(at: key, in: snapshot.area, frames: frames, members: snapshot.bindings,
                                   tree: trees.saved, preservesOtherLayouts: preservesOtherLayouts) else { return false }
        model = updated
        feedback = nil
        return true
    }

    func canEditDividerRecovery(_ snapshot: DividerLayoutSnapshot, members: [WindowID],
                                connected: Set<String>, active: Set<RecoveryLocation>, preservesPanes: Bool) -> Bool {
        let bound = Set(members.compactMap { snapshot.bindings[$0] })
        guard let key = snapshot.recoveryKey else { return bound.isDisjoint(with: recovery.displaced.keys) }
        return canEditRecoveryLayout(snapshot.group, at: key.location, members: bound,
                                     connected: connected, active: active, preservesPanes: preservesPanes)
    }

    private func members(of group: WindowGroup, near window: LiveWindow, in scene: DesktopScene) -> [LiveWindow] {
        group.members.compactMap { id in
            guard let member = id == window.id ? window : windows.resolve(id, in: scene),
                  member.display.id == window.display.id, member.location == window.location else { return nil }
            return member
        }
    }

    private func divider(between window: LiveWindow, and partner: LiveWindow, at point: CGPoint) -> TilingDivider? {
        let x = [window.tiling, partner.tiling].sorted { $0.frame.minX < $1.frame.minX }
        let y = [window.tiling, partner.tiling].sorted { $0.frame.minY < $1.frame.minY }
        let vertical = TilingDivider(orientation: .vertical, leading: x[0], trailing: x[1])
        let horizontal = TilingDivider(orientation: .horizontal, leading: y[0], trailing: y[1])
        if abs(x[0].frame.maxX - point.x) <= 4, (x[0].frame.minY...x[0].frame.maxY).contains(point.y),
           TilingGeometry.dividerLayout(for: vertical, position: point.x) != nil { return vertical }
        if abs(y[0].frame.maxY - point.y) <= 4, (y[0].frame.minX...y[0].frame.maxX).contains(point.x),
           TilingGeometry.dividerLayout(for: horizontal, position: point.y) != nil { return horizontal }
        return nil
    }
}
