import AppKit
import ApplicationServices
import CowwaiCore
import CowwaiFocus
import CowwaiRecovery
import CowwaiSpaces
import CowwaiTiling

@MainActor
final class CowwaiCoordinator {
    private enum QuitPhase { case running, saving, failed, approved }

    private let store: AppStateStore
    let recovery: CoordinatorRecovery
    private var quitPhase = QuitPhase.running
    private var isRunning = false
    var isQuitting: Bool { quitPhase != .running }
    let namingDialog = NamingDialog()
    private(set) var state: AppState
    var model = GroupSwitchModel() {
        didSet { updateCurrentGroupName() }
    }
    private(set) var currentGroupName: String?
    var onCurrentGroupNameChange: ((String?) -> Void)?
    let windows = VisibleWindows()
    var feedback: String?
    private(set) var spaceStatus: SpaceSnapshot.Status = .publicOnly
    private(set) var dragMonitoring = false
    private(set) var registeredTilingKeys: [TilingHotKey: TilingAction] = [:]

    private let publicSpaces = SpaceObserver()
    private lazy var experimentalSpaces = SpaceObserver(mode: .experimentalSkyLight)
    private var spaceObserver: SpaceObserver { state.experimentalSpaces ? experimentalSpaces : publicSpaces }
    private lazy var focus = FocusObserver(onEvent: { [weak self] in self?.receive($0) },
                                           onDiagnostic: { [weak self] in self?.receive($0) })
    private var lastUserWindow: FocusWindow? {
        didSet { if oldValue != lastUserWindow { unassignedFocusTime = nil } }
    }
    private var unassignedFocusTime: UInt64?
    private var unsettledFocus: FocusWindow?
    private var focusLeftActiveGroup = false
    private var focusedWindowOutsideGroup = false
    private var lastReplayedSpace: SpaceID?
    private var clickMonitor: Any?
    private var appLifecycleTokens: [NSObjectProtocol] = []
    private var executor: Task<Void, Never>?
    private var executingID: SwitchID?
    private var initiatingFocus: FocusWindow?
    private var expectedActivation: (pid: pid_t, expires: UInt64)?
    private static let namingFocusOperationID = UInt64.max

    private(set) lazy var groupKeys = GroupHotKeys { [weak self] slot in
        guard let self, let group = self.state.groups.first(where: { $0.shortcut == slot }) else { return }
        self.select(GroupID(group.id), from: self.focusedHandle())
    }

    lazy var tiling = TilingController(
        focusedWindow: { [weak self] in self?.currentWindow()?.tiling },
        dragTarget: { [weak self] in self?.dragTarget(at: $0) },
        setFrame: { [weak self] in self?.place(id: $0, frame: $1) },
        didApply: { [weak self] in self?.tilingDidApply($0) }
    )

    convenience init(store: AppStateStore, recoveryStore: RecoveryStore? = nil) {
        self.init(store: store, recovery: CoordinatorRecovery(store: recoveryStore ?? CoordinatorRecovery.defaultStore))
    }

    init(store: AppStateStore, recovery: CoordinatorRecovery) {
        self.store = store
        self.recovery = recovery
        state = store.load()
        recovery.deleteGroups(state.deletedGroupIDs ?? [])
        for group in recovery.saved?.groups ?? [] where !state.groups.contains(where: { $0.id == group.id }) {
            state.groups.append(AppState.Group(id: group.id, name: group.name, shortcut: nil))
        }
        for group in state.groups { try? model.createGroup(GroupID(group.id), name: group.name) }
    }

    func start() {
        guard !isRunning, !isQuitting else { return }
        isRunning = true
        observeSpaces()
        refreshAccess()
        refreshGroupKeys()
        registerTilingKeys()
        observeApplicationLifecycle()
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            MainActor.assumeIsolated {
                // Global monitors receive events asynchronously. Use the click's original screen point.
                guard let point = event.cgEvent?.location else { return }
                self?.confirmClickedWindow(at: point)
            }
        }
        recovery.startPolling { [weak self] in self?.refreshRecovery() }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
        recovery.stopPolling()
        namingDialog.interrupt()
        stopExecution()
        tiling.stop()
        dragMonitoring = false
        registeredTilingKeys.removeAll()
        groupKeys.stop()
        focus.stop()
        spaceObserver.stop()
        for token in appLifecycleTokens { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        appLifecycleTokens.removeAll()
    }

