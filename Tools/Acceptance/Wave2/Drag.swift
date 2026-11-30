import AppKit
import ApplicationServices

@MainActor
private final class PointerDrag {
    private let source = CGEventSource(stateID: .hidSystemState)
    private let up: CGEvent
    private var point: CGPoint

    init(at point: CGPoint) throws {
        self.point = point
        up = try Self.event(.leftMouseUp, at: point, source: source)
        let down = try Self.event(.leftMouseDown, at: point, source: source)
        down.post(tap: .cghidEventTap)
        pump(0.09)
    }

    func move(to destination: CGPoint, wait: Wait) throws {
        let start = point
        for step in 1...18 {
            try require(!wait.interrupted, "Interrupted during drag")
            let progress = CGFloat(step) / 18
            let next = CGPoint(x: (start.x + (destination.x - start.x) * progress).rounded(),
                               y: (start.y + (destination.y - start.y) * progress).rounded())
            let event = try Self.event(.leftMouseDragged, at: next, source: source)
            event.setIntegerValueField(.mouseEventDeltaX, value: Int64(next.x - point.x))
            event.setIntegerValueField(.mouseEventDeltaY, value: Int64(next.y - point.y))
            point = next
            up.location = next
            event.post(tap: .cghidEventTap)
            pump(0.022)
        }
    }

    func release() { up.post(tap: .cghidEventTap) }

    private static func event(_ type: CGEventType, at point: CGPoint, source: CGEventSource?) throws -> CGEvent {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else {
            throw AcceptanceError("Could not create \(type) at \(point)")
        }
        event.flags = []
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        return event
    }
}

private struct DragPreview {
    private let pid: pid_t
    private let existing: Set<CGWindowID>
    private let layer = Int(CGWindowLevelForKey(.floatingWindow))

    init(pid: pid_t, windows: [QuartzWindow] = QuartzWindow.onScreen()) {
        self.pid = pid
        existing = Set(windows.map(\.id))
    }

    func visible(in windows: [QuartzWindow] = QuartzWindow.onScreen()) -> [QuartzWindow] {
        windows.filter { $0.pid == pid && $0.layer == layer && !existing.contains($0.id) }
    }

    func expect(_ frame: CGRect, wait: Wait) throws {
        do {
            let window = try wait.until("matching preview from cowwai before mouse-up", timeout: 2) {
                visible().first { $0.frame.near(frame) }
            }
            log("A5 cowwai preview window=\(window.id) pid=\(window.pid) frame=\(window.frame)")
        } catch {
            log("A5 observed preview frames=\(visible().map(\.frame))")
            throw error
        }
    }
}

extension Wave2Session {
    func exerciseDragAway(appKit: () throws -> Pane, safari: () throws -> Pane) -> AcceptanceResult {
        func check(_ app: String, fixture: () throws -> Pane) -> AcceptanceResult {
            let name = "drag-away \(app)"
            guard !wait.interrupted else { log("NOT_RUN A5 \(name) interrupted"); return .notRun }
            do {
                let pane = try fixture()
                return runDragCase(name) { try dragAway(pane) }
            } catch {
                log("NOT_RUN A5 \(name) fixture setup: \(error)")
                return .notRun
            }
        }

        let control = check("AppKit", fixture: appKit)
        let browser = check("Safari", fixture: safari)
        return dragResult([control, browser])
    }

    func exerciseDrags(_ browsers: [Pane], companions: [Pane], menu: CowwaiMenu) -> AcceptanceResult {
        let half = leftRight(0.5)[0]
        let quarter = CGRect(x: half.minX, y: half.minY, width: half.width, height: (half.height / 2).rounded())
        let edge = CGPoint(x: screen.minX + 6, y: screen.midY)
        let corner = CGPoint(x: screen.minX + 6, y: screen.minY + 6)
        let results = [
            runDragCase("edge-snap") { try snap(browsers[0], at: edge, frame: half, menu: menu) },
            runDragCase("corner-snap") { try snap(browsers[1], at: corner, frame: quarter, menu: menu) },
            runDragCase("drag-away") { try dragAway(browsers[0]) },
            runDragCase("divider-persistence") { try divider([browsers[0], companions[0]], away: [browsers[1], companions[1]], menu: menu) }
        ]
        return dragResult(results)
    }

    private func dragResult(_ results: [AcceptanceResult]) -> AcceptanceResult {
        if results.contains(.failed) { return .failed }
        return results.contains(.notRun) ? .notRun : .passed
    }

