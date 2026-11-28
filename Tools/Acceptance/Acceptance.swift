import AppKit
import ApplicationServices
import Carbon

private let appID = "local.kawai.WindowManager.Acceptance"
private let companionID = "local.kawai.WindowManager.Acceptance.Companion"

@main
struct Acceptance {
    @MainActor static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--help"] {
            log("Run kawai-acceptance from the directory produced by Tools/Acceptance/prepare.sh.")
            return
        }
        guard Set(args).isSubset(of: ["--terminal-host", "--groups-only"]), let executable = Bundle.main.executableURL else {
            log("Usage: kawai-acceptance [--terminal-host] [--groups-only]")
            exit(64)
        }

        let lockPath = FileManager.default.temporaryDirectory.appendingPathComponent("local.kawai.acceptance.lock").path
        let lock = open(lockPath, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            log("NOT_RUN another acceptance run holds the isolation lock, or the lock is unavailable")
            exit(2)
        }

        let wait = Wait()
        let signals = [SIGINT, SIGTERM].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { wait.interrupted = true }
            source.resume()
            return source
        }
        let session = Session(build: executable.resolvingSymlinksInPath().deletingLastPathComponent(), wait: wait, terminalHost: args.contains("--terminal-host"), groupsOnly: args.contains("--groups-only"))
        let status = withExtendedLifetime(signals) { session.run() }
        close(lock)
        exit(status)
    }
}

private enum Side: String, CaseIterable {
    case a = "A"
    case b = "B"

    var other: Side { self == .a ? .b : .a }
    var name: String { "Acceptance \(rawValue)" }
    var slot: Int { self == .a ? 1 : 2 }
    var key: Int { self == .a ? kVK_ANSI_1 : kVK_ANSI_2 }

    func item(_ count: Int) -> String { "\(name) (\(count))" }
}

private struct CompanionWindow {
    let window: FixtureWindow
    let editor: AXUIElement
}

@MainActor
private final class Session {
    private let build: URL
    private let wait: Wait
    private let token = String(UUID().uuidString.prefix(8))
    private let originalApp = NSWorkspace.shared.frontmostApplication
    private let originalPointer = CGEvent(source: nil)?.location
    private var temporaryDocuments: URL?
    private var resetDefaults = false
    private var launchRequested: [String: URL] = [:]
    private var launches: [String: Result<NSRunningApplication, Error>] = [:]
    private var safari: SafariFixtures?
    private var pages: [Side: SafariPage] = [:]
    private var companions: [Side: CompanionWindow] = [:]
    private var outcomes: [String: Bool] = [:]
    private var workArea = CGRect.zero
    private let shortcuts: CGEventFlags = [.maskControl, .maskAlternate]

    private let groupsOnly: Bool
    private let terminalHost: Bool

    init(build: URL, wait: Wait, terminalHost: Bool, groupsOnly: Bool) {
        self.groupsOnly = groupsOnly
        self.terminalHost = terminalHost
        self.build = build
        self.wait = wait
    }

    func run() -> Int32 {
        var blocker: String?
        do {
            let safariApp = try preflight()
            let kawai = try launch("Kawai Acceptance.app", id: appID)
            let menu = KawaiMenu(pid: kawai.processIdentifier, wait: wait)
            try menu.inspect { items in
                try require(!items.contains { AX.title($0) == "開啟輔助使用權限…" },
                            "The prepared Kawai app needs Accessibility permission")
                try require(!items.contains { AX.title($0) == Side.a.item(0) }, "The isolated Kawai state was not empty")
            }
            try openCompanions()
            if !groupsOnly && !runCase("A5", { try tiling(menu) }) {
                try require(!wait.interrupted, "Interrupted")
                for side in Side.allCases { try AX.place(companion(side).window.element, companionFrame(side)) }
            }
            try openSafari(safariApp)
            try menu.perform(["實驗性原生桌面識別"])
            pump(0.35)
            try menu.inspect { items in
                try require(items.contains { AX.title($0) == "依原生桌面儲存配置" },
                            "Kawai could not identify the current native desktop for focus-driven switching")
            }
            try establishGroups(menu)
            _ = runCase("A2") { try switching(menu) }
            _ = runCase("A3") { try activationAndDialog(menu) }
            _ = runCase("A1") { try membership(menu) }
        } catch {
            blocker = String(describing: error)
            log("Setup stopped: \(error)")
        }

        for id in (groupsOnly ? ["A1", "A2", "A3"] : ["A1", "A2", "A3", "A5"]) where outcomes[id] == nil {
            log("NOT_RUN \(id) \(blocker ?? "setup incomplete")")
        }
        let clean = cleanup()
        if outcomes.values.contains(false) || !clean { return 1 }
        return outcomes.count == (groupsOnly ? 3 : 4) ? 0 : 2
    }

