import AppKit
import CowwaiCore
import CowwaiRecovery
import CowwaiSpaces

/// A managed Space ID can address a layout only while this process owns the observer.
enum RecoveryLocation: Hashable {
    case desktop(space: UUID, display: UUID)
    case session(LayoutLocation)

    init?(saved: SavedLayoutLocation) {
        guard let space = UUID(uuidString: saved.spaceID), let display = UUID(uuidString: saved.displayID),
              space.uuidString != "00000000-0000-0000-0000-000000000000" else { return nil }
        self = .desktop(space: space, display: display)
    }

    var displayID: String { placementLocation.displayID }

    // The geometry engine also accepts transient input. Only `.desktop` enters the store.
    var placementLocation: SavedLayoutLocation {
        switch self {
        case .desktop(let space, let display): return .init(spaceID: space.uuidString, displayID: display.uuidString)
        case .session(let location):
            return .init(spaceID: location.spaceID.rawValue, displayID: location.displayID.rawValue)
        }
    }

    func sharesDesktop(with other: Self) -> Bool {
        switch (self, other) {
        case (.desktop(let lhs, _), .desktop(let rhs, _)): return lhs == rhs
        case (.session(let lhs), .session(let rhs)): return lhs.spaceID == rhs.spaceID
        default: return false
        }
    }
}

extension DesktopScene {
    func recoveryLocation(on display: SpaceSnapshot.Display) -> RecoveryLocation? {
        guard let live = location(on: display), let current = display.currentSpace else { return nil }
        guard let uuid = current.id.reportedUUID, let displayID = display.uuid,
              uuid.uuidString != "00000000-0000-0000-0000-000000000000",
              !spaces.displays.flatMap(\.orderedSpaces).contains(where: {
                  $0.id.reportedUUID == uuid && $0.id != current.id
              }) else { return .session(live) }
        return .desktop(space: uuid, display: displayID)
    }
}

@MainActor
final class CoordinatorRecovery {
    struct LayoutKey: Hashable {
        let group: GroupID
        let location: RecoveryLocation
    }

    struct PlacementKey: Hashable {
        let layout: LayoutKey
        let memberID: UUID
    }

    struct Home {
        let placement: PlacementKey
        let windowID: WindowID
    }

    struct Displaced {
        let home: Home
        var fallback: RecoveryLocation?
    }

    private struct DisplayTopology: Equatable {
        let connected: Set<String>
        let visibleFrames: [String: CGRect]
        let primaryDisplayID: String?
    }

    private struct PlacementRequest: Equatable {
        let windowID: WindowID
        let destination: RecoveryLocation
        let frame: CGRect
    }

    private enum LoadError: Error { case invalidLocation }
    private static let maximumPlacementAttempts = 3

    private let writer: RecoveryWriter
    private(set) var saved: RecoveryState?
    private var loadStatus: String?
    var acceptsUpdates = true
    var status: String? { loadStatus ?? (canRetrySave ? "無法寫入復原配置" : nil) }
    var canRetrySave: Bool { writer.error != nil }
    var hasPendingWrites: Bool { writer.hasPendingWrites }
    var rebinder = WindowRebinder<WindowID>()
    var excludedAutomaticWindows: Set<WindowID> = []
    private(set) var candidatePositions: [WindowID: CGPoint] = [:]
    var sessionLayouts: [LayoutKey: SavedLayout] = [:]
    var observedHomes: [UUID: Home] = [:]
    var displaced: [UUID: Displaced] = [:]
    var restored: [PlacementKey: WindowID] = [:]
    private var placementTopology: DisplayTopology?
    private var failedPlacements: [PlacementKey: (request: PlacementRequest, count: Int)] = [:]
    private var singletonWindows: [WindowID: TimeInterval] = [:]
    private var ambiguousApps: [String: Set<pid_t>] = [:]
    private var incompleteApps: Set<String> = []
    private var quietCensuses = 0
    private static let quietCensusesBeforeIdle = 3
    private var refreshOnPoll: (@MainActor () -> Void)?
    private(set) var pollTask: Task<Void, Never>?

    static let defaultStore = RecoveryStore(fileURL: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support", isDirectory: true)
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.cowwai.WindowManager", isDirectory: true)
        .appendingPathComponent("recovery.json"))

