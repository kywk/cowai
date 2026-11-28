import AppKit
import ApplicationServices

@main
struct FocusProbe {
    @MainActor
    static func main() {
        switch Array(CommandLine.arguments.dropFirst()) {
        case ["--replay"]:
            exit(replayExpectations())
        case ["--live"]:
            let probe = LiveFocusProbe()
            let status = withExtendedLifetime(probe) { probe.run() }
            exit(status)
        default:
            print("Usage: focus-probe --replay | --live")
            exit(64)
        }
    }
}

private struct ReplayWindow: Hashable {
    let pid: pid_t
    let name: String
}

private func replayExpectations() -> Int32 {
    let a = ReplayWindow(pid: 42, name: "A")
    let b = ReplayWindow(pid: 42, name: "B")
    var expectations = FocusExpectations<ReplayWindow>()
    var failures = 0

    func check(_ description: String, _ passed: Bool) {
        print("\(passed ? "PASS" : "FAIL") \(description)")
        if !passed { failures += 1 }
    }

    _ = expectations.expect(b, operationID: 0, at: 0, validFor: 0.5)
    let selection = [a, b, a].enumerated().compactMap { index, window in
        expectations.match(window, at: Double(index) * 0.125) == nil ? window : nil
    }
    check("explicit A → B → A at the same PID", selection == [a, b, a])

    _ = expectations.expect(a, operationID: 1, at: 1, validFor: 0.5)
    check("B cannot match an expectation for A at the same PID", expectations.match(b, at: 1.125) == nil)
    check("explicit B invalidates the pending operation", expectations.match(a, at: 1.25) == nil)

    _ = expectations.expect(a, operationID: 2, at: 2, validFor: 0.5)
    _ = expectations.expect(b, operationID: 2, at: 2, validFor: 0.5)
    check("one operation can expect exact A and B independently", expectations.match(b, at: 2.125) == 2
        && expectations.match(a, at: 2.25) == 2)
    check("an expectation is consumed once", expectations.match(a, at: 2.375) == nil)

    _ = expectations.expect(a, operationID: 3, at: 3, validFor: 0.5)
    check("the deadline is exclusive", expectations.match(a, at: 3.5) == nil)

    _ = expectations.expect(a, operationID: 4, at: 4, validFor: 0.5)
    _ = expectations.expect(b, operationID: 5, at: 4, validFor: 0.5)
    expectations.cancel(operationID: 4)
    check("cancelling an old operation preserves the current one", expectations.match(b, at: 4.125) == 5)
    check("a new operation discards the old target", expectations.match(a, at: 4.25) == nil)

    _ = expectations.expect(a, operationID: 6, at: 5, validFor: 0.5)
    expectations.cancel(operationID: 6)
    check("cancelling the current operation clears its target", expectations.match(a, at: 5.125) == nil)

    _ = expectations.expect(a, operationID: 7, at: 6, validFor: 0.5)
    let accepted = expectations.expect(b, operationID: 8, at: 6, validFor: .infinity)
    check("an invalid duration leaves the current operation intact", !accepted
        && expectations.match(a, at: 6.125) == 7)

    let otherApp = ReplayWindow(pid: 43, name: "C")
    _ = expectations.expect(a, operationID: 9, at: 7, validFor: 0.5)
    _ = expectations.expect(otherApp, operationID: 9, at: 7, validFor: 0.5)
    expectations.removeWindows { $0.pid == 42 }
    check("app exit removes only its targets", expectations.match(otherApp, at: 7.125) == 9
        && expectations.match(a, at: 7.25) == nil)
    return failures == 0 ? 0 : 1
}

@MainActor
private final class LiveFocusProbe {
    private let startedAt = ProcessInfo.processInfo.systemUptime
    private lazy var observer = FocusObserver(
        onEvent: { [weak self] in self?.record($0) },
        onDiagnostic: { [weak self] in self?.record($0) }
    )
    private var labels: [FocusWindow: Int] = [:]
    private var operationID: UInt64 = 0
    private var awaitingFocus: UInt64?
    private var exitStatus: Int32 = 0