    private func clearTestRecovery() throws {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
            .resolvingSymlinksInPath()
            .appendingPathComponent(appID, isDirectory: true)
        try require(directory.resolvingSymlinksInPath().path == directory.path,
                    "The isolated Kawai recovery directory is a symbolic link")
        let file = directory.appendingPathComponent("recovery.json")
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }

    private func preflight() throws -> NSRunningApplication {
        let trusted = AXIsProcessTrusted()
        let canPost = CGPreflightPostEventAccess()
        let screens = NSScreen.screens
        log("macOS \(ProcessInfo.processInfo.operatingSystemVersionString) run=\(token) displays=\(screens.count) "
            + "separateSpaces=\(NSScreen.screensHaveSeparateSpaces) AX=\(trusted) postEvents=\(canPost)")
        try require(trusted && canPost, "Run in an Accessibility-trusted terminal with event posting access")
        let login = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard let primary = screens.first, let originalApp, originalApp.bundleIdentifier != "com.apple.loginwindow",
              login?[kCGSessionOnConsoleKey as String] as? Bool == true else {
            throw AcceptanceError("An unlocked graphical desktop is required")
        }
        _ = AXUIElementSetMessagingTimeout(AX.system, 0.25)
        let visible = primary.visibleFrame
        workArea = CGRect(x: visible.minX, y: primary.frame.maxY - visible.maxY,
                          width: visible.width, height: visible.height)
        log("Primary work area \(workArea)")

        for id in ["local.kawai.WindowManager", appID, companionID] {
            try require(NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty,
                        "Quit the running \(id) instance before running acceptance")
        }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari")
        guard running.count == 1, let safariApp = running.first, !safariApp.isHidden else {
            throw AcceptanceError("Open Safari on the current desktop before running acceptance")
        }
        for (name, id) in [("Kawai Acceptance.app", appID), ("Companion.app", companionID)] {
            try require(Bundle(url: build.appendingPathComponent(name))?.bundleIdentifier == id,
                        "Expected prepared bundle \(name) beside the driver")
        }
        if let focused = AX.focusedWindow(AX.app(originalApp.processIdentifier)) {
            try require(!AX.hasDialog(focused) && AX.get(focused, "AXFullScreen", as: Bool.self) != true,
                        "Start acceptance on a regular desktop without a foreground dialog")
        }

        try clearTestRecovery()
        UserDefaults.standard.removePersistentDomain(forName: appID)
        resetDefaults = true
        return safariApp
    }

