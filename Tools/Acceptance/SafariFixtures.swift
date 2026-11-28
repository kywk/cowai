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
    private var created: [(window: AXUIElement, label: String)] = []
    private var unconfirmedWindow: String?

    init(running: NSRunningApplication, directory: URL, token: String, wait: Wait) throws {
        self.running = running
        self.directory = directory
        self.token = token
        self.wait = wait
        let app = AX.app(running.processIdentifier)
        self.app = app
        originalWindows = try wait.until("Safari AXWindows", timeout: 3) { AX.windows(app) }
        // Confirm usable AX window handles before opening any documents, when Safari already has windows.
        try require(originalWindows.isEmpty || originalWindows.contains(where: AX.standard),
                    "Safari did not expose any identifiable standard windows")
        try require(originalWindows.isEmpty || QuartzWindow.onScreen().contains {
            $0.pid == running.processIdentifier && $0.layer == 0
        }, "Safari has windows but none are visible on this desktop")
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
        let label = "Kawai Acceptance \(token) Safari \(side)"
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

        let before = try wait.until("Safari windows before ⌘N") { AX.windows(app) }
        try require(NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                    "Safari lost foreground before New Window")
        try Input.key(kVK_ANSI_N, flags: .maskCommand, to: pid)
        unconfirmedWindow = label
        let window = try wait.until("one new standard Safari window for \(side)") {
            guard let after = AX.windows(app) else { return nil as AXUIElement? }
            let new = after.filter { candidate in !before.contains { CFEqual($0, candidate) } }
            guard new.count == 1, let candidate = new.first, AX.pid(candidate) == pid,
                  AX.standard(candidate) else { return nil }
            return candidate
        }
        created.append((window, label))
        unconfirmedWindow = nil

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
        let fixture = try wait.until("on-screen window ID for Safari \(side)") {
            FixtureWindow.identify(window, pid: pid, label: "Safari \(side)")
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
        for fixture in created.reversed() where !running.isTerminated {
            do {
                let current = try wait.until("Safari windows for cleanup", timeout: 2, cleanup: true) { AX.windows(app) }
                guard current.contains(where: { CFEqual($0, fixture.window) }) else { continue }
                guard AX.pid(fixture.window) == running.processIdentifier,
                      let close = AX.element(fixture.window, kAXCloseButtonAttribute) else {
                    throw AcceptanceError("Owned Safari close button unavailable")
                }
                try AX.perform(kAXPressAction, on: close)
                try wait.check("owned Safari window to close", timeout: 3, cleanup: true) {
                    running.isTerminated || AX.windows(app)?.contains { CFEqual($0, fixture.window) } == false
                }
            } catch {
                errors.append("\(fixture.label): \(error)")
            }
        }
        if !originalWindows.isEmpty && !created.isEmpty {
            let remaining = AX.windows(app)
            if remaining == nil || originalWindows.contains(where: { original in
                remaining?.contains { CFEqual($0, original) } != true
            }) {
                errors.append("Could not confirm that all \(originalWindows.count) pre-existing Safari windows are still present")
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
