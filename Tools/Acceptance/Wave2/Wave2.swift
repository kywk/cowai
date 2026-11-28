import AppKit
import ApplicationServices

private let waveID = "local.kawai.WindowManager.Acceptance.Wave2"
private let companionID = waveID + ".Companion"

enum Wave2Case: String {
    case a4, a5
    case a4Layouts = "a4-layouts"
    case a5DragAway = "a5-drag-away"
    var label: String { rawValue.uppercased() }
}

@main
struct Wave2 {
    @MainActor static func main() {
        let usage = "Usage after the GUI lease: kawai-wave2 --gui-lease a4|a4-layouts|a5|a5-drag-away"
        let args = CommandLine.arguments.dropFirst()
        if Array(args) == ["--help"] { log(usage); return }
        guard args.count == 2, args.first == "--gui-lease", let name = args.last,
              let test = Wave2Case(rawValue: name), let executable = Bundle.main.executableURL else {
            log(usage)
            exit(64)
        }

        let lockPath = FileManager.default.temporaryDirectory.appendingPathComponent("local.kawai.acceptance.lock").path
        let lock = open(lockPath, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard lock >= 0 else { log("NOT_RUN \(test.label) isolation lock unavailable"); exit(2) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            close(lock)
            log("NOT_RUN \(test.label) another acceptance run holds the isolation lock")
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
        let build = executable.resolvingSymlinksInPath().deletingLastPathComponent()
        let session = Wave2Session(build: build, wait: wait)
        let status = withExtendedLifetime(signals) { session.run(test) }
        close(lock)
        exit(status)
    }
}

struct Pane {
    let window: FixtureWindow
    let editor: AXUIElement
}

@MainActor
final class Wave2Session {
    let wait: Wait
    private(set) var workArea = CGRect.zero
    private(set) var screen = CGRect.zero
    private(set) var kawaiPID: pid_t = 0

    private let build: URL
    private let token = String(UUID().uuidString.prefix(8))
    private var safariDirectory: URL?
    private var safari: SafariFixtures?
    private var owned: [Process] = []
    private var resetIsolation = false

    init(build: URL, wait: Wait) {
        self.build = build
        self.wait = wait
    }

    func run(_ test: Wave2Case) -> Int32 {
        let status: Int32
        do {
            try preflight()
            switch test {
            case .a4, .a4Layouts:
                let desktops = try NativeDesktops(wait: wait)
                let menu = try startKawai(needDrag: false)
                status = exerciseDesktops(desktops, menu: menu, checkReorder: test == .a4) ? 0 : 1
            case .a5:
                let menu = try startKawai(needDrag: true)
                let browsers = try openSafari()
                let companions = try openCompanions("drag", frames: [relative(0.68, 0.12, 0.28, 0.46),
                                                                       relative(0.70, 0.37, 0.28, 0.46)])
                status = exerciseDrags(browsers, companions: companions, menu: menu) ? 0 : 1
            case .a5DragAway:
                try launchKawai()
                let browsers = try openSafari()
                let companions = try openCompanions("drag-away", frames: [relative(0.04, 0.12, 0.54, 0.60),
                                                                            relative(0.70, 0.37, 0.28, 0.46)])
                status = exerciseDragAway(browsers[0], control: companions[0]) ? 0 : 1
            }
        } catch {
            log("NOT_RUN \(test.label) \(error)")
            status = 2
        }
        return cleanup() ? status : 1
    }

    private func preflight() throws {
        let trusted = AXIsProcessTrusted()
        let canPost = CGPreflightPostEventAccess()
        let screens = NSScreen.screens
        log("macOS \(ProcessInfo.processInfo.operatingSystemVersionString) run=\(token) displays=\(screens.count) "
            + "separateSpaces=\(NSScreen.screensHaveSeparateSpaces) AX=\(trusted) postEvents=\(canPost)")
        try require(trusted && canPost, "Run from a trusted terminal with Accessibility and event posting access")
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard let primary = screens.first,
              let foreground = NSWorkspace.shared.frontmostApplication, foreground.bundleIdentifier != "com.apple.loginwindow",
              session?[kCGSessionOnConsoleKey as String] as? Bool == true,
              session?["CGSSessionScreenIsLocked"] as? Bool != true else {
            throw AcceptanceError("An unlocked graphical session is required")
        }
        _ = AXUIElementSetMessagingTimeout(AX.system, 0.25)
        if let focused = AX.focusedWindow(AX.app(foreground.processIdentifier)) {
            try require(!AX.hasDialog(focused) && AX.get(focused, "AXFullScreen", as: Bool.self) != true,
                        "Start on a regular desktop without a foreground dialog")
        }
        let visible = primary.visibleFrame
        screen = CGRect(origin: .zero, size: primary.frame.size)
        workArea = CGRect(x: visible.minX, y: primary.frame.maxY - visible.maxY,
                          width: visible.width, height: visible.height)
        log("Primary display \(CGMainDisplayID()) screen=\(screen) workArea=\(workArea)")
        for id in ["local.kawai.WindowManager", "local.kawai.WindowManager.Acceptance",
                   "local.kawai.WindowManager.Acceptance.Companion", waveID, companionID] {
            try require(NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty,
                        "Quit the running \(id) instance before starting Wave 2")
        }
    }

    private func clearIsolation() throws {
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true).resolvingSymlinksInPath()
        let directory = support.appendingPathComponent(waveID, isDirectory: true)
        try require(directory.resolvingSymlinksInPath().path == directory.path,
                    "The Wave 2 recovery directory is a symbolic link")
        let recovery = directory.appendingPathComponent("recovery.json")
        if FileManager.default.fileExists(atPath: recovery.path) { try FileManager.default.removeItem(at: recovery) }
        UserDefaults.standard.removePersistentDomain(forName: waveID)
        try require(UserDefaults.standard.persistentDomain(forName: waveID)?.isEmpty != false,
                    "Could not clear the Wave 2 preferences")
    }

    private func launchKawai() throws {
        try clearIsolation()
        resetIsolation = true
        kawaiPID = try launch("Kawai Wave 2.app", executable: "Kawai", id: waveID)
    }

    private func startKawai(needDrag: Bool) throws -> KawaiMenu {
        try launchKawai()
        let menu = KawaiMenu(pid: kawaiPID, wait: wait)
        let titles: [String]
        do { titles = try menu.inspect { $0.map(AX.title) } }
        catch {
            log("Initial Kawai menu access: \(error)")
            try exposeCommandEntry(force: true)
            titles = try menu.inspect { $0.map(AX.title) }
        }
        try require(!titles.contains("開啟輔助使用權限…"), "Grant the prepared Wave 2 Kawai copy Accessibility access")
        if needDrag {
            try require(!titles.contains("啟用拖曳監聽…"), "Enable Input Monitoring for the prepared Wave 2 Kawai copy")
        }
        try menu.perform(["實驗性原生桌面識別"])
        pump(0.45)
        try menu.inspect { items in
            try require(items.contains { AX.title($0) == "依原生桌面儲存配置" },
                        "Kawai could not identify the current native desktop")
        }
        return menu
    }

    func exposeCommandEntry(force: Bool = false) throws {
        let app = AX.app(kawaiPID)
        func hasEntry() -> Bool {
            if let bar = AX.element(app, kAXExtrasMenuBarAttribute),
               AX.children(bar).contains(where: { AX.frame($0) != nil }) { return true }
            return AX.windows(app)?.contains { AX.title($0) == "Kawai" && AX.frame($0) != nil } == true
        }
        guard force || !hasEntry() else { return }
        log("Requesting normal reopen of staged Kawai pid=\(kawaiPID)")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        var reopened: Result<pid_t, Error>?
        NSWorkspace.shared.openApplication(at: build.appendingPathComponent("Kawai Wave 2.app"),
                                           configuration: configuration) { running, error in
            DispatchQueue.main.async {
                if let running { reopened = .success(running.processIdentifier) }
                else { reopened = .failure(error ?? AcceptanceError("Launch Services did not return Kawai")) }
            }
        }
        let result = try wait.until("Kawai reopen reply") { reopened }
        let pid = try result.get()
        try require(pid == kawaiPID, "Reopen returned a different Kawai process \(pid)")
        defer {
            let frames = QuartzWindow.onScreen().filter { $0.pid == kawaiPID }.map(\.frame)
            log("Reopen pid=\(pid) AX windows=\(AX.windows(app)?.map(AX.title) ?? []) Quartz frames=\(frames)")
        }
        try wait.check("Kawai command entry after normal reopen", timeout: 3, hasEntry)
    }

    private func launch(_ name: String, executable: String, id: String, arguments: [String] = []) throws -> pid_t {
        let url = build.appendingPathComponent(name)
        try require(Bundle(url: url)?.bundleIdentifier == id, "Expected the staged \(name) next to the driver")
        let process = Process()
        process.executableURL = url.appendingPathComponent("Contents/MacOS/\(executable)")
        process.arguments = arguments
        try process.run()
        owned.append(process)
        let pid = process.processIdentifier
        try wait.check("launch of staged \(name)") {
            let running = NSRunningApplication(processIdentifier: pid)
            return running?.bundleIdentifier == id && running?.bundleURL?.resolvingSymlinksInPath() == url
        }
        _ = AXUIElementSetMessagingTimeout(AX.app(pid), 0.35)
        log("Launched \(name) pid=\(pid)")
        return pid
    }

    func openCompanions(_ label: String, frames: [CGRect]) throws -> [Pane] {
        let runToken = "\(token)-\(label)"
        let pid = try launch("Companion.app", executable: "Companion", id: companionID,
                             arguments: ["--acceptance-token", runToken])
        return try zip(["A", "B"], frames).map { side, frame in
            let title = "Kawai Acceptance \(runToken) Companion \(side)"
            let element = try wait.until(title) { AX.windows(AX.app(pid))?.first { AX.title($0) == title } }
            try AX.place(element, frame)
            let window = try wait.until("window ID for \(title)") {
                FixtureWindow.identify(element, pid: pid, label: "\(label) Companion \(side)")
            }
            guard let editor = AX.first(element, where: { AX.role($0) == kAXTextFieldRole }) else {
                throw AcceptanceError("Fixture editor was unavailable in \(title)")
            }
            log("Fixture \(window.label) pid=\(pid) window=\(window.id) frame=\(try frameOf(window))")
            return Pane(window: window, editor: editor)
        }
    }

    private func openSafari() throws -> [Pane] {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari")
        guard running.count == 1, let browser = running.first, !browser.isHidden else {
            throw AcceptanceError("Open Safari on the current desktop before A5")
        }
        _ = AXUIElementSetMessagingTimeout(AX.app(browser.processIdentifier), 0.35)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("kawai-wave2-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        safariDirectory = directory
        let fixtures = try SafariFixtures(running: browser, directory: directory, token: token, wait: wait)
        safari = fixtures
        let first = try fixtures.open("A", frame: relative(0.05, 0.12, 0.54, 0.60))
        let second = try fixtures.open("B", frame: relative(0.10, 0.22, 0.54, 0.60))
        try require(first.window.pid == second.window.pid && first.window.id != second.window.id,
                    "Expected two distinct Safari windows in one process")
        return try [first, second].map { page in
            log("Fixture \(page.window.label) pid=\(page.window.pid) window=\(page.window.id) frame=\(try frameOf(page.window))")
            return Pane(window: page.window, editor: page.editor)
        }
    }

    func relative(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
        CGRect(x: (workArea.minX + workArea.width * x).rounded(), y: (workArea.minY + workArea.height * y).rounded(),
               width: (workArea.width * width).rounded(), height: (workArea.height * height).rounded())
    }

    func frameOf(_ window: FixtureWindow) throws -> CGRect {
        guard let frame = window.frame else { throw AcceptanceError("Missing AX frame for \(window.label)") }
        return frame
    }

    func focus(_ pane: Pane) throws {
        try AX.perform(kAXRaiseAction, on: pane.window.element)
        pump(0.10)
        try pane.window.click(pane.editor)
        try wait.check("focus in \(pane.window.label)") { pane.window.isFocused }
    }

    func add(_ pane: Pane, to group: String, count: Int, menu: KawaiMenu) throws {
        try focus(pane)
        try menu.perform([groupItem(group, count), "將目前視窗加入此群組"])
    }

    func groupItem(_ name: String, _ count: Int) -> String { "\(name) (\(count))" }

    func expectFrames(_ panes: [Pane], _ frames: [CGRect], label: String) throws {
        log("\(label) expected=\(frames)")
        do {
            try wait.check(label) {
                let onScreen = QuartzWindow.onScreen()
                return zip(panes, frames).allSatisfy { pane, frame in
                    pane.window.frame?.near(frame) == true && onScreen.contains { $0.id == pane.window.id && $0.pid == pane.window.pid }
                }
            }
        } catch {
            log("\(label) actual=\(panes.map { $0.window.frame })")
            throw error
        }
        log("\(label) actual=\(try panes.map { try frameOf($0.window) })")
    }

    func verifyFocus(_ panes: [Pane]) throws {
        let pane = try wait.until("focus within the selected fixture pair") { panes.first { $0.window.isFocused } }
        log("Focus \(pane.window.label) pid=\(pane.window.pid) window=\(pane.window.id)")
    }

    func leftRight(_ share: CGFloat) -> [CGRect] {
        let left = (share * workArea.width).rounded()
        return [CGRect(x: workArea.minX, y: workArea.minY, width: left, height: workArea.height),
                CGRect(x: workArea.minX + left, y: workArea.minY, width: workArea.width - left, height: workArea.height)]
    }

    private func cleanup() -> Bool {
        var errors: [String] = []
        for process in owned where process.isRunning { process.terminate() }
        do {
            try wait.check("owned Kawai and companion processes to exit", cleanup: true) { self.owned.allSatisfy { !$0.isRunning } }
            if resetIsolation { try clearIsolation() }
        } catch { errors.append(String(describing: error)) }
        errors += safari?.cleanup(dialogPage: nil) ?? []
        if let safariDirectory {
            do { try FileManager.default.removeItem(at: safariDirectory) }
            catch { errors.append(String(describing: error)) }
        }
        for error in errors { log("FAIL cleanup \(error)") }
        if errors.isEmpty { log("PASS cleanup fixtures") }
        return errors.isEmpty
    }
}
