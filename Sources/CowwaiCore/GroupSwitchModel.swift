public enum GroupModelError: Error, Equatable {
    case groupAlreadyExists(GroupID)
    case unknownGroup(GroupID)
    case layoutMemberOutsideGroup(WindowID)
    case duplicateLayoutMember(WindowID)
    case invalidSplitRatio
}

public struct WindowGroup: Equatable, Sendable {
    public let id: GroupID
    public fileprivate(set) var name: String
    public fileprivate(set) var members: [WindowID] = []
    public fileprivate(set) var layouts: [LayoutLocation: SplitTree] = [:]
    public fileprivate(set) var recentMembers: [WindowID] = []
}

/// The coordinator owns one model and feeds it serialized events. Event and
/// execution times are milliseconds from the same monotonic clock.
public struct GroupSwitchModel {
    public private(set) var groups: [GroupID: WindowGroup] = [:]
    public private(set) var workspace = WorkspaceSnapshot(activeSpaceID: nil, windows: [:])

    /// The last group whose switch finished with focus confirmed on its target.
    public private(set) var activeGroupID: GroupID?
    public private(set) var pendingSwitch: SwitchPlan?

    private let switchTimeoutMilliseconds: UInt64
    private var switchSequence: UInt64 = 0

    public init(switchTimeoutMilliseconds: UInt64 = 1_000) {
        self.switchTimeoutMilliseconds = switchTimeoutMilliseconds
    }

    public func group(containing window: WindowID) -> GroupID? {
        groups.first { $0.value.members.contains(window) }?.key
    }

    /// A click on an already-focused window can be the only signal of an explicit selection.
    public func needsClickConfirmation(for window: WindowID) -> Bool {
        guard let group = group(containing: window) else { return false }
        return pendingSwitch.map { $0.focusTarget != window } ?? (group != activeGroupID)
    }

    public mutating func createGroup(_ id: GroupID, name: String) throws {
        guard groups[id] == nil else { throw GroupModelError.groupAlreadyExists(id) }
        groups[id] = WindowGroup(id: id, name: name)
    }

    public mutating func renameGroup(_ id: GroupID, to name: String) throws {
        guard groups[id] != nil else { throw GroupModelError.unknownGroup(id) }
        groups[id]?.name = name
    }

    public mutating func deleteGroup(_ id: GroupID) {
        guard groups.removeValue(forKey: id) != nil else { return }
        if activeGroupID == id { activeGroupID = nil }
        if pendingSwitch?.groupID == id { pendingSwitch = nil }
    }

    /// Restore shortcut preference without treating a recovered window as a user focus event.
    public mutating func restoreRecentMembers(_ windows: [WindowID], for groupID: GroupID) {
        guard let group = groups[groupID] else { return }
        let members = Set(group.members)
        var seen: Set<WindowID> = []
        groups[groupID]?.recentMembers = windows.filter { members.contains($0) && seen.insert($0).inserted }
    }

    /// Adds a window or moves it from its previous group, clearing the old panes.
    public mutating func assign(_ window: WindowID, to groupID: GroupID) throws {
        guard let group = groups[groupID] else { throw GroupModelError.unknownGroup(groupID) }
        guard !group.members.contains(window) else { return }
        remove(window)
        groups[groupID]?.members.append(window)
        if pendingSwitch?.groupID == groupID {
            pendingSwitch = nil
        }
    }

    public mutating func remove(_ window: WindowID) {
        guard let groupID = group(containing: window), var group = groups[groupID] else { return }
        group.members.removeAll { $0 == window }
        group.recentMembers.removeAll { $0 == window }
        group.layouts = group.layouts.mapValues { layout in
            layout.mapMembers { $0 == window ? nil : $0 }
        }
        groups[groupID] = group
        if pendingSwitch?.groupID == groupID {
            pendingSwitch = nil
        }
    }

    /// A nil layout removes the saved configuration for this location.
    public mutating func setLayout(_ layout: SplitTree?, for groupID: GroupID, at location: LayoutLocation) throws {
        guard let group = groups[groupID] else { throw GroupModelError.unknownGroup(groupID) }
        if let layout {
            var assigned: Set<WindowID> = []
            try layout.validate(members: Set(group.members), assigned: &assigned)
        }
        guard group.layouts[location] != layout else { return }
        groups[groupID]?.layouts[location] = layout
        if pendingSwitch?.groupID == groupID, pendingSwitch?.spaceID == location.spaceID {
            pendingSwitch = nil
        }
    }

