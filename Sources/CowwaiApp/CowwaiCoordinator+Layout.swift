import AppKit
import CowwaiCore
import CowwaiTiling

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
                if let divider = divider(between: window, and: partner, at: point) { return .divider(divider) }
            }
        }
        // Window chrome varies by app. Leave the traffic lights and embedded controls to the app.
        guard point.y >= window.frame.maxY - 28, point.x >= window.frame.minX + 65,
              WindowOperations.draggableChrome(at: scene.flip(CGRect(origin: point, size: .zero)).origin) else { return nil }
        return .move(window.tiling)
    }

    func tilingDidApply(_ change: TilingChange) {
        guard let scene = scene() else { return }
        switch change {
        case .window(let key, _):
            guard let id = key.base as? WindowID, let window = windows.resolve(id, in: scene),
                  let group = model.group(containing: id) else { return }
            _ = capture(group, near: window, in: scene)
        case .divider(let divider, let geometry):
            guard let leading = divider.leading.id.base as? WindowID, let trailing = divider.trailing.id.base as? WindowID,
                  let window = windows.resolve(leading, in: scene), let location = window.location,
                  let group = model.group(containing: leading), group == model.group(containing: trailing),
                  !capture(group, near: window, in: scene), let existing = model.groups[group]?.layouts[location] else { return }
            let vertical = divider.orientation == .vertical
            let updated = GroupLayoutGeometry.updatingDivider(in: existing, direction: vertical ? .leftRight : .topBottom,
                                                               first: vertical ? leading : trailing,
                                                               second: vertical ? trailing : leading,
                                                               ratio: vertical ? geometry.fraction : 1 - geometry.fraction)
            guard let current = model.groups[group] else { return }
            let frames = members(of: current, near: window, in: scene).map { ($0.id, $0.frame) }
            guard canEditRecoveryLayout(group, near: window, members: frames.map(\.0), in: scene),
                  (try? model.setLayout(updated, for: group, at: location)) != nil else { return }
            recordRecoveryLayout(group, near: window, in: scene, frames: frames, tree: updated)
        }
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