    init(store: RecoveryStore, writer: RecoveryWriter? = nil) {
        self.writer = writer ?? RecoveryWriter(save: { try store.save($0) })
        do {
            let loaded = try store.load() ?? RecoveryState()
            // Canonicalize UUID spelling, and leave an unreadable or unsupported file intact.
            let groups = try loaded.groups.map { group in
                let layouts = try group.layouts.map { layout in
                    guard let location = RecoveryLocation(saved: layout.location) else { throw LoadError.invalidLocation }
                    return SavedLayout(location: location.placementLocation,
                                       visibleFrame: layout.visibleFrame, placements: layout.placements,
                                       splitTree: layout.splitTree)
                }
                return group.updating(layouts: layouts)
            }
            saved = try RecoveryState(groups: groups)
        } catch {
            loadStatus = "無法讀取復原配置，已保留原始檔案"
        }
    }

    deinit { pollTask?.cancel() }

    var savedAppIDs: Set<String> {
        Set(saved?.groups.flatMap { $0.members.map(\.identity.appID) } ?? [])
    }

    private var hasSavedMembers: Bool { saved?.groups.contains { !$0.members.isEmpty } == true }

    var nextPollDelay: Duration? {
        guard hasSavedMembers else { return nil }
        return quietCensuses >= Self.quietCensusesBeforeIdle ? .seconds(5) : .seconds(1)
    }

    func startPolling(_ refresh: @escaping @MainActor () -> Void) {
        guard refreshOnPoll == nil else { return }
        refreshOnPoll = refresh
        requestPoll()
    }

    func stopPolling() {
        refreshOnPoll = nil
        schedulePoll(after: nil)
        invalidateCensus()
    }

    func requestPoll(for appID: String? = nil) {
        if let appID, !savedAppIDs.contains(appID) { return }
        quietCensuses = 0
        schedulePoll(after: hasSavedMembers ? .zero : nil)
    }

    func applicationTerminated(_ processID: pid_t, appID: String) {
        singletonWindows = singletonWindows.filter { $0.key.processID != processID }
        // A replacement process can launch before a census sees the app absent.
        if let remaining = ambiguousApps[appID]?.subtracting([processID]) {
            ambiguousApps[appID] = remaining.isEmpty ? nil : remaining
        }
        requestPoll(for: appID)
    }

    func refreshAfterDesktopSettles() {
        quietCensuses = 0
        runPoll()
    }

    func scheduleNextPoll() { schedulePoll(after: nextPollDelay) }

    private func runPoll() {
        if hasSavedMembers { refreshOnPoll?() }
        scheduleNextPoll()
    }

    private func schedulePoll(after delay: Duration?) {
        pollTask?.cancel()
        pollTask = nil
        guard let delay, refreshOnPoll != nil else { return }
        pollTask = Task { [weak self] in
            if delay > .zero {
                do { try await Task.sleep(for: delay) } catch { return }
            }
            guard let self, !Task.isCancelled else { return }
            self.pollTask = nil
            self.runPoll()
        }
    }

    func update(_ state: RecoveryState) {
        guard acceptsUpdates, let saved, saved != state else { return }
        let hadMembers = hasSavedMembers
        self.saved = state
        // A focus update can also synchronize group names and add missing groups.
        let onlyRecentChanged = saved.groups.elementsEqual(state.groups) { previous, next in
            previous.id == next.id && previous.name == next.name &&
                previous.members == next.members && previous.layouts == next.layouts
        }
        writer.enqueue(state, coalescingRecent: onlyRecentChanged)
        if hadMembers != hasSavedMembers {
            quietCensuses = 0
            scheduleNextPoll()
        }
    }

    func flush(_ completion: @escaping @MainActor (Bool) -> Void) { writer.flush(completion) }

    func flush() async -> Bool {
        await withCheckedContinuation { continuation in
            flush { continuation.resume(returning: $0) }
        }
    }

    func retrySaving() {
        guard acceptsUpdates, canRetrySave else { return }
        writer.flush()
    }

    func discardFailedWrite() { writer.discardFailedWrite() }

