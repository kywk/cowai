import AppKit
import CowwaiCore
import CowwaiFocus
import CowwaiRecovery

extension CowwaiCoordinator {
    func refreshRecovery(applyFrames: Bool = true) {
        guard isTrusted else { recovery.invalidateCensus(); return }
        guard recovery.saved?.groups.contains(where: { !$0.members.isEmpty }) == true ||
                !recovery.rebinder.bindings.isEmpty || !recovery.rebinder.unresolved.isEmpty else { return }
        guard spaceStatus != .settling || !applyFrames else { return }
        reconcileRecovery(readRecoveryCensus())
        guard state.experimentalSpaces, let scene = scene(), scene.spaces.status == .identified else { return }
        if applyFrames { restoreRecoveryFrames(in: scene) }
        installRecoveredLayouts(in: scene)
    }

    private func reconcileRecovery(_ census: RecoveryCensus) {
        let previous = recovery.rebinder.bindings
        recovery.reconcile(census)
        synchronizeRecoveredMembers(previous: previous)
    }

    func recordRecoveryGroups() {
        if let state = recoveryStateAfter({ _ in }) { recovery.update(state) }
    }

    func recordRecoveryAssignment(_ window: LiveWindow, to groupID: GroupID) {
        guard recovery.saved != nil else { return }
        let previous = recovery.rebinder.bindings
        let boundID = previous.first { $0.value == window.id }?.key
        let previousGroup = recovery.saved?.groups.first { $0.members.contains { $0.id == boundID } }
        let existing = previousGroup?.members.first { $0.id == boundID }
        let observed = windows.recoveryMetadata(for: window)
        guard let member = existing ?? observed.map({ SavedMember(identity: $0.identity, title: $0.title) }) else { return }
        if previousGroup?.id == groupID.rawValue { return }
        guard let next = recoveryStateAfter({ groups in
            for index in groups.indices {
                if groups[index].id == previousGroup?.id { groups[index] = groups[index].removing(member.id) }
                if groups[index].id == groupID.rawValue {
                    groups[index] = groups[index].updating(members: groups[index].members + [member])
                }
            }
        }) else { return }

        var rebinder = recovery.rebinder
        if let observed, existing == nil {
            var census = readRecoveryCensus(including: [observed.identity.appID])
            census.windows[window.id] = observed
            guard (try? rebinder.select(window.id, for: member.id, in: next, windows: census.windows,
                                        incompleteAppIDs: census.incompleteAppIDs,
                                        excludedAutomaticWindows: recovery.excludedAutomaticWindows)) != nil else { return }
            recovery.observeCensus(census)
        }
        recovery.excludedAutomaticWindows.remove(window.id)
        if let previousGroup { removeSessionPlacement(member.id, from: GroupID(previousGroup.id)) }
        recovery.rebinder = rebinder
        recovery.update(next)
        synchronizeRecoveredMembers(previous: previous)
    }

    func recordRecoveryRemoval(_ windowID: WindowID) {
        recovery.excludedAutomaticWindows.insert(windowID)
        guard let memberID = recovery.rebinder.bindings.first(where: { $0.value == windowID })?.key,
              let group = recovery.saved?.groups.first(where: { $0.members.contains { $0.id == memberID } }),
              let next = recoveryStateAfter({ groups in
                  if let index = groups.firstIndex(where: { $0.id == group.id }) {
                      groups[index] = groups[index].removing(memberID)
                  }
              }) else { return }
        removeSessionPlacement(memberID, from: GroupID(group.id))
        recovery.update(next)
        refreshRecovery(applyFrames: false)
        recovery.scheduleNextPoll()
    }

    func recordRecoveryFocus(_ windowID: WindowID, in groupID: GroupID) {
        guard let memberID = recovery.rebinder.bindings.first(where: { $0.value == windowID })?.key,
              let next = recoveryStateAfter({ groups in
                  guard let index = groups.firstIndex(where: { $0.id == groupID.rawValue }),
                        groups[index].members.contains(where: { $0.id == memberID }) else { return }
                  let recent = groups[index].recentMemberIDs.filter { $0 != memberID }
                  groups[index] = groups[index].updating(recent: [memberID] + recent)
              }) else { return }
        recovery.update(next)
    }