    func requestQuit(_ reply: @escaping @MainActor (Bool) -> Void) -> NSApplication.TerminateReply {
        switch quitPhase {
        case .saving: return .terminateLater
        case .approved: return .terminateNow
        case .running, .failed: break
        }
        quitPhase = .saving
        recovery.acceptsUpdates = false
        stop()
        guard recovery.hasPendingWrites else {
            quitPhase = .approved
            return .terminateNow
        }
        recovery.flush { [weak self] success in
            self?.quitPhase = success ? .approved : .failed
            reply(success)
        }
        return .terminateLater
    }

    func continueAfterFailedQuit() {
        guard quitPhase == .failed else { return }
        recovery.acceptsUpdates = true
        quitPhase = .running
    }

    func discardAfterFailedQuit() {
        guard quitPhase == .failed else { return }
        recovery.discardFailedWrite()
        quitPhase = .approved
    }

    var isTrusted: Bool { FocusObserver.isAccessibilityTrusted() }

    private var windowOperationsAreIdle: Bool {
        !isQuitting && executingID == nil && NSApp.modalWindow == nil && NSEvent.pressedMouseButtons == 0
    }

    var canApplyRecoveryFrames: Bool { windowOperationsAreIdle }

    func requestAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        refreshAccess()
    }

    func refreshAccess() {
        guard !isQuitting else { return }
        guard isTrusted else {
            focus.stop()
            recovery.invalidateCensus()
            if dragMonitoring { tiling.stopDragMonitoring() }
            dragMonitoring = false
            return
        }
        if !focus.isRunning {
            try? focus.start()
            lastUserWindow = focus.currentFocusedWindow() ?? lastUserWindow
            recovery.requestPoll()
        }
        retryDragMonitoring()
    }

    func retryDragMonitoring() {
        do {
            try tiling.startDragMonitoring()
            dragMonitoring = true
        } catch {
            dragMonitoring = false
        }
    }

    func requestDragAccess() {
        if !CGPreflightListenEventAccess() { _ = CGRequestListenEventAccess() }
        retryDragMonitoring()
    }

    func toggleExperimentalSpaces() {
        guard !isQuitting else { return }
        spaceObserver.stop()
        state.experimentalSpaces.toggle()
        store.save(state)
        lastReplayedSpace = nil
        unsettledFocus = nil
        invalidateWorkspace()
        observeSpaces()
        recovery.requestPoll()
    }

    func scene() -> DesktopScene? {
        guard !isQuitting, isTrusted else { return nil }
        return DesktopScene(spaceObserver.snapshot())
    }

    func focusedHandle() -> FocusWindow? {
        if let current = focus.currentFocusedWindow() {
            lastUserWindow = current
            return current
        }
        // The naming dialog can leave cowwai frontmost until the next app selection.
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() ? lastUserWindow : nil
    }

    func currentWindow() -> LiveWindow? {
        guard NSApp.modalWindow == nil, let handle = focusedHandle(), let scene = scene() else { return nil }
        return windows.verify(handle, in: scene)
    }

    func nameGroup(_ title: String, initial: String = "", save: (String) -> Void) {
        guard !isQuitting, NSApp.modalWindow == nil else { return }
        namingDialog.run(
            capture: verifiedDocumentBeforeNaming,
            prompt: {
                unsettledFocus = nil
                cancelSwitch(as: .dialog)
                return NamingDialog.askName(title, initial: initial)
            },
            save: save,
            isSafeToRestore: { windowOperationsAreIdle && isTrusted },
            frontmostPID: { NSWorkspace.shared.frontmostApplication?.processIdentifier },
            resolve: { id -> FocusWindow? in
                guard let scene = scene(), let window = windows.resolve(id, in: scene),
                      !WindowOperations.hasDialog(in: id.processID, targetWindow: window.handle.element) else { return nil }
                return window.handle
            },
            focus: { target in
                // Keep the generated AX focus event from triggering a group switch.
                focus.cancelExpectedFocus(operationID: Self.namingFocusOperationID)
                focus.expectFocus(on: target, operationID: Self.namingFocusOperationID)
                _ = WindowOperations.focus(target.element)
            }
        )
    }

    private func verifiedDocumentBeforeNaming() -> WindowID? {
        guard let handle = focus.currentFocusedWindow(), let scene = scene(),
              let document = windows.verify(handle, in: scene),
              !WindowOperations.hasDialog(in: document.id.processID),
              focus.currentFocusedWindow() == handle else { return nil }
        return document.id
    }

    func create(_ name: String) {
        guard !isQuitting else { return }
        let groupID = GroupID(UUID().uuidString)
        guard (try? model.createGroup(groupID, name: name)) != nil else { return }
        let used = Set(state.groups.compactMap(\.shortcut))
        let shortcut = GroupHotKeys.slots.first { !used.contains($0) }
        state.groups.append(AppState.Group(id: groupID.rawValue, name: name, shortcut: shortcut))
        store.save(state)
        recordRecoveryGroups()
        refreshGroupKeys()
    }

    func rename(_ id: GroupID, to name: String) {
        guard !isQuitting, let index = state.groups.firstIndex(where: { $0.id == id.rawValue }),
              (try? model.renameGroup(id, to: name)) != nil else { return }
        state.groups[index].name = name
        store.save(state)
        recordRecoveryGroups()
    }

    func delete(_ id: GroupID) {
        guard !isQuitting, let group = model.groups[id] else { return }
        state.groups.removeAll { $0.id == id.rawValue }
        state.deletedGroupIDs = (state.deletedGroupIDs ?? []).union([id.rawValue])
        store.save(state)

        recovery.excludedAutomaticWindows.formUnion(group.members)
        recovery.deleteGroups([id.rawValue])
        for member in group.members { windows.clearObservedFocus(member) }
        model.deleteGroup(id)
        if let executingID, model.pendingSwitch?.id != executingID { stopExecution() }
        if let unsettledFocus, let window = windows.registeredID(for: unsettledFocus), group.members.contains(window) {
            self.unsettledFocus = nil
        }
        feedback = nil
        refreshGroupKeys()
    }

    private func updateCurrentGroupName() {
        let name = focusedWindowOutsideGroup ? nil : model.activeGroupID.flatMap { model.groups[$0]?.name }
        guard name != currentGroupName else { return }
        currentGroupName = name
        onCurrentGroupNameChange?(name)
    }

    private func isWindowOutsideGroups(_ handle: FocusWindow) -> Bool {
        guard let registeredID = windows.registeredID(for: handle) else { return true }
        return model.group(containing: registeredID) == nil
    }

    func setShortcut(_ slot: Int?, for id: GroupID) {
        guard !isQuitting, let index = state.groups.firstIndex(where: { $0.id == id.rawValue }) else { return }
        if let slot, !GroupHotKeys.slots.contains(slot) || state.groups.contains(where: {
            $0.id != id.rawValue && $0.shortcut == slot
        }) { return }
        state.groups[index].shortcut = slot
        store.save(state)
        refreshGroupKeys()
    }

    func assign(_ id: WindowID, to group: GroupID) {
        guard let scene = scene(), let window = windows.resolve(id, in: scene),
              (try? model.assign(id, to: group)) != nil else { feedback = "目前視窗無法確認"; return }
        feedback = nil
        if group == model.activeGroupID,
           let handle = focusedHandle(), windows.registeredID(for: handle) == id {
            focusedWindowOutsideGroup = false
            updateCurrentGroupName()
        }
        preserveUnassignedFocus { $0 == window.handle ? id : nil }
        recordRecoveryAssignment(window, to: group)
        if !capture(group, near: window, in: scene) {
            resolveOverlapIfNeeded(for: group, near: window, in: scene)
        }
    }

    func remove(_ id: WindowID) {
        guard let scene = scene(), windows.resolve(id, in: scene) != nil else { feedback = "目前視窗無法確認"; return }
        let removedFocused = focusedHandle().flatMap { windows.registeredID(for: $0) } == id
        model.remove(id)
        windows.clearObservedFocus(id)
        feedback = nil
        recordRecoveryRemoval(id)
        if removedFocused {
            focusedWindowOutsideGroup = true
            updateCurrentGroupName()
        }
    }

    func select(_ groupID: GroupID, from handle: FocusWindow?) {
        guard !isQuitting else { return }
        cancelSwitch(as: .unresolved)
        guard NSApp.modalWindow == nil, let group = model.groups[groupID], let scene = scene(),
              !WindowOperations.frontmostHasDialog() else { return }
        // Separate Spaces use the desktop on the initiating window's screen. With shared
        // Spaces, the same native ID admits eligible companions on every matching screen.
        let scope: SwitchScope
        if scene.spaces.status == .identified {
            let context = handle.flatMap { windows.verify($0, in: scene) }
            let pointer = NSEvent.mouseLocation
            let display = context?.display ?? scene.spaces.displays.first { $0.frame.contains(pointer) }
            guard let display, let location = scene.location(on: display) else {
                feedback = "目前顯示器的桌面無法排列"
                return
            }
            scope = .native(location.spaceID)
        } else {
            scope = .visibleOperation(SpaceID("visible:\(UUID().uuidString)"))
        }
        let recent = updateWorkspace(in: scope, for: group, scene: scene)
        let preferred: SwitchPlan?
        if case .visibleOperation = scope, let recent {
            preferred = model.handle(.focus(.window(recent), origin: .user), at: Self.now)
        } else {
            preferred = nil
        }
        guard let plan = preferred ?? model.handle(.shortcut(groupID), at: Self.now) else {
            feedback = "此群組沒有可驗證的可見視窗"
            clearWorkspace()
            return
        }
        execute(plan, in: scope, scene: scene, initialFocus: handle)
    }

    private func observeSpaces() {
        spaceObserver.start { [weak self] event, snapshot in
            guard let self else { return }
            self.spaceStatus = snapshot.status
            switch event {
            case .initial: break
            case .activeSpaceChanged, .displayConfigurationChanged:
                self.invalidateWorkspace()
            case .settled:
                self.recovery.refreshAfterDesktopSettles()
                let pending = self.unsettledFocus
                self.unsettledFocus = nil
                if let pending { self.userFocused(pending) }
            }
        }
    }

    private func observeApplicationLifecycle() {
        let workspace = NSWorkspace.shared
        appLifecycleTokens = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification]
            .map { name in
                workspace.notificationCenter.addObserver(forName: name, object: workspace, queue: .main) { [weak self] note in
                    guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if name == NSWorkspace.didTerminateApplicationNotification {
                            self.applicationTerminated(app)
                        } else if let appID = app.bundleIdentifier {
                            self.recovery.requestPoll(for: appID)
                        }
                    }
                }
            }
    }

    private func applicationTerminated(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        if lastUserWindow?.processIdentifier == pid { lastUserWindow = nil }
        let expired = windows.forget(processID: pid)
        for id in expired { tiling.forgetWindow(id) }
        recovery.excludedAutomaticWindows.subtract(expired)
        if let appID = app.bundleIdentifier { recovery.applicationTerminated(pid, appID: appID) }
    }

    private func refreshGroupKeys() { groupKeys.update(Set(state.groups.compactMap(\.shortcut))) }

    private func registerTilingKeys() {
        for command in TilingCommand.sections.flatMap(\.1) {
            var next = registeredTilingKeys
            next[command.hotKey] = command.action
            if (try? tiling.setHotKeys(next)) != nil { registeredTilingKeys = next }
        }
    }

    func receive(_ event: FocusEvent) {
        guard !isQuitting else { return }
        switch event {
        case .applicationActivated(let app):
            guard app.activationPolicy == .regular, app.processIdentifier != getpid() else { return }
            if let expectedActivation, app.processIdentifier == expectedActivation.pid,
               Self.now < expectedActivation.expires { return }
            if let initiatingFocus, app.processIdentifier == initiatingFocus.processIdentifier,
               focus.currentFocusedWindow() == initiatingFocus { return }
            if let appID = app.bundleIdentifier,
               recovery.rebinder.unresolved.contains(where: { $0.member.identity.appID == appID }) {
                recovery.requestPoll(for: appID)
            }
            unsettledFocus = nil
            cancelSwitch(as: .applicationActivated)
            if state.experimentalSpaces,
               let handle = focus.currentFocusedWindow(),
               handle.processIdentifier == app.processIdentifier,
               let scene = scene(),
               let window = windows.verify(handle, in: scene),
               model.group(containing: window.id) != nil {
                recordUserFocus(handle, registeredID: window.id, at: Self.now)
                userFocused(handle)
            } else {
                focusLeftActiveGroup = true
                if let handle = focus.currentFocusedWindow(),
                   handle.processIdentifier == app.processIdentifier,
                   isWindowOutsideGroups(handle) {
                    focusedWindowOutsideGroup = true
                    updateCurrentGroupName()
                }
            }
        case .windowFocused(let window):
            let registeredID = windows.registeredID(for: window)
            if let registeredID, let groupID = model.group(containing: registeredID) {
                if groupID != model.activeGroupID {
                    focusLeftActiveGroup = true
                }
                if !state.experimentalSpaces || (groupID == model.activeGroupID && !focusLeftActiveGroup) {
                    focusedWindowOutsideGroup = false
                    updateCurrentGroupName()
                }
            } else {
                focusLeftActiveGroup = true
                focusedWindowOutsideGroup = true
                updateCurrentGroupName()
            }
            recordUserFocus(window, registeredID: registeredID, at: Self.now)
            userFocused(window)
        case .expectedWindowFocused:
            break
        }
    }

    func recordUserFocus(_ handle: FocusWindow, registeredID: WindowID?, at time: UInt64) {
        lastUserWindow = handle
        guard let id = registeredID, let group = model.group(containing: id) else {
            unassignedFocusTime = time
            return
        }
        unassignedFocusTime = nil
        windows.recordObservedFocus(id, at: time)
        if !state.experimentalSpaces { recordRecoveryFocus(id, in: group) }
    }

    /// Carry the current focus into a newly assigned window's history.
    func preserveUnassignedFocus(identifying resolve: (FocusWindow) -> WindowID?) {
        guard let time = unassignedFocusTime, let handle = lastUserWindow,
              let id = resolve(handle), model.group(containing: id) != nil else { return }
        windows.recordObservedFocus(id, at: time)
        unassignedFocusTime = nil
    }

    private func receive(_ diagnostic: FocusDiagnostic) {
        switch diagnostic {
        case .ignoredWindowChange(_, let reason)
            where reason == .nonStandardWindow || reason == .modalWindow || reason == .differentTopLevelElement:
            unsettledFocus = nil
            cancelSwitch(as: .dialog)
        case .accessibilityTrustLost:
            invalidateWorkspace()
            tiling.stopDragMonitoring()
            dragMonitoring = false
        default:
            break
        }
    }

    /// Activating an app by clicking its already-focused window may emit only an app event.
    /// A hit on that precise AX window distinguishes the click from a Dock or app-switcher activation.
    private func confirmClickedWindow(at point: CGPoint) {
        guard state.experimentalSpaces, let handle = focus.currentFocusedWindow(),
              let scene = scene(), let window = windows.verify(handle, in: scene),
              model.needsClickConfirmation(for: window.id) else { return }
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y),
                                               &element) == .success, let element else { return }
        let top = WindowOperations.attribute(kAXWindowAttribute, of: element)
        guard CFEqual(element, handle.element) || top.map({ CFEqual($0, handle.element) }) == true else { return }
        recordUserFocus(handle, registeredID: window.id, at: Self.now)
        userFocused(handle)
    }

    private func userFocused(_ handle: FocusWindow) {
        guard state.experimentalSpaces else { cancelSwitch(as: .unresolved); return }
        let snapshot = spaceObserver.snapshot()
        if snapshot.status == .settling { unsettledFocus = handle; return }
        guard snapshot.status == .identified, let scene = DesktopScene(snapshot),
              let window = windows.verify(handle, in: scene), let location = window.location,
              let groupID = model.group(containing: window.id), let group = model.groups[groupID] else {
            focusLeftActiveGroup = true
            cancelSwitch(as: .unresolved)
            return
        }
        guard focus.currentFocusedWindow() == handle else { return }

        let scope = SwitchScope.native(location.spaceID)
        let shouldReplay = lastReplayedSpace != location.spaceID || executingID != nil ||
            (model.activeGroupID == groupID && focusLeftActiveGroup)
        focusLeftActiveGroup = false
        updateWorkspace(in: scope, for: group, scene: scene, including: window)
        let plan = model.handle(.focus(.window(window.id), origin: .user), at: Self.now)
            ?? (shouldReplay ? model.handle(.shortcut(groupID), at: Self.now) : nil)
        recordRecoveryFocus(window.id, in: groupID)
        if let plan { execute(plan, in: scope, scene: scene, initialFocus: handle) } else {
            stopExecution()
            if model.activeGroupID == groupID {
                focusedWindowOutsideGroup = false
                updateCurrentGroupName()
            }
        }
    }

    private enum SwitchScope {
        case native(SpaceID)
        case visibleOperation(SpaceID)

        // This key is only used for a single explicit command. No desktop is identified
        // and no configuration is stored under it.
        var id: SpaceID {
            switch self {
            case .native(let id), .visibleOperation(let id): return id
            }
        }

        func includes(_ window: LiveWindow) -> Bool {
            switch self {
            case .native(let id): return window.location?.spaceID == id
            case .visibleOperation: return window.location == nil
            }
        }
    }

    @discardableResult
    private func updateWorkspace(in scope: SwitchScope, for group: WindowGroup, scene: DesktopScene,
                                 including target: LiveWindow? = nil) -> WindowID? {
        let members: [LiveWindow]
        switch scope {
        case .visibleOperation:
            members = windows.observePublicMembers(group.members, in: scene)
        case .native:
            members = group.members.compactMap { id in id == target?.id ? target : windows.resolve(id, in: scene) }
        }
        var observations: [WindowID: WindowObservation] = [:]
        var eligible: [WindowID] = []
        for window in members where scope.includes(window) {
            observations[window.id] = WindowObservation(spaceID: scope.id, displayID: window.location?.displayID)
            eligible.append(window.id)
        }
        let recent = windows.mostRecentlyFocused(in: eligible)
        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: scope.id, windows: observations)), at: Self.now)
        return recent
    }

    private func execute(_ plan: SwitchPlan, in scope: SwitchScope, scene: DesktopScene, initialFocus: FocusWindow?) {
        stopExecution()
        feedback = nil
        executingID = plan.id
        initiatingFocus = initialFocus
        let placements = scene.spaces.displays.flatMap { display -> [(WindowID, DisplayID, CGRect)] in
            guard let location = scene.location(on: display), location.spaceID == plan.spaceID,
                  let tree = plan.layouts[location.displayID] else { return [] }
            return GroupLayoutGeometry.placements(tree, in: display.visibleFrame).map { ($0, location.displayID, $1) }
        }
        executor = Task { [weak self] in
            await self?.perform(plan, in: scope, placements: placements, initialFocus: initialFocus)
        }
    }

    private func perform(_ plan: SwitchPlan, in scope: SwitchScope, placements: [(WindowID, DisplayID, CGRect)],
                         initialFocus: FocusWindow?) async {
        var allowedFocus: Set<FocusWindow> = Set([initialFocus].compactMap { $0 })
        var partial = false
        var focusedTarget: LiveWindow?
        defer {
            if executingID == plan.id {
                let now = Self.now
                let confirmedTarget = model.isCurrent(plan.id, at: now) ? focusedTarget : nil
                completeSwitch(plan.id, focusedWindow: confirmedTarget?.id, at: now)
                if let target = confirmedTarget {
                    recordRecoveryFocus(target.id, in: plan.groupID)
                    windows.recordObservedFocus(target.id, at: now)
                    lastReplayedSpace = target.location?.spaceID
                    feedback = partial ? "部分視窗無法完全套用配置" : nil
                } else {
                    focus.cancelExpectedFocus(operationID: plan.id.sequence)
                    expectedActivation = nil
                }
                executingID = nil
                executor = nil
                initiatingFocus = nil
                if case .visibleOperation = scope { clearWorkspace() }
            }
        }

        func current() -> Bool {
            guard model.isCurrent(plan.id, at: Self.now),
                  !WindowOperations.frontmostHasDialog() else { return false }
            return focus.currentFocusedWindow().map { allowedFocus.contains($0) } ?? true
        }

        func arrange(_ placement: (WindowID, DisplayID, CGRect)) {
            let (id, display, frame) = placement
            let op = SwitchOperation.arrange(id, on: display)
            guard model.canPerform(op, for: plan.id, at: Self.now), let scene = scene(),
                  let window = windows.resolve(id, in: scene), scope.includes(window),
                  window.location?.displayID == display else { partial = true; return }
            if !window.frame.matches(frame, tolerance: 1) {
                let actual = place(window, in: frame, scene: scene)
                if actual?.matches(frame, tolerance: 1) != true { partial = true }
            }
        }

        func raise(_ id: WindowID) {
            guard model.canPerform(.raise(id), for: plan.id, at: Self.now), let scene = scene(),
                  let window = windows.resolve(id, in: scene), scope.includes(window) else { partial = true; return }
            if allowedFocus.insert(window.handle).inserted { focus.expectFocus(on: window.handle, operationID: plan.id.sequence) }
            if !WindowOperations.raise(window.handle.element) { partial = true }
        }

        func requestFocus() -> LiveWindow? {
            guard let scene = scene(), model.canPerform(.focus(plan.focusTarget), for: plan.id, at: Self.now),
                  let target = windows.resolve(plan.focusTarget, in: scene), scope.includes(target) else { return nil }
            if focus.currentFocusedWindow() != target.handle {
                allowedFocus.insert(target.handle)
                focus.expectFocus(on: target.handle, operationID: plan.id.sequence)
                expectedActivation = (target.id.processID, Self.now + 300)
                _ = WindowOperations.focus(target.handle.element)
            }
            return target
        }

        let outcome = await SwitchExecutor.run(
            plan, placements: placements, isCurrent: current, arrange: arrange, raise: raise,
            requestFocus: requestFocus, verifyFocus: { focus.currentFocusedWindow() == $0.handle }
        )
        switch outcome {
        case .focused(let target):
            focusedTarget = target
        case .focusUnverified:
            feedback = "無法確認輸入焦點已回到目標視窗"
        case .interrupted:
            break
        }
    }

    func completeSwitch(_ id: SwitchID, focusedWindow: WindowID?, at now: UInt64) {
        let completedPlan = model.pendingSwitch?.id == id ? model.pendingSwitch : nil
        model.handle(.completed(id, focusedWindow: focusedWindow), at: now)
        if let completedPlan, focusedWindow == completedPlan.focusTarget,
           model.activeGroupID == completedPlan.groupID {
            focusedWindowOutsideGroup = false
            updateCurrentGroupName()
        }
    }

    private static var now: UInt64 { UInt64(ProcessInfo.processInfo.systemUptime * 1_000) }

    func cancelSwitch(as observation: FocusObservation) {
        model.handle(.focus(observation, origin: .user), at: Self.now)
        stopExecution()
        clearWorkspace()
    }

    private func invalidateWorkspace() {
        cancelSwitch(as: .unresolved)
        tiling.cancelDrag()
        recovery.invalidateCensus()
    }

    private func clearWorkspace() {
        model.handle(.workspaceChanged(WorkspaceSnapshot(activeSpaceID: nil, windows: [:])), at: Self.now)
    }

    private func stopExecution() {
        executor?.cancel()
        if let executingID { focus.cancelExpectedFocus(operationID: executingID.sequence) }
        executor = nil
        executingID = nil
        initiatingFocus = nil
        expectedActivation = nil
    }
}