    func deleteGroups(_ groupIDs: Set<String>) {
        guard acceptsUpdates, !groupIDs.isEmpty else { return }
        sessionLayouts = sessionLayouts.filter { !groupIDs.contains($0.key.group.rawValue) }
        guard let saved else { return }

        let removed = saved.groups.filter { groupIDs.contains($0.id) }
        guard !removed.isEmpty else { return }
        let memberIDs = Set(removed.flatMap(\.members).map(\.id))
        excludedAutomaticWindows.formUnion(memberIDs.compactMap { rebinder.bindings[$0] })
        rebinder.forgetMembers(memberIDs)
        for memberID in memberIDs { forgetPlacement(of: memberID) }

        let remaining = saved.groups.filter { !groupIDs.contains($0.id) }
        if let state = try? RecoveryState(groups: remaining) { update(state) }
    }

    func reconcile(_ census: RecoveryCensus, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let saved else { return }
        let previous = rebinder
        let settled = observeCensus(census, now: now)
        rebinder.reconcile(saved, windows: census.windows, incompleteAppIDs: census.incompleteAppIDs,
                           settledAppOnly: settled, excludedAutomaticWindows: excludedAutomaticWindows)

        // A short burst catches late windows after lifecycle events. Only a stable census backs off.
        let pendingSingleton = singletonWindows.count != settled.count
        let active = rebinder != previous || incompleteApps != census.incompleteAppIDs || pendingSingleton
        quietCensuses = active ? 0 : min(quietCensuses + 1, Self.quietCensusesBeforeIdle)
        incompleteApps = census.incompleteAppIDs
    }

    // Explicit actions contribute observations to the same settling history as scheduled polls.
    @discardableResult
    func observeCensus(_ census: RecoveryCensus, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Set<WindowID> {
        candidatePositions = census.positions
        let byApp = Dictionary(grouping: census.windows, by: { $0.value.identity.appID })
        ambiguousApps = ambiguousApps.filter { byApp[$0.key] != nil || census.incompleteAppIDs.contains($0.key) }
        var singletons: [WindowID: TimeInterval] = [:]
        for (appID, matches) in byApp {
            // Closing one of several candidates does not identify the remaining window.
            if matches.count > 1 { ambiguousApps[appID, default: []].formUnion(matches.map(\.key.processID)) }
            guard matches.count == 1, ambiguousApps[appID] == nil, !census.incompleteAppIDs.contains(appID),
                  let match = matches.first, match.value.identity.documentID == nil else { continue }
            singletons[match.key] = singletonWindows[match.key] ?? now
        }
        singletonWindows = singletons
        // Apps can publish their first window before completing restoration of its siblings.
        return Set(singletons.compactMap { now - $0.value >= 1.5 ? $0.key : nil })
    }

    func invalidateCensus() { singletonWindows.removeAll() }

    func layout(_ key: LayoutKey) -> SavedLayout? {
        switch key.location {
        case .desktop:
            return saved?.groups.first { $0.id == key.group.rawValue }?.layouts.first { $0.location == key.location.placementLocation }
        case .session:
            return sessionLayouts[key]
        }
    }

    func layouts(for groupID: GroupID) -> [(RecoveryLocation, SavedLayout)] {
        let durable = saved?.groups.first { $0.id == groupID.rawValue }?.layouts ?? []
        let desktopLayouts = durable.compactMap { layout in
            RecoveryLocation(saved: layout.location).map { ($0, layout) }
        }
        return desktopLayouts + sessionLayouts.compactMap { key, layout in
            key.group == groupID ? (key.location, layout) : nil
        }
    }

    @discardableResult
    func capture(_ layout: SavedLayout, at key: LayoutKey, members: Set<UUID>) -> Bool {
        let location = key.location.placementLocation
        guard acceptsUpdates, layout.location == location else { return false }
        switch key.location {
        case .desktop:
            guard var groups = saved?.groups, let index = groups.firstIndex(where: { $0.id == key.group.rawValue })
            else { return false }
            let layouts = groups[index].layouts.compactMap { existing -> SavedLayout? in
                guard existing.location != location else { return nil }
                // Moving a member to another display on this desktop clears its old pane.
                return existing.location.spaceID == location.spaceID ? existing.removing(members) : existing
            }
            groups[index] = groups[index].updating(layouts: layouts + [layout])
            guard let next = try? RecoveryState(groups: groups) else { return false }
            update(next)
        case .session:
            for (other, existing) in sessionLayouts where other.group == key.group && other != key &&
                other.location.sharesDesktop(with: key.location) {
                sessionLayouts[other] = existing.removing(members)
            }
            sessionLayouts[key] = layout
        }
        return true
    }

    func updatePlacementTopology(connected: Set<String>, topology: RecoveryTopology) {
        let current = DisplayTopology(connected: connected, visibleFrames: topology.visibleFrames,
                                      primaryDisplayID: topology.primaryDisplayID)
        guard placementTopology != current else { return }
        placementTopology = current
        failedPlacements.removeAll()
    }

    func confirmPlacement(_ placement: RecoveryPlacement, at key: PlacementKey, for windowID: WindowID,
                          from source: RecoveryLocation?, to destination: RecoveryLocation,
                          topology: RecoveryTopology, place: RecoveryFramePlacer) -> Bool {
        let request = PlacementRequest(windowID: windowID, destination: destination, frame: placement.frame)
        let failures = failedPlacements[key].flatMap { $0.request == request ? $0.count : nil } ?? 0
        guard let workArea = topology.visibleFrames[placement.displayID],
              let result = place(placement, windowID, source, destination, failures < Self.maximumPlacementAttempts)
        else { return false }

        if result.actual?.matches(placement.frame, at: destination, in: workArea) == true {
            failedPlacements.removeValue(forKey: key)
            return true
        }
        if result.attemptedWrite { failedPlacements[key] = (request, failures + 1) }
        return false
    }

    func forgetPlacement(of memberID: UUID) {
        observedHomes.removeValue(forKey: memberID)
        displaced.removeValue(forKey: memberID)
        restored = restored.filter { $0.key.memberID != memberID }
        failedPlacements = failedPlacements.filter { $0.key.memberID != memberID }
    }
}

extension SavedGroup {
    func updating(name: String? = nil, members: [SavedMember]? = nil,
                  layouts: [SavedLayout]? = nil, recent: [UUID]? = nil) -> Self {
        Self(id: id, name: name ?? self.name, members: members ?? self.members,
             layouts: layouts ?? self.layouts, recentMemberIDs: recent ?? recentMemberIDs)
    }