    @discardableResult
    public mutating func handle(_ event: SwitchEvent, at now: UInt64) -> SwitchPlan? {
        if let plan = pendingSwitch, now >= plan.deadlineMilliseconds {
            pendingSwitch = nil
        }

        switch event {
        case .workspaceChanged(let snapshot):
            workspace = snapshot
            if let plan = pendingSwitch,
               snapshot.activeSpaceID != plan.spaceID || !isFocusable(plan.focusTarget, in: plan.spaceID) {
                pendingSwitch = nil
            }
        case .focus(.window(let window), origin: .user):
            let replacesSwitch = pendingSwitch != nil
            pendingSwitch = nil
            guard let spaceID = workspace.activeSpaceID, isFocusable(window, in: spaceID),
                  let groupID = group(containing: window), let group = groups[groupID] else { return nil }
            recordFocus(window, in: groupID)
            if activeGroupID != groupID || replacesSwitch {
                return beginSwitch(to: group, in: spaceID, focusing: window, at: now)
            }
        case .focus(.dialog, let origin):
            if case .executor(let id) = origin, pendingSwitch?.id != id { break }
            pendingSwitch = nil
        case .focus(.applicationActivated, origin: .user), .focus(.unresolved, origin: .user):
            pendingSwitch = nil
        case .focus, .tick:
            break
        case .shortcut(let groupID):
            pendingSwitch = nil
            guard let group = groups[groupID], let spaceID = workspace.activeSpaceID else { return nil }
            let target = group.recentMembers.first { isFocusable($0, in: spaceID) }
                ?? group.members.first { isFocusable($0, in: spaceID) }
            if let target {
                return beginSwitch(to: group, in: spaceID, focusing: target, at: now)
            }
        case .completed(let id, let focusedWindow):
            guard let plan = pendingSwitch, plan.id == id else { return nil }
            pendingSwitch = nil
            if focusedWindow == plan.focusTarget {
                activeGroupID = plan.groupID
                recordFocus(plan.focusTarget, in: plan.groupID)
            }
        }
        return nil
    }

    public func isCurrent(_ id: SwitchID, at now: UInt64) -> Bool {
        guard let plan = pendingSwitch else { return false }
        return plan.id == id && now < plan.deadlineMilliseconds
    }

    /// Call immediately before each platform operation. A changed sibling can be
    /// skipped while the target and other members remain eligible.
    public func canPerform(_ operation: SwitchOperation, for id: SwitchID, at now: UInt64) -> Bool {
        guard let plan = pendingSwitch, isCurrent(id, at: now) else { return false }
        switch operation {
        case .arrange(let window, let displayID):
            let location = LayoutLocation(spaceID: plan.spaceID, displayID: displayID)
            return plan.layouts[displayID]?.contains(window) == true && isArrangeable(window, at: location)
        case .raise(let window):
            return plan.windowsToRaise.contains(window) && isFocusable(window, in: plan.spaceID)
        case .focus(let window):
            return window == plan.focusTarget
        }
    }

    private func isFocusable(_ window: WindowID, in spaceID: SpaceID) -> Bool {
        guard let observation = workspace.windows[window], observation.spaceID == spaceID else { return false }
        return observation.availability == .available || observation.availability == .fullScreen
    }

    private func isArrangeable(_ window: WindowID, at location: LayoutLocation) -> Bool {
        guard let observation = workspace.windows[window] else { return false }
        return observation.spaceID == location.spaceID && observation.displayID == location.displayID
            && observation.availability == .available
    }

    private mutating func recordFocus(_ window: WindowID, in groupID: GroupID) {
        groups[groupID]?.recentMembers.removeAll { $0 == window }
        groups[groupID]?.recentMembers.insert(window, at: 0)
    }

    private mutating func beginSwitch(
        to group: WindowGroup, in spaceID: SpaceID, focusing target: WindowID, at now: UInt64
    ) -> SwitchPlan? {
        let deadline = now + min(switchTimeoutMilliseconds, UInt64.max - now)
        guard deadline > now else { return nil }

        var layouts: [DisplayID: SplitTree] = [:]
        for (location, layout) in group.layouts where location.spaceID == spaceID {
            layouts[location.displayID] = layout.mapMembers { window in
                isArrangeable(window, at: location) ? window : nil
            }
        }
        let companions = group.members.filter { $0 != target && isFocusable($0, in: spaceID) }

        switchSequence += 1
        let plan = SwitchPlan(id: SwitchID(sequence: switchSequence), groupID: group.id, spaceID: spaceID,
                              deadlineMilliseconds: deadline, layouts: layouts,
                              windowsToRaise: companions + [target], focusTarget: target)
        pendingSwitch = plan
        return plan
    }
}