    private func runDragCase(_ name: String, _ exercise: () throws -> Void) -> AcceptanceResult {
        guard !wait.interrupted else { log("NOT_RUN A5 \(name) interrupted"); return .notRun }
        do { try exercise(); log("PASS A5 \(name)"); return .passed }
        catch let blocker as CowwaiStatusUnavailable { log("NOT_RUN A5 \(name) \(blocker)"); return .notRun }
        catch { log("FAIL A5 \(name) \(error)"); return .failed }
    }

    private func snap(_ pane: Pane, at point: CGPoint, frame: CGRect, menu: CowwaiMenu) throws {
        try focus(pane)
        let original = try frameOf(pane.window)
        log("A5 \(pane.window.label) original=\(original)")
        try drag(from: titleBarPoint(in: pane.window), to: point, preview: frame)
        try expectFrames([pane], [frame], label: "A5 snapped \(pane.window.label)")
        try verifyFocus([pane])
        try menu.perform(["還原"])
        try expectFrames([pane], [original], label: "A5 restored \(pane.window.label)")
    }

    private func dragAway(_ pane: Pane) throws {
        let window = pane.window
        try AX.place(window.element, relative(0.05, 0.12, 0.54, 0.60))
        try focus(pane)
        let start = try titleBarPoint(in: window)
        let original = try frameOf(window)
        let onScreen = QuartzWindow.onScreen()
        func quartzFrame(_ windows: [QuartzWindow] = QuartzWindow.onScreen()) -> CGRect? {
            windows.first { $0.id == window.id && $0.pid == window.pid && $0.layer == 0 }?.frame
        }
        guard let originalQuartz = quartzFrame(onScreen) else {
            throw AcceptanceError("\(window.label) has no visible Quartz frame before drag")
        }
        let distance = min((workArea.width * 0.18).rounded(), floor(workArea.maxX - originalQuartz.maxX - 8))
        try require(distance > 20, "No room to move \(window.label) into the work area")
        let interior = CGPoint(x: start.x + distance, y: start.y)
        let edge = CGPoint(x: screen.minX + 6, y: interior.y)
        let expectedMove = originalQuartz.offsetBy(dx: distance, dy: 0)
        let expectedPreview = leftRight(0.5)[0]
        let preview = DragPreview(pid: cowwaiPID, windows: onScreen)
        log("A5 drag-away \(window.label) AX=\(original) Quartz=\(originalQuartz) start=\(start) "
            + "edge=\(edge) release=\(interior) expected preview=\(expectedPreview)")

        func sameSize(_ frame: CGRect, as original: CGRect) -> Bool {
            abs(frame.width - original.width) <= 2 && abs(frame.height - original.height) <= 2
        }

        let held: CGRect
        do {
            let pointer = try PointerDrag(at: start)
            defer { pointer.release() }
            try pointer.move(to: interior, wait: wait)
            let moved = try wait.until("native title-bar move before reaching the edge", timeout: 2) {
                quartzFrame().flatMap { $0.near(expectedMove, tolerance: 4) ? $0 : nil }
            }
            log("A5 drag-away held in the interior Quartz=\(moved)")

            try pointer.move(to: edge, wait: wait)
            try preview.expect(expectedPreview, wait: wait)
            let atEdge: CGRect = try wait.until("native window moved toward the edge at its original size", timeout: 2) {
                guard let frame = quartzFrame(), sameSize(frame, as: originalQuartz),
                      moved.minX - frame.minX > 20 else { return nil }
                return frame
            }
            log("A5 drag-away held at edge Quartz=\(atEdge)")

            try pointer.move(to: interior, wait: wait)
            held = try wait.until("preview cleared and native window moved away before mouse-up", timeout: 2) {
                let windows = QuartzWindow.onScreen()
                guard preview.visible(in: windows).isEmpty, let frame = quartzFrame(windows),
                      sameSize(frame, as: originalQuartz), frame.minX - atEdge.minX > 20,
                      abs(frame.minX - originalQuartz.minX) > 20 else { return nil }
                return frame
            }
            log("A5 drag-away preview cleared before release Quartz=\(held)")
        } catch {
            log("A5 drag-away gesture failed; after release Quartz=\(String(describing: quartzFrame())) "
                + "previews=\(preview.visible().map(\.frame)) expected interior=\(expectedMove)")
            throw error
        }

        let expectedAX = original.offsetBy(dx: held.minX - originalQuartz.minX, dy: held.minY - originalQuartz.minY)
        pump(0.25)
        do {
            let released: (ax: CGRect, quartz: CGRect) = try wait.until("original size and held position after mouse-up with no cowwai preview") {
                let windows = QuartzWindow.onScreen()
                guard preview.visible(in: windows).isEmpty, let quartz = quartzFrame(windows),
                      quartz.near(held), sameSize(quartz, as: originalQuartz),
                      let ax = window.frame, ax.near(expectedAX), sameSize(ax, as: original) else { return nil }
                return (ax, quartz)
            }
            log("A5 drag-away released AX=\(released.ax) Quartz=\(released.quartz) previews=[]")
        } catch {
            log("A5 drag-away after release expected AX=\(expectedAX) AX=\(String(describing: window.frame)) "
                + "Quartz=\(String(describing: quartzFrame())) previews=\(preview.visible().map(\.frame))")
            throw error
        }
        try verifyFocus([pane])
    }

