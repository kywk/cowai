import AppKit
import ApplicationServices
import Carbon

struct SafariPage {
    let window: FixtureWindow
    let editor: AXUIElement
    let dialogButton: AXUIElement
    let dialogResult: AXUIElement
    let dialogMessage: String
}

@MainActor
final class SafariFixtures {
    let running: NSRunningApplication
    let app: AXUIElement
    private let wait: Wait
    private let directory: URL
    private let token: String
    private let server = Process()
    private var baseURL: URL!
    private let originalWindows: [AXUIElement]
    private let originalIDs: Set<CGWindowID>
    private var created: [FixtureWindow] = []
    private var unconfirmedWindow: String?

    init(running: NSRunningApplication, directory: URL, token: String, wait: Wait) throws {
        self.running = running
        self.directory = directory
        self.token = token
        self.wait = wait
        let pid = running.processIdentifier
        let app = AX.app(pid)
        self.app = app
        originalWindows = try wait.until("Safari AXWindows", timeout: 3) { AX.windows(app) }
        let originalQuartz = try wait.until("Safari WindowServer baseline", timeout: 3) {
            QuartzWindow.layerZeroWindows(for: pid)
        }
        originalIDs = Set(originalQuartz.map(\.id))
        // Confirm usable AX window handles before opening any documents, when Safari already has windows.
        try require(originalWindows.isEmpty || originalWindows.contains(where: AX.standard),
                    "Safari did not expose any identifiable standard windows")
        try require(originalWindows.isEmpty || QuartzWindow.onScreen().contains {
            $0.pid == pid && $0.layer == 0
        }, "Safari has windows but none are visible on this desktop")
        log("Safari baseline pid=\(pid) AXWindows=\(originalWindows.count) WindowServer IDs=\(originalIDs.sorted())")
        let output = Pipe()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-u", "-c", """
        import functools, http.server, sys
        handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=sys.argv[1])
        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
            print(server.server_port, flush=True)
            server.serve_forever()
        """, directory.path]
        server.standardOutput = output
        server.standardError = FileHandle.nullDevice
        try server.run()
        let portText = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        guard let port = UInt16(portText.trimmingCharacters(in: .whitespacesAndNewlines)),
              let endpoint = URL(string: "http://127.0.0.1:\(port)/") else {
            if server.isRunning { server.terminate() }
            throw AcceptanceError("Could not start the local fixture server")
        }
        baseURL = endpoint
    }

    func open(_ side: String, frame: CGRect) throws -> SafariPage {
        let label = "cowwai Acceptance \(token) Safari \(side)"
        let file = directory.appendingPathComponent("\(label).html")
        let url = baseURL.appendingPathComponent(file.lastPathComponent)
        let dialogMessage = "\(label) dialog"
        try Self.html(label: label, dialog: dialogMessage).write(to: file, atomically: true, encoding: .utf8)

        let pid = running.processIdentifier
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {
            if #available(macOS 14, *) { _ = running.activate() }
            else { _ = running.activate(options: [.activateIgnoringOtherApps]) }
        }
        try wait.check("Safari activation for New Window") {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        }
        if let front = AX.focusedWindow(app) {
            try require(AX.standard(front) && !AX.hasDialog(front)
                        && AX.get(front, "AXFullScreen", as: Bool.self) != true,
                        "Safari has a dialog or is full-screen. New Window was skipped")
        }

        let currentWindows = try wait.until("Safari windows before ⌘N") { AX.windows(app) }
        let before = currentWindows + originalWindows + created.map(\.element)
        let beforeQuartz = try wait.until("Safari WindowServer IDs before ⌘N") { QuartzWindow.layerZeroWindows(for: pid) }
        let existingIDs = originalIDs.union(beforeQuartz.map(\.id)).union(created.map(\.id))
        try require(NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                    "Safari lost foreground before New Window")
        try Input.key(kVK_ANSI_N, flags: .maskCommand, to: pid)
        unconfirmedWindow = label
        let fixture: FixtureWindow = try wait.until("one new focused Safari window with a new WindowServer ID for \(side)") {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  let after = AX.windows(app) else { return nil }
            let new = after.filter { candidate in !before.contains { CFEqual($0, candidate) } }
            guard new.count == 1, let candidate = new.first, AX.equals(AX.focusedWindow(app), candidate),
                  !AX.hasDialog(candidate) else { return nil }
            return FixtureWindow.identify(candidate, pid: pid, label: "Safari \(side)", excluding: existingIDs)
        }
        let window = fixture.element
        created.append(fixture)
        unconfirmedWindow = nil
        log("Owned \(fixture.label) pid=\(pid) window=\(fixture.id) after ⌘N")

        func isOwnedForeground() -> Bool {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == pid && AX.equals(AX.focusedWindow(app), window)
                && !AX.hasDialog(window)
        }

        try wait.check("owned Safari \(side) foreground", isOwnedForeground)
        try Input.key(kVK_ANSI_L, flags: .maskCommand, to: pid)
        let address = try wait.until("focused address field in Safari \(side)") {
            guard isOwnedForeground(), let field = AX.focusedElement(app),
                  [kAXTextFieldRole, kAXComboBoxRole].contains(AX.role(field)) else { return nil as AXUIElement? }
            return field
        }
        try require(isOwnedForeground() && AX.equals(AX.focusedElement(app), address), "Address field lost focus")
        let addressWriteStatus = AXUIElementSetAttributeValue(address, kAXValueAttribute as CFString,
                                                              url.absoluteString as CFString)
        try require(addressWriteStatus == .success,
                    "Could not set the loopback URL in the owned Safari address field (AX \(addressWriteStatus.rawValue))")
        try wait.check("loopback URL in the owned Safari address field") {
            isOwnedForeground() && AX.equals(AX.focusedElement(app), address) && AX.value(address) == url.absoluteString
        }
        try require(isOwnedForeground() && AX.equals(AX.focusedElement(app), address), "Address field lost focus")
        try Input.key(kVK_Return, to: pid)
        let web = try wait.until("loaded local Safari document \(side)", timeout: 8) {
            guard AX.title(window).contains(label) else { return nil as AXUIElement? }
            return AX.first(window) { node in
                guard AX.role(node) == "AXWebArea" else { return false }
                if let address: URL = AX.get(node, kAXURLAttribute) {
                    return address == url
                }
                // Some Safari versions omit AXURL on the web area. The per-run page marker is still scoped to this window.
                return AX.title(node) == label || AX.first(node) {
                    AX.role($0) == kAXHeadingRole && (AX.value($0) == label || AX.title($0) == label)
                } != nil
            }
        }
        guard let editor = AX.first(web, where: { AX.role($0) == kAXTextAreaRole }),
              let button = AX.first(web, where: { AX.role($0) == kAXButtonRole }),
              let result = AX.first(web, where: { AX.role($0) == kAXTextFieldRole }) else {
            throw AcceptanceError("Missing local page controls in Safari \(side)")
        }
        try AX.place(window, frame)
        try wait.check("same on-screen WindowServer ID \(fixture.id) after placing Safari \(side)") {
            FixtureWindow.identify(window, pid: pid, label: fixture.label)?.id == fixture.id
        }
        return SafariPage(window: fixture, editor: editor, dialogButton: button, dialogResult: result,
                          dialogMessage: dialogMessage)
    }

    func dockItem() throws -> AXUIElement {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              let item = AX.first(AX.app(dock.processIdentifier), limit: 160, where: { node in
                  guard AX.role(node) == kAXDockItemRole,
                        AX.get(node, kAXSubroleAttribute, as: String.self) == kAXApplicationDockItemSubrole else {
                      return false
                  }
                  if let url: URL = AX.get(node, kAXURLAttribute) {
                      return url.resolvingSymlinksInPath() == running.bundleURL?.resolvingSymlinksInPath()
                  }
                  return AX.title(node) == running.localizedName
              }) else { throw AcceptanceError("Safari's running app item was unavailable in the Dock") }
        return item
    }

    func dialog(in page: SafariPage) -> (root: AXUIElement, input: AXUIElement)? {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == page.window.pid else { return nil }
        func containsPrompt(_ root: AXUIElement) -> Bool {
            AX.first(root, limit: 40) { node in
                (CFEqual(node, root) || AX.role(node) == kAXStaticTextRole)
                    && (AX.title(node).contains(page.dialogMessage) || AX.value(node)?.contains(page.dialogMessage) == true)
            } != nil
        }
        let focusedWindow = AX.focusedWindow(app)
        var candidates = AX.sheets(page.window.element)
        if let focused = focusedWindow, !CFEqual(focused, page.window.element), AX.hasDialog(focused) {
            candidates.append(focused)
        }
        for root in candidates where AX.pid(root) == page.window.pid {
            guard containsPrompt(root), let input = AX.first(root, limit: 40, where: { AX.role($0) == kAXTextFieldRole })
            else { continue }
            return (root, input)
        }

        // A prompt within the owned window can leave AXFocusedWindow on the standard Safari window.
        guard AX.equals(focusedWindow, page.window.element), let input = AX.focusedElement(app),
              AX.pid(input) == page.window.pid, AX.role(input) == kAXTextFieldRole,
              !CFEqual(input, page.dialogResult) else { return nil }
        let root = dialogFocusPath(from: input).dropFirst().first { AX.pid($0) == page.window.pid && containsPrompt($0) }
        return root.map { ($0, input) }
    }

    func dialogFocusPath(from element: AXUIElement?) -> [AXUIElement] {
        var next = element
        var path: [AXUIElement] = []
        while let node = next, path.count < 8 {
            let role = AX.role(node)
            if role == kAXApplicationRole { break }
            path.append(node)
            if role == kAXWindowRole { break }
            next = AX.element(node, kAXParentAttribute)
        }
        return path
    }

    func cleanup(dialogPage: SafariPage?) -> [String] {
        defer { if server.isRunning { server.terminate() } }
        var errors: [String] = []
        if let unconfirmedWindow {
            errors.append("Could not confirm ownership after requesting New Window for \(unconfirmedWindow)")
        }
        if let dialogPage, let ownedDialog = dialog(in: dialogPage) {
            if AXUIElementPerformAction(ownedDialog.root, kAXCancelAction as CFString) != .success,
               AX.equals(AX.focusedElement(app), ownedDialog.input) {
                try? Input.key(kVK_Escape, to: running.processIdentifier)
            }
        }
        let pid = running.processIdentifier
        for fixture in created.reversed() {
            do {
                let present: Bool = try wait.until("Safari cleanup identity \(fixture.id)", timeout: 2, cleanup: true) {
                    guard !running.isTerminated, let windows = AX.windows(app),
                          let quartz = QuartzWindow.layerZeroWindows(for: pid) else { return nil }
                    let ax = windows.first { CFEqual($0, fixture.element) }
                    let serverWindow = quartz.first { $0.id == fixture.id }
                    if ax == nil && serverWindow == nil { return false }
                    guard let ax, AX.pid(ax) == pid, AX.standard(ax), let frame = AX.frame(ax),
                          serverWindow?.frame.near(frame) == true else { return nil }
                    return true
                }
                guard present else { continue }
                guard let close = AX.element(fixture.element, kAXCloseButtonAttribute) else {
                    throw AcceptanceError("Owned Safari close button unavailable")
                }
                try AX.perform(kAXPressAction, on: close)
                try wait.check("owned Safari window \(fixture.id) to close", timeout: 3, cleanup: true) {
                    AX.windows(app)?.contains { CFEqual($0, fixture.element) } == false
                        && QuartzWindow.layerZeroWindows(for: pid)?.contains { $0.id == fixture.id } == false
                }
                log("Closed owned \(fixture.label) pid=\(pid) window=\(fixture.id)")
            } catch {
                errors.append("\(fixture.label): \(error)")
            }
        }
        if unconfirmedWindow != nil || !created.isEmpty {
            do {
                try wait.check("pre-existing Safari AX and WindowServer identities", timeout: 3, cleanup: true) {
                    guard !running.isTerminated, let remaining = AX.windows(app),
                          let quartz = QuartzWindow.layerZeroWindows(for: pid) else { return false }
                    return originalWindows.allSatisfy { original in remaining.contains { CFEqual($0, original) } }
                        && originalIDs.isSubset(of: quartz.map(\.id))
                }
                log("Safari preserved pid=\(pid) AXWindows=\(originalWindows.count) WindowServer IDs=\(originalIDs.sorted())")
            } catch {
                let observed = QuartzWindow.layerZeroWindows(for: pid)?.map(\.id).sorted()
                errors.append("Could not verify \(originalWindows.count) pre-existing Safari AX windows and WindowServer IDs "
                    + "\(originalIDs.sorted()). Current WindowServer IDs=\(observed.map(String.init(describing:)) ?? "unavailable")")
            }
        }
        return errors
    }

    private static func html(label: String, dialog: String) -> String {
        """
        <!doctype html>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(label)</title>
        <style>
          body { margin: 8px; font: 14px system-ui; }
          h1 { font-size: 16px; margin: 0 0 6px; }
          textarea { display: block; box-sizing: border-box; width: 100%; height: 42vh; }
        </style>
        <h1>\(label)</h1>
        <button id="dialog">Open test dialog</button>
        <input id="result" aria-label="Dialog result" readonly>
        <textarea id="editor" aria-label="Acceptance typing" autofocus></textarea>
        <script>
          const editor = document.getElementById('editor');
          document.getElementById('dialog').onclick = () => {
            document.getElementById('result').value = prompt('\(dialog)', '') ?? '';
            editor.focus();
          };
        </script>
        """
    }
}

/// Record public AX notifications while Safari is frontmost. A background notification,
/// or a notification superseded by a different focused window, is not a window selection.
@MainActor
final class SafariFocusTrace {
    private let app: AXUIElement
    private let pid: pid_t
    private let onWindow: (AXUIElement) -> Void
    private var observer: AXObserver?
    private(set) var windows: [AXUIElement] = []

    init(pid: pid_t, onWindow: @escaping (AXUIElement) -> Void) {
        self.pid = pid
        self.onWindow = onWindow
        app = AX.app(pid)
    }

    func start() throws {
        var value: AXObserver?
        guard AXObserverCreate(pid, safariFocusChanged, &value) == .success, let value else {
            throw AcceptanceError("Could not create Safari focus observer")
        }
        let status = AXObserverAddNotification(value, app, kAXFocusedWindowChangedNotification as CFString,
                                               Unmanaged.passUnretained(self).toOpaque())
        try require(status == .success, "Safari focus notification registration failed (AX \(status.rawValue))")
        observer = value
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(value), .defaultMode)
    }

    func stop() {
        guard let observer else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        _ = AXObserverRemoveNotification(observer, app, kAXFocusedWindowChangedNotification as CFString)
        self.observer = nil
    }

    func reset() { windows.removeAll() }

    fileprivate func changed(_ element: AXUIElement) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let focused = AX.focusedWindow(app), AX.standard(focused), !AX.hasDialog(focused),
              CFEqual(element, focused) || CFEqual(element, app) else { return }
        windows.append(focused)
        onWindow(focused)
    }
}

private let safariFocusChanged: AXObserverCallback = { _, element, _, context in
    guard let context else { return }
    MainActor.assumeIsolated {
        Unmanaged<SafariFocusTrace>.fromOpaque(context).takeUnretainedValue().changed(element)
    }
}