    func addRecoveryMenu(to menu: NSMenu, focused: FocusWindow?) {
        if let status = recovery.status { GroupMenu.add(status, to: menu, enabled: false) {} }
        if recovery.canRetrySave {
            GroupMenu.add("重試儲存復原配置", to: menu) { [weak self] in self?.recovery.retrySaving() }
        }
        let unresolved = recovery.rebinder.unresolved
        guard isTrusted, !unresolved.isEmpty else { return }
        let picker = GroupMenu.subMenu("重新綁定視窗（\(unresolved.count)）", in: menu)
        let focusedID = focused.flatMap { windows.registeredID(for: $0) }
        for (slot, entry) in unresolved.enumerated() {
            let group = model.groups[GroupID(entry.groupID)]?.name ?? entry.groupID
            let appName = recoveryAppName(entry.member.identity.appID)
            let title = entry.member.title.flatMap { $0.isEmpty ? nil : $0 } ?? appName
            let duplicates = unresolved.contains { other in
                other.member.id != entry.member.id && other.groupID == entry.groupID && other.member.title == entry.member.title
            }
            let memberLabel = duplicates ? "\(title)（\(slot + 1)）" : title
            let submenu = GroupMenu.subMenu("\(group) · \(memberLabel)", in: picker)
            if let focusedID, entry.candidates[focusedID] != nil {
                GroupMenu.add("使用目前視窗", to: submenu) { [weak self] in
                    self?.rebindRecovery(entry.member.id, to: focusedID)
                }
            }
            if entry.candidates.isEmpty {
                GroupMenu.add("尚無可選視窗（\(appName)）", to: submenu, enabled: false) {}
            }
            let candidates = entry.candidates.sorted { lhs, rhs in
                (lhs.value.title ?? "", lhs.key.processID, lhs.key.token) <
                    (rhs.value.title ?? "", rhs.key.processID, rhs.key.token)
            }
            for (index, candidate) in candidates.enumerated() {
                let title = candidate.value.title.flatMap { $0.isEmpty ? nil : $0 } ?? appName
                let label: String
                if candidates.count == 1 {
                    label = title
                } else if let origin = recovery.candidatePositions[candidate.key] {
                    let position = String(format: "%.0f, %.0f", Double(origin.x), Double(origin.y))
                    label = "\(title)（\(index + 1) · \(position)）"
                } else {
                    label = "\(title)（\(index + 1)）"
                }
                GroupMenu.add(label, to: submenu) { [weak self] in
                    self?.rebindRecovery(entry.member.id, to: candidate.key)
                }
            }
        }
    }

    private func recoveryStateAfter(_ edit: (inout [SavedGroup]) -> Void) -> RecoveryState? {
        guard let saved = recovery.saved else { return nil }
        var groups = saved.groups
        for group in state.groups {
            if let index = groups.firstIndex(where: { $0.id == group.id }) {
                groups[index] = groups[index].updating(name: group.name)
            } else {
                groups.append(SavedGroup(id: group.id, name: group.name))
            }
        }
        edit(&groups)
        return try? RecoveryState(groups: groups)
    }

    private func rebindRecovery(_ memberID: UUID, to windowID: WindowID) {
        guard !isQuitting, isTrusted, recovery.saved != nil else { return }
        if applyRecoverySelection(memberID, to: windowID, from: readRecoveryCensus()), let scene = scene() {
            installRecoveredLayouts(in: scene)
        }
    }

    func applyRecoverySelection(_ memberID: UUID, to windowID: WindowID, from census: RecoveryCensus) -> Bool {
        guard let saved = recovery.saved else { return false }
        let previous = recovery.rebinder.bindings
        guard let window = census.windows[windowID],
              (try? recovery.rebinder.select(windowID, for: memberID, in: saved, windows: census.windows,
                                             incompleteAppIDs: census.incompleteAppIDs,
                                             excludedAutomaticWindows: recovery.excludedAutomaticWindows)) != nil else {
            reconcileRecovery(census)
            recovery.scheduleNextPoll()
            feedback = "視窗已變更，請重新開啟選單後再選擇"
            return false
        }
        recovery.observeCensus(census)
        recovery.excludedAutomaticWindows.remove(windowID)
        if let next = recoveryStateAfter({ groups in
            for index in groups.indices where groups[index].members.contains(where: { $0.id == memberID }) {
                let members = groups[index].members.map { member -> SavedMember in
                    guard member.id == memberID else { return member }
                    let identity = RecoveryWindowIdentity(appID: member.identity.appID,
                        documentID: member.identity.documentID ?? window.identity.documentID)
                    return SavedMember(id: memberID, identity: identity, title: window.title ?? member.title)
                }
                groups[index] = groups[index].updating(members: members)
            }
        }) { recovery.update(next) }
        synchronizeRecoveredMembers(previous: previous)
        feedback = "已重新綁定視窗"
        return true
    }

    private func readRecoveryCensus(including additional: Set<String> = []) -> RecoveryCensus {
        let census = windows.recoveryCensus(for: recovery.savedAppIDs.union(additional), useWindowNumbers: state.experimentalSpaces)
        for id in census.expiredWindows { tiling.forgetWindow(id) }
        recovery.excludedAutomaticWindows.subtract(census.expiredWindows)
        return census
    }

    private func synchronizeRecoveredMembers(previous: [UUID: WindowID]) {
        let bindings = recovery.rebinder.bindings
        guard previous != bindings, let saved = recovery.saved else { return }
        let boundWindows = Set(bindings.values)
        for (memberID, windowID) in previous where bindings[memberID] != windowID {
            model.remove(windowID)
            if !boundWindows.contains(windowID) { windows.clearObservedFocus(windowID) }
        }
        for group in saved.groups {
            let groupID = GroupID(group.id)
            for member in group.members {
                if let id = bindings[member.id] { try? model.assign(id, to: groupID) }
            }
            let sessionRecent = model.groups[groupID]?.recentMembers.filter { !boundWindows.contains($0) } ?? []
            model.restoreRecentMembers(sessionRecent + group.recentMemberIDs.compactMap { bindings[$0] }, for: groupID)
        }
        preserveUnassignedFocus(identifying: windows.registeredID)
    }

    private func removeSessionPlacement(_ memberID: UUID, from group: GroupID) {
        for (key, layout) in recovery.sessionLayouts where key.group == group {
            recovery.sessionLayouts[key] = layout.removing([memberID])
        }
        recovery.forgetPlacement(of: memberID)
    }

    private func recoveryAppName(_ appID: String) -> String {
        NSRunningApplication.runningApplications(withBundleIdentifier: appID).first?.localizedName ?? appID
    }
}