    func removing(_ memberID: UUID) -> Self {
        updating(members: members.filter { $0.id != memberID }, layouts: layouts.map { $0.removing([memberID]) },
                 recent: recentMemberIDs.filter { $0 != memberID })
    }
}

extension SavedLayout {
    func removing(_ memberIDs: Set<UUID>) -> Self {
        Self(location: location, visibleFrame: visibleFrame,
             placements: placements.filter { !memberIDs.contains($0.memberID) },
             splitTree: splitTree?.replacingMembers { memberIDs.contains($0) ? nil : $0 })
    }
}

extension SavedSplitTree {
    init(_ tree: SplitTree, members: [WindowID: UUID]) {
        switch tree {
        case .pane(let window):
            self = .pane(window.flatMap { members[$0] })
        case .split(let direction, let ratio, let first, let second):
            self = .split(direction: direction == .leftRight ? .leftRight : .topBottom, ratio: ratio,
                          first: Self(first, members: members), second: Self(second, members: members))
        }
    }

    var memberIDs: Set<UUID> {
        switch self {
        case .pane(let member): return Set([member].compactMap { $0 })
        case .split(_, _, let first, let second): return first.memberIDs.union(second.memberIDs)
        }
    }

    func replacingMembers(_ transform: (UUID) -> UUID?) -> Self {
        switch self {
        case .pane(let member): return .pane(member.flatMap(transform))
        case .split(let direction, let ratio, let first, let second):
            return .split(direction: direction, ratio: ratio,
                          first: first.replacingMembers(transform), second: second.replacingMembers(transform))
        }
    }

    func liveTree(bindings: [UUID: WindowID]) -> SplitTree {
        switch self {
        case .pane(let member): return .pane(member.flatMap { bindings[$0] })
        case .split(let direction, let ratio, let first, let second):
            return .split(direction: direction == .leftRight ? .leftRight : .topBottom, ratio: ratio,
                          first: first.liveTree(bindings: bindings), second: second.liveTree(bindings: bindings))
        }
    }
}