    private func divider(_ pair: [Pane], away: [Pane], menu: CowwaiMenu) throws {
        let group = "Wave 2 A"
        let alternate = "Wave 2 B"
        for (name, panes) in [(group, pair), (alternate, away)] {
            try menu.create(name)
            for (index, pane) in panes.enumerated() { try add(pane, to: name, count: index, menu: menu) }
        }
        try focus(pair[0])
        try menu.perform([groupItem(group, 2), "此顯示器的配置", "左右均分"])
        let before = leftRight(0.5)
        let after = leftRight(0.6)
        try expectFrames(pair, before, label: "A5 divider before drag")
        let start = CGPoint(x: before[0].maxX - 2, y: workArea.midY)
        let end = CGPoint(x: start.x + after[0].width - before[0].width, y: start.y)
        try require(QuartzWindow.onScreen().first(where: { $0.frame.contains(start) })?.id == pair[0].window.id,
                    "The fixture’s shared divider is obstructed")
        let preview = CGRect(x: after[0].maxX - 2, y: workArea.minY, width: 4, height: workArea.height)
        try drag(from: start, to: end, preview: preview)
        try expectFrames(pair, after, label: "A5 divider after drag")
        for (index, pane) in pair.enumerated() {
            try focus(pane)
            try wait.check("editor focused in \(pane.window.label)") { AX.equals(AX.focusedElement(pane.window.app), pane.editor) }
            let marker = "wave2pane\(index + 1)"
            try Input.text(marker)
            try wait.check("\(pane.window.label) accepted input") { AX.value(pane.editor)?.contains(marker) == true }
            log("A5 divider \(pane.window.label) accepted \(marker)")
        }
        try menu.perform([groupItem(alternate, 2), "切換至此群組"])
        try verifyFocus(away)
        for (pane, frame) in zip(pair, before) { try AX.place(pane.window.element, frame) }
        try expectFrames(pair, before, label: "A5 displaced panes while group B is selected")
        try verifyFocus(away)
        try menu.perform([groupItem(group, 2), "切換至此群組"])
        try expectFrames(pair, after, label: "A5 divider ratio reapplied on group return")
        try verifyFocus(pair)
    }

    private func titleBarPoint(in window: FixtureWindow) throws -> CGPoint {
        let frame = try frameOf(window)
        let onScreen = QuartzWindow.onScreen()
        let chrome = [kAXWindowRole, "AXTitleBar", kAXToolbarRole, kAXGroupRole, kAXStaticTextRole]
        for dy: CGFloat in [12, 8, 18, 24] {
            for fraction: CGFloat in [0.25, 0.75, 0.90, 0.55] {
                let point = CGPoint(x: (frame.minX + frame.width * fraction).rounded(), y: frame.minY + dy)
                guard point.x >= frame.minX + 65,
                      let hit = onScreen.first(where: { $0.frame.contains(point) }),
                      hit.id == window.id, hit.pid == window.pid else { continue }
                var element: AXUIElement?
                guard AXUIElementCopyElementAtPosition(AX.system, Float(point.x), Float(point.y), &element) == .success,
                      let element, AX.pid(element) == window.pid else { continue }
                let role = AX.role(element)
                guard chrome.contains(role) else { continue }
                log("A5 \(window.label) title-bar hit point=\(point) role=\(role)")
                return point
            }
        }
        throw AcceptanceError("No exposed draggable title bar in \(window.label)")
    }

    private func drag(from start: CGPoint, to end: CGPoint, preview frame: CGRect) throws {
        let preview = DragPreview(pid: cowwaiPID)
        log("A5 drag start=\(start) target=\(end) expected preview=\(frame)")
        do {
            let pointer = try PointerDrag(at: start)
            defer { pointer.release() }
            try pointer.move(to: end, wait: wait)
            try preview.expect(frame, wait: wait)
        }
        try wait.check("cowwai preview cleared after drop", timeout: 2) { preview.visible().isEmpty }
    }
}
