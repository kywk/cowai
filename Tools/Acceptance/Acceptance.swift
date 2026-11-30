import AppKit
import ApplicationServices
import Carbon

private let appID = "local.cowwai.WindowManager.Acceptance"
private let companionID = "local.cowwai.WindowManager.Acceptance.Companion"

private func focusLog(_ message: String) {
    log("FOCUS \(Int(uptime() * 1_000))ms \(message)")
}

@main
struct Acceptance {
    @MainActor static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--replay-focus"] {
            do {
                try replayFocusReadback()
                log("PASS focus editor readback")
            } catch {
                log("FAIL focus editor readback \(error)")
                exit(1)
            }
            return
        }
        if args == ["--help"] {
            log("Run cowwai-acceptance from the directory produced by Tools/Acceptance/prepare.sh.")
            log("Use --finder-host to wait for an operator to open the prepared cowwai app in Finder.")
            log("Use --a1-only to run the membership case or --groups-only to run A1–A3.")
            log("Use --a3-only to trace Safari activation and the owned prompt.")
            log("Use --replay-focus to verify editor readback with synthetic data.")
            return
        }
        let options = ["--groups-only": ["A1", "A2", "A3"], "--a1-only": ["A1"], "--a3-only": ["A3"]]
        let flags = Set(args)
        let selected = flags.intersection(options.keys)
        let hostFlags: Set<String> = ["--finder-host", "--terminal-host"]
        guard flags.isSubset(of: Set(options.keys).union(hostFlags)), flags.intersection(hostFlags).count <= 1,
              selected.count <= 1, let executable = Bundle.main.executableURL else {
            log("Usage: cowwai-acceptance [--finder-host | --terminal-host] [--groups-only | --a1-only | --a3-only] | --replay-focus")
            exit(64)
        }
        let cases = selected.first.flatMap { options[$0] } ?? ["A1", "A2", "A3", "A5"]

        let lockPath = FileManager.default.temporaryDirectory.appendingPathComponent("local.cowwai.acceptance.lock").path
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
        let session = Session(build: executable.resolvingSymlinksInPath().deletingLastPathComponent(),
                              wait: wait, finderHost: flags.contains("--finder-host"),
                              terminalHost: flags.contains("--terminal-host"), cases: cases)
        let status = withExtendedLifetime(signals) { session.run() }
        close(lock)
        exit(status)
    }

    private static func replayFocusReadback() throws {
        let initial = "clickB 😀 prior"
        let sibling = "clickA"
        let marker = "keyB"
        let replacement = EditorReadback(marker: marker, previousTarget: initial, previousSibling: sibling,
                                         selection: (initial as NSString).range(of: "prior"))
        let result = "clickB 😀 keyB"
        try require(replacement.matches(target: result, sibling: sibling), "selected text should be replaced in Safari B")
        try require(!replacement.matches(target: initial, sibling: sibling + marker), "typing in Safari A should fail")
        try require(!replacement.matches(target: result, sibling: sibling + marker), "typing in both windows should fail")
        try require(!replacement.matches(target: result, sibling: nil), "unavailable sibling readback should fail")
        try require(!replacement.matches(target: marker, sibling: sibling), "unrelated deletion should fail")

        let caret = NSRange(location: initial.utf16.count, length: 0)
        for selection in [caret, nil] {
            let insertion = EditorReadback(marker: marker, previousTarget: initial, previousSibling: sibling,
                                           selection: selection)
            try require(insertion.matches(target: initial + marker, sibling: sibling), "caret insertion should pass")
        }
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
    private var outcomes: [String: AcceptanceResult] = [:]
    private var workArea = CGRect.zero
    private let shortcuts: CGEventFlags = [.maskControl, .maskAlternate]

    private let cases: [String]
    private let finderHost: Bool
    private let terminalHost: Bool

    init(build: URL, wait: Wait, finderHost: Bool, terminalHost: Bool, cases: [String]) {
        self.cases = cases
        self.finderHost = finderHost
        self.terminalHost = terminalHost
        self.build = build
        self.wait = wait
    }

    func run() -> Int32 {
        var blocker: String?
        do {
            let safariApp = try preflight()
            let cowwai = try launch("cowwai Acceptance.app", id: appID)
            log("cowwai acceptance pid=\(cowwai.processIdentifier)")
            let menu = CowwaiMenu(pid: cowwai.processIdentifier, wait: wait)
            try menu.inspect { items in
                try require(!items.contains { AX.title($0) == "開啟輔助使用權限…" },
                            "The prepared cowwai app needs Accessibility permission")
                try require(!items.contains { AX.title($0) == Side.a.item(0) }, "The isolated cowwai state was not empty")
            }
            log("cowwai status menu accessible (pid \(cowwai.processIdentifier))")
            try openCompanions()
            if cases.contains("A5") && !runCase("A5", { try tiling(menu) }) {
                try require(!wait.interrupted, "Interrupted")
                for side in Side.allCases { try AX.place(companion(side).window.element, companionFrame(side)) }
            }
            try openSafari(safariApp)
            try menu.perform(["實驗性原生桌面識別"])
            pump(0.35)
            try menu.inspect { items in
                try require(items.contains { AX.title($0) == "依原生桌面儲存配置" },
                            "cowwai could not identify the current native desktop for focus-driven switching")
            }
            try establishGroups(menu)
            if !cases.contains("A1") || runCase("A1", { try membership(menu) }) {
                if cases.contains("A2") { _ = runCase("A2") { try switching(menu) } }
                if cases.contains("A3") { _ = runCase("A3") { try activationAndDialog(menu) } }
            } else {
                blocker = "A1 did not finish restoring both groups"
            }
        } catch {
            blocker = String(describing: error)
            log("Setup stopped: \(error)")
        }

        for id in cases where outcomes[id] == nil {
            log("NOT_RUN \(id) \(blocker ?? "setup incomplete")")
        }
        let clean = cleanup()
        if outcomes.values.contains(.failed) || !clean { return AcceptanceResult.failed.rawValue }
        if outcomes.count != cases.count || outcomes.values.contains(.notRun) { return AcceptanceResult.notRun.rawValue }
        return AcceptanceResult.passed.rawValue
    }

    private func clearTestRecovery() throws {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
            .resolvingSymlinksInPath()
            .appendingPathComponent(appID, isDirectory: true)
        try require(directory.resolvingSymlinksInPath().path == directory.path,
                    "The isolated cowwai recovery directory is a symbolic link")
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

        for id in ["local.cowwai.WindowManager", appID, companionID] {
            try require(NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty,
                        "Quit the running \(id) instance before running acceptance")
        }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari")
        guard running.count == 1, let safariApp = running.first, !safariApp.isHidden else {
            throw AcceptanceError("Open Safari on the current desktop before running acceptance")
        }
        for (name, id) in [("cowwai Acceptance.app", appID), ("Companion.app", companionID)] {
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
        if finderHost && id == appID {
            log("Open this prepared copy in Finder within 30 seconds: \(url.path)")
            let app: NSRunningApplication = try wait.until("Finder handoff for \(id)", timeout: 30) {
                let running = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                guard running.count == 1, let app = running.first, !app.isTerminated,
                      self.owned(app, id: id, url: url) else { return nil }
                return app
            }
            launchRequested[id] = url
            launches[id] = .success(app)
            log("Finder handoff pid=\(app.processIdentifier) bundle=\(id) path=\(url.path)")
            return app
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.arguments = arguments
        launchRequested[id] = url
        if terminalHost && id == appID {
            let child = Process()
            child.executableURL = url.appendingPathComponent("Contents/MacOS/cowwai")
            try child.run()
            log("cowwai launched by the trusted terminal")
            let app: NSRunningApplication = try wait.until("terminal-launched cowwai") {
                guard let running = NSRunningApplication(processIdentifier: child.processIdentifier),
                      self.owned(running, id: id, url: url) else { return nil as NSRunningApplication? }
                return running
            }
            launches[id] = .success(app)
            return app
        }
        if id == appID { log("cowwai launch requested through Launch Services") }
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
            let label = "cowwai Acceptance \(token) Companion \(side.rawValue)"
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
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cowwai Acceptance \(UUID().uuidString)")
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
            outcomes[id] = .passed
            log("PASS \(id)")
            return true
        } catch let blocker as CowwaiStatusUnavailable {
            outcomes[id] = .notRun
            log("NOT_RUN \(id) \(blocker)")
            return false
        } catch {
            outcomes[id] = .failed
            log("FAIL \(id) \(error)")
            return false
        }
    }

    private func tiling(_ menu: CowwaiMenu) throws {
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

    private func establishGroups(_ menu: CowwaiMenu) throws {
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

    private func membership(_ menu: CowwaiMenu) throws {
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

    private func switching(_ menu: CowwaiMenu) throws {
        let trace: SafariFocusTrace?
        do {
            trace = try startSafariFocusTrace()
        } catch {
            focusLog("A2 AX window trace unavailable (\(error))")
            trace = nil
        }
        defer { trace?.stop() }
        for side in Side.allCases {
            try menu.checkShortcut(group: side.item(2), slot: side.slot)
        }
        try select(page(.a))
        try wait.check("initial A focus and order") { page(.a).window.isFocused && leads(.a) }
        let windows = Side.allCases.flatMap { [page($0).window, companion($0).window] }
        let origins = try readFrames(windows)
        for side in [Side.b, .a] {
            try require(leads(side.other), "Expected the previous companion in front before clicking Safari \(side.rawValue)")
            focusLog("A2 click Safari \(side.rawValue)")
            try page(side).window.click(page(side).editor)
            try verifySwitch(side, marker: "click\(side.rawValue)", origins: origins)
        }
        // Tracking the status menu can acquire keyboard focus. Check the group after the input sequence.
        for side in [Side.b, .a] {
            let from = page(side.other).window
            try require(from.isFocused && leads(side.other), "Expected the previous Safari foreground before the group shortcut")
            focusLog("A2 post shortcut ⌃⌥\(side.slot) from \(from.label), axAppPID=\(AX.keyboardApplicationPID ?? 0)")
            try Input.key(side.key, flags: shortcuts)
            try verifySwitch(side, marker: "key\(side.rawValue)", origins: origins)
        }
        try groupState(menu, a: 2, b: 2, active: .a)
    }

    private func verifySwitch(_ side: Side, marker: String, origins: [(FixtureWindow, CGRect)]) throws {
        do {
            try wait.check("\(side.name) to raise its companion and focus Safari \(side.rawValue)") {
                leads(side) && page(side).window.isFocused
            }
            focusLog("A2 \(marker) observed Safari \(side.rawValue) focus and Companion \(side.rawValue) ahead")
            try typeOnPage(side, marker)
            try require(framesMatch(origins), "One of the four fixture frames changed across the group switch")
            logFocusState("A2 \(marker) delivered and all four frames preserved")
        } catch {
            logFocusState("A2 \(marker) failed")
            throw error
        }
    }

    private func activationAndDialog(_ menu: CowwaiMenu) throws {
        guard let safari else { throw AcceptanceError("Safari fixtures unavailable") }
        let trace = try startSafariFocusTrace()
        defer { trace.stop() }
        try menu.checkShortcut(group: Side.b.item(2), slot: Side.b.slot)

        for route in ["Dock", "Command-Tab"] {
            try select(page(.a))
            let source = page(.a).window
            let target = companion(.b)
            try wait.check("Safari A in front with group A raised before \(route)") {
                source.isFocused && leads(.a, includingSafari: true)
            }
            do {
                focusLog("A3 \(route) click Companion B from Safari A")
                try target.window.click(target.editor)
                try wait.check("Companion B focused and both B windows raised before \(route)") {
                    target.window.isFocused && leads(.b, includingSafari: true)
                }
            } catch {
                logFocusState("A3 \(route) Companion B setup failed")
                throw error
            }
            logFocusState("A3 \(route) Companion B focused and Safari B raised")
            try groupState(menu, a: 2, b: 2, active: .b)
            let safariIDs = Side.allCases.map { page($0).window.id }
            let topSafari = QuartzWindow.onScreen().first { $0.pid == safari.running.processIdentifier && $0.layer == 0 }
            try require(topSafari.map { safariIDs.contains($0.id) } == true && companion(.b).window.isFocused,
                        "Expected an owned Safari window next and the companion in the foreground")
            trace.reset()
            focusLog("A3 activate Safari via \(route)")
            if route == "Dock" { try AX.perform(kAXPressAction, on: safari.dockItem()) }
            else { try Input.commandTab() }
            try wait.check("Safari activation via \(route)") {
                NSWorkspace.shared.frontmostApplication?.processIdentifier == safari.running.processIdentifier
            }
            pump(0.45)
            let observed = trace.windows.compactMap(sideOfSafariWindow)
            try require(observed.count == trace.windows.count, "\(route) selected a Safari window outside the fixtures")
            let expected = observed.last ?? .b
            logFocusState("A3 \(route) activated Safari, AX window events \(observed.map(\.rawValue)), expected group \(expected.rawValue)")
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
        focusLog("A3 rapid click Safari B")
        try page(.b).window.click(page(.b).editor)
        try wait.check("rapid sequence to reach Safari B", timeout: 0.45) { page(.b).window.isFocused }
        focusLog("A3 rapid click Safari A")
        try page(.a).window.click(page(.a).editor)
        let elapsed = uptime() - start
        try require(elapsed < 0.75, "Rapid B-to-A input took \(elapsed) seconds")
        try wait.check("rapid sequence to finish on Safari A") { page(.a).window.isFocused && leads(.a) }
        try typeOnPage(.a, "rapid")
        pump(0.35)
        try require(page(.a).window.isFocused && leads(.a), "Late switch moved focus or the companion away from A")
        log("Rapid A → B → A finished on Safari A (B-to-A inputs \(Int(elapsed * 1000)) ms apart)")

        let target = page(.a)
        try require(target.window.isFocused && AX.keyboardApplicationPID == target.window.pid,
                    "Safari A must own keyboard focus before opening its test dialog")
        focusLog("A3 press Safari A's owned test dialog button")
        try AX.perform(kAXPressAction, on: target.dialogButton)
        let dialog: (root: AXUIElement, input: AXUIElement)
        do {
            dialog = try wait.until("Safari A's local test dialog") { safari.dialog(in: target) }
        } catch {
            logFocusState("A3 dialog wait failed")
            let focused = AX.focusedWindow(safari.app)
            let subrole = focused.flatMap { AX.get($0, kAXSubroleAttribute, as: String.self) }
            let field = AX.focusedElement(safari.app)
            let path = safari.dialogFocusPath(from: field).map(AX.role)
            focusLog("A3 dialog scan focused subrole=\(subrole ?? "unavailable"), Safari A sheets=\(AX.sheets(target.window.element).count), "
                + "focusPath=\(path), triggerFocused=\(AX.equals(field, target.dialogButton))")
            throw error
        }
        let isDialogFocused = {
            AX.keyboardApplicationPID == target.window.pid
                && safari.dialog(in: target).map { CFEqual($0.root, dialog.root) } == true
                && AX.equals(AX.focusedElement(safari.app), dialog.input)
        }
        try wait.check("focus in Safari's test dialog input", isDialogFocused)
        logPromptAX(safari, root: dialog.root, input: dialog.input)
        try require(isDialogFocused(), "Safari A's dialog lost focus before the shortcut")
        focusLog("A3 post shortcut ⌃⌥\(Side.b.slot) with Safari A's dialog open")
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

    private func logPromptAX(_ safari: SafariFixtures, root: AXUIElement, input: AXUIElement) {
        func describe(_ element: AXUIElement?) -> String {
            guard let element else { return "unavailable" }
            let subrole: String = AX.get(element, kAXSubroleAttribute) ?? "unavailable"
            let modal = AX.get(element, kAXModalAttribute, as: Bool.self).map(String.init) ?? "unavailable"
            return "\(AX.role(element))/\(subrole)/modal=\(modal)"
        }
        let window = AX.focusedWindow(safari.app)
        let sheets = window.flatMap { AX.get($0, "AXSheets", as: [AXUIElement].self) }
        let sheetChildren = window.map { AX.children($0).filter { AX.role($0) == kAXSheetRole }.count }
        let topLevel = AX.element(input, kAXTopLevelUIElementAttribute)
        let path = safari.dialogFocusPath(from: input).map { describe($0) }
        focusLog("A3 prompt AX window=\(describe(window)), AXSheets=\(sheets.map { String($0.count) } ?? "unavailable"), "
            + "childSheets=\(sheetChildren.map(String.init) ?? "unavailable"), root=\(describe(root)), "
            + "rootIsWindow=\(AX.equals(window, root)), inputTopLevel=\(describe(topLevel)), focusPath=\(path)")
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
            AX.keyboardApplicationPID == window.pid && window.isFocused
                && AX.equals(AX.focusedElement(window.app), field) && !AX.hasDialog(window.element)
        }
        try wait.check("system keyboard focus in \(window.label)'s editor", timeout: 2, focused)
        guard let before = AX.value(field), let siblingBefore = AX.value(other),
              !before.contains(marker), !siblingBefore.contains(marker) else {
            throw AcceptanceError("Could not capture the two editor values before typing \(marker)")
        }
        let selection = AX.selectedTextRange(field)
        let readback = EditorReadback(marker: marker, previousTarget: before, previousSibling: siblingBefore, selection: selection)
        try require(focused(), "Focus left the controlled editor before typing")
        let modifiers = CGEventSource.flagsState(.combinedSessionState)
            .intersection([.maskControl, .maskAlternate, .maskCommand, .maskShift])
        try Input.text(marker)
        focusLog("posted \(marker) to focused \(window.label) editor, targetUTF16=\(before.utf16.count), "
            + "siblingUTF16=\(siblingBefore.utf16.count), selection=\(selection.map(NSStringFromRange) ?? "unavailable"), "
            + "modifiers=0x\(String(modifiers.rawValue, radix: 16))")
        defer {
            let target = AX.value(field)
            let sibling = AX.value(other)
            let targetLength = target.map { String($0.utf16.count) } ?? "unavailable"
            let siblingLength = sibling.map { String($0.utf16.count) } ?? "unavailable"
            focusLog("read \(marker) after posting, targetUTF16=\(targetLength), targetMarker=\(target?.contains(marker) == true), "
                + "siblingUTF16=\(siblingLength), siblingMarker=\(sibling?.contains(marker) == true), "
                + "siblingUnchanged=\(sibling == siblingBefore), targetEditorFocused=\(focused())")
        }
        try wait.check("typed marker \(marker) in \(window.label), other editor unchanged") {
            focused() && readback.matches(target: AX.value(field), sibling: AX.value(other))
        }
    }

    private func focusedAction(_ menu: CowwaiMenu, _ path: [String], on window: FixtureWindow) throws {
        try require(window.isFocused && !AX.hasDialog(window.element), "Focus is outside \(window.label) before cowwai action")
        try menu.perform(path)
    }

    private func groupState(_ menu: CowwaiMenu, a: Int, b: Int, active: Side? = nil) throws {
        try menu.inspect { items in
            for (side, count) in [(Side.a, a), (Side.b, b)] {
                guard let item = items.first(where: { AX.title($0) == side.item(count) }) else {
                    let observed = items.map(AX.title).filter { $0.hasPrefix("Acceptance ") }
                    throw AcceptanceError("Expected \(side.item(count)). cowwai displayed \(observed)")
                }
                if let active {
                    let mark: String = AX.get(item, kAXMenuItemMarkCharAttribute) ?? ""
                    try require((!mark.isEmpty) == (active == side), "Expected group \(active.rawValue) selected in cowwai")
                }
            }
        }
    }

    private func page(_ side: Side) -> SafariPage { pages[side]! }
    private func companion(_ side: Side) -> CompanionWindow { companions[side]! }

    private func sideOfSafariWindow(_ window: AXUIElement) -> Side? {
        Side.allCases.first { CFEqual(page($0).window.element, window) }
    }

    private func startSafariFocusTrace() throws -> SafariFocusTrace {
        guard let safari else { throw AcceptanceError("Safari fixtures unavailable") }
        let trace = SafariFocusTrace(pid: safari.running.processIdentifier) { [weak self] window in
            focusLog("AXFocusedWindowChanged Safari \(self?.sideOfSafariWindow(window)?.rawValue ?? "outside fixtures")")
        }
        try trace.start()
        return trace
    }

    private func logFocusState(_ step: String) {
        let fixtures = Side.allCases.flatMap { [(page($0).window, page($0).editor), (companion($0).window, companion($0).editor)] }
        let order = QuartzWindow.onScreen().compactMap { entry in fixtures.first { $0.0.id == entry.id }?.0.label }
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let app = fixtures.first { $0.0.pid == pid }?.0.app
        let window = app.flatMap(AX.focusedWindow)
        let editor = app.flatMap(AX.focusedElement)
        let windowLabel = fixtures.first { AX.equals(window, $0.0.element) }?.0.label ?? "outside fixtures"
        let editorLabel = fixtures.first { AX.equals(editor, $0.1) }?.0.label ?? "outside fixture editors"
        let axPID = AX.keyboardApplicationPID
        focusLog("\(step), foregroundPID=\(pid ?? 0), axAppPID=\(axPID ?? 0), axWindow=\(windowLabel), "
            + "axEditor=\(editorLabel), frontToBack=\(order)")
    }

    private func leads(_ side: Side, includingSafari: Bool = false) -> Bool {
        let ids = QuartzWindow.onScreen().map(\.id)
        func isAhead(_ front: FixtureWindow, of back: FixtureWindow) -> Bool {
            guard let first = ids.firstIndex(of: front.id), let second = ids.firstIndex(of: back.id) else { return false }
            return first < second
        }
        return isAhead(companion(side).window, of: companion(side.other).window)
            && (!includingSafari || isAhead(page(side).window, of: page(side.other).window))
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