    private func launch(_ name: String, id: String, arguments: [String] = []) throws -> NSRunningApplication {
        let url = build.appendingPathComponent(name)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.arguments = arguments
        launchRequested[id] = url
        if terminalHost && id == appID {
            let child = Process()
            child.executableURL = url.appendingPathComponent("Contents/MacOS/Kawai")
            try child.run()
            log("Kawai launched by the trusted terminal")
            let app: NSRunningApplication = try wait.until("terminal-launched Kawai") {
                guard let running = NSRunningApplication(processIdentifier: child.processIdentifier),
                      self.owned(running, id: id, url: url) else { return nil as NSRunningApplication? }
                return running
            }
            launches[id] = .success(app)
            return app
        }
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] app, error in
            DispatchQueue.main.async {
                if let app { self?.launches[id] = .success(app) }
                else { self?.launches[id] = .failure(error ?? AcceptanceError("Launch Services did not return an app")) }
            }
        }
        let result = try wait.until("launch of \(name)", timeout: 8) { launches[id] }
        let app = try result.get()
        try require(owned(app, id: id, url: url), "Launch Services did not launch the prepared \(name)")
        return app
    }

    private func openCompanions() throws {
        let running = try launch("Companion.app", id: companionID, arguments: ["--acceptance-token", token])
        let pid = running.processIdentifier
        let ax = AX.app(pid)
        let elements = try wait.until("two standard companion windows") {
            guard let windows = AX.windows(ax), windows.count == 2, windows.allSatisfy(AX.standard) else {
                return nil as [AXUIElement]?
            }
            return windows
        }
        for side in Side.allCases {
            let label = "Kawai Acceptance \(token) Companion \(side.rawValue)"
            guard let element = elements.first(where: { AX.title($0) == label }),
                  let editor = AX.first(element, where: { AX.role($0) == kAXTextFieldRole }) else {
                throw AcceptanceError("Could not identify the two disposable companion windows")
            }
            try AX.place(element, companionFrame(side))
            let window = try wait.until("on-screen window ID for Companion \(side.rawValue)") {
                FixtureWindow.identify(element, pid: pid, label: "Companion \(side.rawValue)")
            }
            companions[side] = CompanionWindow(window: window, editor: editor)
            log("Fixture \(window.label) pid=\(pid) window=\(window.id) frame=\(String(describing: window.frame))")
        }
    }

    private func openSafari(_ running: NSRunningApplication) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Kawai Acceptance \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        temporaryDocuments = directory
        let fixtures = try SafariFixtures(running: running, directory: directory, token: token, wait: wait)
        safari = fixtures
        for side in Side.allCases {
            let frame = relative(x: side == .a ? 0.025 : 0.13, y: side == .a ? 0.06 : 0.20, w: 0.51, h: 0.72)
            let page = try fixtures.open(side.rawValue, frame: frame)
            pages[side] = page
            log("Fixture \(page.window.label) pid=\(page.window.pid) window=\(page.window.id) "
                + "frame=\(String(describing: page.window.frame))")
        }
        try require(page(.a).window.pid == page(.b).window.pid && page(.a).window.id != page(.b).window.id,
                    "Expected two distinct Safari windows in the same process")
        for side in Side.allCases {
            guard let browserFrame = page(side).window.frame, let peer = companion(side).window.frame else {
                throw AcceptanceError("Could not read the initial fixture layout")
            }
            try require(workArea.insetBy(dx: -1, dy: -1).contains(browserFrame) && !browserFrame.intersects(peer),
                        "The display is too small for Safari and its companion to fit side by side")
        }
    }

    private func relative(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) -> CGRect {
        CGRect(x: (workArea.minX + x * workArea.width).rounded(), y: (workArea.minY + y * workArea.height).rounded(),
               width: (w * workArea.width).rounded(), height: (h * workArea.height).rounded())
    }

    private func companionFrame(_ side: Side) -> CGRect {
        relative(x: side == .a ? 0.68 : 0.72, y: side == .a ? 0.10 : 0.29, w: 0.26, h: 0.45)
    }

    private func runCase(_ id: String, _ run: () throws -> Void) -> Bool {
        log("RUN \(id)")
        do {
            try require(!wait.interrupted, "Interrupted")
            try run()
            outcomes[id] = true
            log("PASS \(id)")
            return true
        } catch {
            outcomes[id] = false
            log("FAIL \(id) \(error)")
            return false
        }
    }

    private func tiling(_ menu: KawaiMenu) throws {
        let originals = try readFrames(Side.allCases.map { companion($0).window })
        let middle = workArea.midX.rounded()
        let left = CGRect(x: workArea.minX, y: workArea.minY, width: middle - workArea.minX, height: workArea.height)
        let right = CGRect(x: middle, y: workArea.minY, width: workArea.maxX - middle, height: workArea.height)

        for (side, key, target) in [(Side.a, kVK_LeftArrow, left), (Side.b, kVK_RightArrow, right)] {
            let fixture = companion(side)
            try select(fixture)
            try Input.key(key, flags: [.maskControl, .maskAlternate])
            try wait.check("\(fixture.window.label) half-screen frame \(target)") { fixture.window.frame?.near(target) == true }
            log("\(fixture.window.label) half-screen frame \(String(describing: fixture.window.frame))")
        }
        try require(framesMatch([(companion(.a).window, left), (companion(.b).window, right)]),
                    "Both tiled windows must share the work-area midpoint")
        for (side, (_, original)) in zip(Side.allCases, originals) {
            let fixture = companion(side)
            try select(fixture)
            try type("tile\(side.rawValue)", in: fixture.window, field: fixture.editor, other: companion(side.other).editor)
            try Input.key(kVK_ANSI_R, flags: [.maskControl, .maskAlternate])
            try wait.check("\(fixture.window.label) restored frame \(original)") { fixture.window.frame?.near(original) == true }
        }
        try require(framesMatch(originals), "Both restored frames must match their original positions and sizes")
        log("Both halves accepted typing and returned to their original frames")
    }

    private func establishGroups(_ menu: KawaiMenu) throws {
        for side in Side.allCases { try menu.create(side.name) }
        try groupState(menu, a: 0, b: 0)
        for side in Side.allCases {
            try select(companion(side))
            try focusedAction(menu, [side.item(0), "將目前視窗加入此群組"], on: companion(side).window)
            try select(page(side))
            try focusedAction(menu, [side.item(1), "將目前視窗加入此群組"], on: page(side).window)
        }
        try groupState(menu, a: 2, b: 2)
    }

    private func membership(_ menu: KawaiMenu) throws {
        try select(page(.b))
        let target = page(.b).window
        log("A1 removal target \(target.label) pid=\(target.pid) window=\(target.id)")
        try focusedAction(menu, ["將目前視窗移出群組"], on: target)
        try groupState(menu, a: 2, b: 1)
        log("A1 reopened menu showed A (2), B (1)")
        try select(page(.a))
        try focusedAction(menu, [Side.a.item(2), "切換至此群組"], on: page(.a).window)
        try wait.check("group A Safari focus and companion order") { page(.a).window.isFocused && leads(.a) }
        try groupState(menu, a: 2, b: 1, active: .a)

        try select(page(.b))
        try typeOnPage(.b, "unassigned")
        try groupState(menu, a: 2, b: 1, active: .a)
        try require(leads(.a), "Selecting the removed Safari window raised the other companion")
        try focusedAction(menu, [Side.b.item(1), "將目前視窗加入此群組"], on: page(.b).window)
        try groupState(menu, a: 2, b: 2, active: .a)
        try select(page(.a))
        try wait.check("initial A focus and order") { page(.a).window.isFocused && leads(.a) }
        log("Groups A and B each have one Safari window and one companion. Removed Safari B accepted typing while A stayed selected")
    }

    private func switching(_ menu: KawaiMenu) throws {
        try select(page(.a))
        try wait.check("initial A focus and order") { page(.a).window.isFocused && leads(.a) }
        let windows = Side.allCases.flatMap { [page($0).window, companion($0).window] }
        let origins = try readFrames(windows)
        for side in [Side.b, .a] {
            try require(leads(side.other), "Expected the previous companion in front before clicking Safari \(side.rawValue)")
            try page(side).window.click(page(side).editor)
            try verifySwitch(side, marker: "click\(side.rawValue)", origins: origins, menu: menu)
        }
        for side in [Side.b, .a] {
            try menu.checkShortcut(group: side.item(2), slot: side.slot)
            let from = page(side.other).window
            try require(from.isFocused && leads(side.other), "Expected the previous Safari foreground before the group shortcut")
            try Input.key(side.key, flags: shortcuts)
            try verifySwitch(side, marker: "key\(side.rawValue)", origins: origins, menu: menu)
        }
    }

    private func verifySwitch(_ side: Side, marker: String, origins: [(FixtureWindow, CGRect)], menu: KawaiMenu) throws {
        try wait.check("\(side.name) to raise its companion and focus Safari \(side.rawValue)") {
            leads(side) && page(side).window.isFocused
        }
        try typeOnPage(side, marker)
        try require(framesMatch(origins), "One of the four fixture frames changed across the group switch")
        try groupState(menu, a: 2, b: 2, active: side)
        let order = QuartzWindow.onScreen().map(\.id).filter { [companion(.a).window.id, companion(.b).window.id].contains($0) }
        log("\(marker) reached Safari \(side.rawValue). Companion order front to back \(order). All frames preserved")
    }

    private func activationAndDialog(_ menu: KawaiMenu) throws {
        guard let safari else { throw AcceptanceError("Safari fixtures unavailable") }
        let trace = SafariFocusTrace(pid: safari.running.processIdentifier)
        try trace.start()
        defer { trace.stop() }

        for route in ["Dock", "Command-Tab"] {
            try select(page(.a))
            try select(companion(.b))
            try wait.check("group B companion foreground before \(route)") { companion(.b).window.isFocused && leads(.b) }
            try groupState(menu, a: 2, b: 2, active: .b)
            let safariIDs = Side.allCases.map { page($0).window.id }
            let topSafari = QuartzWindow.onScreen().first { $0.pid == safari.running.processIdentifier && $0.layer == 0 }
            try require(topSafari.map { safariIDs.contains($0.id) } == true && companion(.b).window.isFocused,
                        "Expected an owned Safari window next and the companion in the foreground")
            trace.reset()
            if route == "Dock" { try AX.perform(kAXPressAction, on: safari.dockItem()) }
            else { try Input.commandTab() }
            try wait.check("Safari activation via \(route)") {
                NSWorkspace.shared.frontmostApplication?.processIdentifier == safari.running.processIdentifier
            }
            pump(0.45)
            let observed = trace.windows.compactMap(sideOfSafariWindow)
            try require(observed.count == trace.windows.count, "\(route) selected a Safari window outside the fixtures")
            let expected = observed.last ?? .b
            log("\(route) activated Safari. AX window events \(observed.map(\.rawValue)). Expected group \(expected.rawValue)")
            if let focused = AX.focusedWindow(safari.app) {
                guard let side = sideOfSafariWindow(focused) else { throw AcceptanceError("\(route) focused an unowned window") }
                try require(observed.last == nil || observed.last == side, "\(route) did not retain the observed window selection")
                try typeOnPage(side, route == "Dock" ? "dock" : "switcher")
            } else {
                try require(observed.isEmpty, "\(route) lost the observed Safari window")
            }
            try groupState(menu, a: 2, b: 2, active: expected)
            try require(leads(expected), "Wrong companion order after \(route)")
        }

        // The previous app-only activation may have left Safari A focused while group B stayed selected.
        try select(page(.b))
        try select(page(.a))
        try wait.check("group A companion order before the rapid sequence") { leads(.a) }
        try groupState(menu, a: 2, b: 2, active: .a)
        let start = uptime()
        try page(.b).window.click(page(.b).editor)
        try wait.check("rapid sequence to reach Safari B", timeout: 0.45) { page(.b).window.isFocused }
        try page(.a).window.click(page(.a).editor)
        let elapsed = uptime() - start
        try require(elapsed < 0.75, "Rapid B-to-A input took \(elapsed) seconds")
        try wait.check("rapid sequence to finish on Safari A") { page(.a).window.isFocused && leads(.a) }
        try typeOnPage(.a, "rapid")
        pump(0.35)
        try require(page(.a).window.isFocused && leads(.a), "Late switch moved focus or the companion away from A")
        try groupState(menu, a: 2, b: 2, active: .a)
        log("Rapid A → B → A finished on Safari A (B-to-A inputs \(Int(elapsed * 1000)) ms apart)")

        try menu.checkShortcut(group: Side.b.item(2), slot: Side.b.slot)
        let target = page(.a)
        try target.window.click(target.dialogButton)
        let dialog = try wait.until("Safari A's local test dialog") { safari.dialog(in: target) }
        let isDialogFocused = {
            safari.dialog(in: target).map { CFEqual($0.root, dialog.root) } == true
                && AX.equals(AX.focusedElement(safari.app), dialog.input)
        }
        try wait.check("focus in Safari's test dialog input", isDialogFocused)
        try Input.key(Side.b.key, flags: shortcuts)
        pump(0.3)
        try require(isDialogFocused(), "Group B shortcut interrupted the Safari A dialog")
        try Input.text("dialogreply")
        try wait.check("typed Safari dialog response") { isDialogFocused() && AX.value(dialog.input) == "dialogreply" }
        try Input.key(kVK_Return)
        try wait.check("local page readback from the modal dialog") {
            target.window.isFocused && AX.value(target.dialogResult) == "dialogreply"
        }
        try typeOnPage(.a, "afterdialog")
        try groupState(menu, a: 2, b: 2, active: .a)
        log("Safari A dialog accepted input across the B shortcut and returned focus to Safari A's page")
    }

    private func select(_ fixture: CompanionWindow) throws {
        try AX.perform(kAXRaiseAction, on: fixture.window.element)
        pump(0.07)
        try fixture.window.click(fixture.editor)
        try wait.check("focus in \(fixture.window.label)") { fixture.window.isFocused }
    }

    private func select(_ fixture: SafariPage) throws {
        try fixture.window.click(fixture.editor)
        try wait.check("focus in \(fixture.window.label)") { fixture.window.isFocused }
    }

    private func typeOnPage(_ side: Side, _ marker: String) throws {
        let fixture = page(side)
        try type(marker, in: fixture.window, field: fixture.editor, other: page(side.other).editor)
    }

    private func type(_ marker: String, in window: FixtureWindow, field: AXUIElement, other: AXUIElement) throws {
        func focused() -> Bool {
            window.isFocused && AX.equals(AX.focusedElement(window.app), field) && !AX.hasDialog(window.element)
        }
        try wait.check("keyboard focus in \(window.label)'s editor", timeout: 2, focused)
        guard let before = AX.value(field), let siblingBefore = AX.value(other), !before.contains(marker) else {
            throw AcceptanceError("Could not capture the two editor values before typing \(marker)")
        }
        try require(focused(), "Focus left the controlled editor before typing")
        try Input.text(marker)
        try wait.check("typed marker \(marker) in \(window.label), other editor unchanged") {
            guard focused(), var after = AX.value(field), let range = after.range(of: marker) else { return false }
            after.removeSubrange(range)
            return after == before && AX.value(other) == siblingBefore
        }
    }

    private func focusedAction(_ menu: KawaiMenu, _ path: [String], on window: FixtureWindow) throws {
        try require(window.isFocused && !AX.hasDialog(window.element), "Focus is outside \(window.label) before Kawai action")
        try menu.perform(path)
    }

    private func groupState(_ menu: KawaiMenu, a: Int, b: Int, active: Side? = nil) throws {
        try menu.inspect { items in
            for (side, count) in [(Side.a, a), (Side.b, b)] {
                guard let item = items.first(where: { AX.title($0) == side.item(count) }) else {
                    let observed = items.map(AX.title).filter { $0.hasPrefix("Acceptance ") }
                    throw AcceptanceError("Expected \(side.item(count)). Kawai displayed \(observed)")
                }
                if let active {
                    let mark: String = AX.get(item, kAXMenuItemMarkCharAttribute) ?? ""
                    try require((!mark.isEmpty) == (active == side), "Expected group \(active.rawValue) selected in Kawai")
                }
            }
        }
    }

    private func page(_ side: Side) -> SafariPage { pages[side]! }
    private func companion(_ side: Side) -> CompanionWindow { companions[side]! }

    private func sideOfSafariWindow(_ window: AXUIElement) -> Side? {
        Side.allCases.first { CFEqual(page($0).window.element, window) }
    }

    private func leads(_ side: Side) -> Bool {
        let ids = QuartzWindow.onScreen().map(\.id)
        guard let first = ids.firstIndex(of: companion(side).window.id),
              let second = ids.firstIndex(of: companion(side.other).window.id) else { return false }
        return first < second
    }

    private func readFrames(_ windows: [FixtureWindow]) throws -> [(FixtureWindow, CGRect)] {
        try windows.map { window in
            guard let frame = window.frame else { throw AcceptanceError("Could not read frame for \(window.label)") }
            return (window, frame)
        }
    }

    private func framesMatch(_ readings: [(FixtureWindow, CGRect)]) -> Bool {
        readings.allSatisfy { $0.0.frame?.near($0.1) == true }
    }

    private func owned(_ app: NSRunningApplication, id: String, url: URL) -> Bool {
        app.bundleIdentifier == id && app.bundleURL?.resolvingSymlinksInPath() == url.resolvingSymlinksInPath()
    }

    private func cleanup() -> Bool {
        let front = NSWorkspace.shared.frontmostApplication
        let restore = front?.bundleIdentifier.map { launchRequested[$0] != nil || $0 == "com.apple.Safari" } ?? false
        var errors: [String] = []

        func stop(_ id: String) {
            guard let url = launchRequested[id] else { return }
            if launches[id] == nil {
                do {
                    try wait.check("Launch Services reply for \(id)", timeout: 2, cleanup: true) { launches[id] != nil }
                } catch { errors.append(String(describing: error)) }
            }
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { owned($0, id: id, url: url) }
            for app in apps {
                _ = app.terminate()
                do {
                    if (try? wait.check("\(id) to quit", timeout: 2, cleanup: true, { app.isTerminated })) == nil {
                        _ = app.forceTerminate()
                        try wait.check("\(id) to stop", timeout: 2, cleanup: true) { app.isTerminated }
                    }
                } catch { errors.append(String(describing: error)) }
            }
        }

        stop(appID)
        if let safari { errors += safari.cleanup(dialogPage: pages[.a]) }
        stop(companionID)
        if resetDefaults {
            do { try clearTestRecovery() } catch { errors.append("Could not clear test recovery file: \(error)") }
            let defaults = UserDefaults.standard
            defaults.removePersistentDomain(forName: appID)
            if defaults.persistentDomain(forName: appID)?.isEmpty == false {
                errors.append("Could not clear \(appID) preferences")
            }
        }
        if let temporaryDocuments {
            do { try FileManager.default.removeItem(at: temporaryDocuments) }
            catch { errors.append("Could not remove the temporary documents at \(temporaryDocuments.path): \(error)") }
        }
        if restore && !launchRequested.isEmpty {
            if let originalApp, !originalApp.isTerminated, !originalApp.isHidden {
                if #available(macOS 14, *) { _ = originalApp.activate() }
                else { _ = originalApp.activate(options: [.activateIgnoringOtherApps]) }
            }
            if let originalPointer { CGWarpMouseCursorPosition(originalPointer) }
        }
        if errors.isEmpty { log("PASS cleanup") }
        else { errors.forEach { log("FAIL cleanup \($0)") } }
        return errors.isEmpty
    }
}