    func run() -> Int32 {
        let trusted = FocusObserver.isAccessibilityTrusted()
        let screens = NSScreen.screens
        let frontmost = NSWorkspace.shared.frontmostApplication
        log("environment axTrusted=\(trusted) screens=\(screens.count) frontmostPID=\(frontmost?.processIdentifier ?? 0)")
        if !screens.isEmpty {
            log("displays \(screens.map(\.frame)) separateSpaces=\(NSScreen.screensHaveSeparateSpaces)")
        }

        do {
            try observer.start()
        } catch {
            log("blocked start error=\(error)")
            return 2
        }
        defer { observer.stop() }
        guard !screens.isEmpty, frontmost != nil else {
            log("blocked no graphical session")
            return 2
        }

        log("ready. Commands are raise W<number>, snapshot, and quit")
        logSnapshot()
        DispatchQueue.global().async { [weak self] in
            while let line = readLine() {
                DispatchQueue.main.async { [weak self] in self?.receive(line) }
            }
        }
        CFRunLoopRun()
        return exitStatus
    }

    private func record(_ event: FocusEvent) {
        switch event {
        case let .applicationActivated(app):
            log("application-activated \(describe(app))")
        case let .windowFocused(window):
            log("window-focused \(describe(window))")
        case let .expectedWindowFocused(window, id):
            if awaitingFocus == id { awaitingFocus = nil }
            log("expected-window-focused \(describe(window)) operation=\(id)")
        }
    }

    private func record(_ diagnostic: FocusDiagnostic) {
        switch diagnostic {
        case let .observing(app):
            log("observing \(describe(app))")
        case let .registrationFailed(app, stage, error):
            log("registration-failed \(describe(app)) stage=\(stage.rawValue) axError=\(error.rawValue)")
        case let .ignoredWindowChange(app, reason):
            log("ignored-window-change \(describe(app)) reason=\(reason.rawValue)")
        case .accessibilityTrustLost:
            log("blocked Accessibility trust lost")
            exitStatus = 2
            CFRunLoopStop(CFRunLoopGetMain())
        }
    }

    private func receive(_ line: String) {
        let arguments = line.split(whereSeparator: \.isWhitespace)
        switch arguments {
        case ["quit"]:
            CFRunLoopStop(CFRunLoopGetMain())
        case ["snapshot"]:
            log("snapshot in 3 seconds")
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.logSnapshot() }
        default:
            guard arguments.count == 2, arguments[0] == "raise", arguments[1].first == "W",
                  let label = Int(arguments[1].dropFirst()), labels.values.contains(label) else {
                log("Commands are raise W<number>, snapshot, and quit")
                return
            }
            operationID += 1
            let id = operationID
            log("raise W\(label) in 3 seconds operation=\(id). Switch back to the app")
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.raise(label, operationID: id)
            }
        }
    }

    private func raise(_ label: Int, operationID: UInt64) {
        guard self.operationID == operationID,
              let window = labels.first(where: { $0.value == label })?.key else { return }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == window.processIdentifier else {
            log("raise skipped W\(label) because its app is in the background")
            return
        }
        guard let current = observer.currentFocusedWindow() else {
            log("raise skipped W\(label) because the current focused window is unavailable")
            return
        }
        guard current != window else {
            log("raise skipped W\(label) because it already has focus")
            return
        }
        let validFor: TimeInterval = 1
        guard observer.expectFocus(on: window, operationID: operationID, validFor: validFor) else { return }
        awaitingFocus = operationID
        let result = AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        log("raise-result W\(label) operation=\(operationID) axError=\(result.rawValue)")
        guard result == .success || result == .cannotComplete else {
            awaitingFocus = nil
            observer.cancelExpectedFocus(operationID: operationID)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + validFor) { [weak self] in
            guard let self, self.awaitingFocus == operationID else { return }
            self.awaitingFocus = nil
            self.observer.cancelExpectedFocus(operationID: operationID)
            self.log("no expected window event operation=\(operationID)")
        }
    }

    private func logSnapshot() {
        if let window = observer.currentFocusedWindow() {
            log("snapshot \(describe(window))")
        } else {
            log("snapshot window=unavailable")
        }
    }

    private func describe(_ window: FocusWindow) -> String {
        let label = labels[window] ?? (labels.count + 1)
        labels[window] = label
        return "pid=\(window.processIdentifier) window=W\(label)"
    }

    private func describe(_ app: NSRunningApplication) -> String {
        "pid=\(app.processIdentifier) bundle=\(app.bundleIdentifier ?? "-")"
    }

    private func log(_ message: String) {
        let elapsed = String(format: "%.3f", ProcessInfo.processInfo.systemUptime - startedAt)
        FileHandle.standardOutput.write(Data("\(elapsed) \(message)\n".utf8))
    }
}
