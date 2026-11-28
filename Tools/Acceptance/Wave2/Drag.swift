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

extension Wave2Session {
    func exerciseDragAway(_ browser: Pane, control: Pane) -> AcceptanceResult {
        let edge = CGPoint(x: screen.minX + 6, y: screen.midY)
        let preview = leftRight(0.5)[0]
        let safari = runDragCase("drag-away Safari") { try dragAway(browser, edge: edge, preview: preview) }
        let appKit = runDragCase("drag-away AppKit") { try dragAway(control, edge: edge, preview: preview) }
        return dragResult([safari, appKit])
    }

    func exerciseDrags(_ browsers: [Pane], companions: [Pane], menu: KawaiMenu) -> AcceptanceResult {
        let half = leftRight(0.5)[0]
        let quarter = CGRect(x: half.minX, y: half.minY, width: half.width, height: (half.height / 2).rounded())
        let edge = CGPoint(x: screen.minX + 6, y: screen.midY)
        let corner = CGPoint(x: screen.minX + 6, y: screen.minY + 6)
        let results = [
            runDragCase("edge-snap") { try snap(browsers[0], at: edge, frame: half, menu: menu) },
            runDragCase("corner-snap") { try snap(browsers[1], at: corner, frame: quarter, menu: menu) },
            runDragCase("drag-away") { try dragAway(browsers[0], edge: edge, preview: half) },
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
        catch let blocker as KawaiStatusUnavailable { log("NOT_RUN A5 \(name) \(blocker)"); return .notRun }
        catch { log("FAIL A5 \(name) \(error)"); return .failed }
    }

    private func snap(_ pane: Pane, at point: CGPoint, frame: CGRect, menu: KawaiMenu) throws {
        try focus(pane)
        let original = try frameOf(pane.window)
        log("A5 \(pane.window.label) original=\(original)")
        try drag(from: titleBarPoint(in: pane.window), to: point, preview: frame)
        try expectFrames([pane], [frame], label: "A5 snapped \(pane.window.label)")
        try verifyFocus([pane])
        try menu.perform(["視窗排列", "還原"])
        try expectFrames([pane], [original], label: "A5 restored \(pane.window.label)")
    }

    private func dragAway(_ pane: Pane, edge: CGPoint, preview: CGRect) throws {
        try AX.place(pane.window.element, relative(0.05, 0.12, 0.54, 0.60))
        try focus(pane)
        let start = try titleBarPoint(in: pane.window)
        let original = try frameOf(pane.window)
        let displacement = CGPoint(x: (workArea.width * 0.18).rounded(), y: (workArea.height * 0.10).rounded())
        let interior = CGPoint(x: start.x + displacement.x, y: start.y + displacement.y)
        log("A5 drag-away \(pane.window.label) original=\(original) release=\(interior)")
        try drag(from: start, to: edge, preview: preview, away: interior, track: pane.window)
        let moved: CGRect
        do {
            moved = try wait.until("native move with the original size after leaving the edge") {
                pane.window.frame.flatMap { frame in
                    abs(frame.width - original.width) <= 2 && abs(frame.height - original.height) <= 2
                        && hypot(frame.minX - original.minX, frame.minY - original.minY) > 20 ? frame : nil
                }
            }
        } catch {
            log("A5 drag-away after release frame=\(String(describing: pane.window.frame))")
            throw error
        }
        log("A5 drag-away actual=\(moved)")
        try verifyFocus([pane])
    }

    private func divider(_ pair: [Pane], away: [Pane], menu: KawaiMenu) throws {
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
                      onScreen.first(where: { $0.frame.contains(point) })?.id == window.id else { continue }
                var element: AXUIElement?
                if AXUIElementCopyElementAtPosition(AX.system, Float(point.x), Float(point.y), &element) == .success,
                   let element, AX.pid(element) == window.pid, chrome.contains(AX.role(element)) { return point }
            }
        }
        throw AcceptanceError("No exposed draggable title bar in \(window.label)")
    }

    private func drag(from start: CGPoint, to end: CGPoint, preview: CGRect, away: CGPoint? = nil,
                      track: FixtureWindow? = nil) throws {
        let baseline = Set(QuartzWindow.onScreen().map(\.id))
        let floating = Int(CGWindowLevelForKey(.floatingWindow))
        func previews() -> [QuartzWindow] {
            QuartzWindow.onScreen().filter { $0.pid == kawaiPID && $0.layer == floating && !baseline.contains($0.id) }
        }
        log("A5 drag start=\(start) target=\(end) expected preview=\(preview)")
        do {
            let pointer = try PointerDrag(at: start)
            defer { pointer.release() }
            try pointer.move(to: end, wait: wait)
            let window = try wait.until("matching preview from Kawai before mouse-up", timeout: 2) {
                previews().first { $0.frame.near(preview) }
            }
            log("A5 Kawai preview window=\(window.id) pid=\(window.pid) frame=\(window.frame)")
            if let away {
                log("A5 drag-away at edge frame=\(String(describing: track?.frame))")
                try pointer.move(to: away, wait: wait)
                try wait.check("Kawai preview disappeared before mouse-up away from the edge", timeout: 2) { previews().isEmpty }
                log("A5 preview cleared while pointer still held at \(away)")
                log("A5 drag-away before release frame=\(String(describing: track?.frame))")
            }
        } catch {
            log("A5 observed preview frames=\(previews().map(\.frame))")
            throw error
        }
        try wait.check("Kawai preview cleared after drop", timeout: 2) { previews().isEmpty }
    }
}
