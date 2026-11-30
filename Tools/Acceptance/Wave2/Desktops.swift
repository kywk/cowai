import AppKit
import Carbon

@MainActor
final class NativeDesktops {
    private struct Reading {
        let current: NativeSpaceID
        let spaces: [SpaceSnapshot.Space]

        var order: [NativeSpaceID] { spaces.map(\.id) }
    }

    private let wait: Wait
    private let observer = SpaceObserver(mode: .experimentalSkyLight)
    private let displayID: CGDirectDisplayID
    private let original: Reading
    let first: NativeSpaceID
    let second: NativeSpaceID
    private let firstIndex: Int
    private let secondIndex: Int
    private var swapped: [NativeSpaceID] {
        var order = original.order
        order.swapAt(firstIndex, secondIndex)
        return order
    }

    init(wait: Wait) throws {
        self.wait = wait
        displayID = CGMainDisplayID()
        let snapshot = observer.snapshot()
        guard let original = Self.read(snapshot, displayID: displayID),
              let index = original.order.firstIndex(of: original.current) else {
            throw AcceptanceError("A4 needs an identified native desktop on the primary display (\(snapshot.status.rawValue))")
        }
        guard let neighbor = [index + 1, index - 1].first(where: {
            original.spaces.indices.contains($0) && original.spaces[$0].kind == .desktop
        }) else { throw AcceptanceError("A4 needs a second regular native desktop adjacent to the starting desktop") }
        self.original = original
        first = original.current
        second = original.order[neighbor]
        firstIndex = index
        secondIndex = neighbor
        report("original", original)
    }

    private static func read(_ snapshot: SpaceSnapshot, displayID: CGDirectDisplayID) -> Reading? {
        guard let key = snapshot.layoutKey(for: displayID),
              let display = snapshot.displays.first(where: { $0.id == displayID }) else { return nil }
        return Reading(current: key.spaceID, spaces: display.orderedSpaces)
    }

    private func sample() -> Reading? { Self.read(observer.snapshot(), displayID: displayID) }

    private func report(_ label: String, _ reading: Reading) {
        let identities = reading.order.map { "\($0.managedID)/\($0.reportedUUID?.uuidString ?? "session")" }
        log("A4 \(label) current=\(reading.current.managedID) order=\(identities)")
    }

    func visit(_ target: NativeSpaceID, reordered: Bool = false, cleanup: Bool = false) throws {
        let expected = reordered ? swapped : original.order
        guard let reading = sample(), reading.order == expected,
              let current = expected.firstIndex(of: reading.current), let next = expected.firstIndex(of: target) else {
            if let reading = sample() { report("unexpected order or identity", reading) }
            throw AcceptanceError("Unable to verify native Space IDs and order before switching")
        }
        guard current != next else { return }
        try require(abs(current - next) == 1, "Expected adjacent desktop slots before sending a Space shortcut")
        try switchOneDesktop(right: next > current)
        let arrived = try wait.until("desktop \(target.managedID) via Control-arrow", cleanup: cleanup) {
            self.sample().flatMap { $0.current == target && $0.order == expected ? $0 : nil }
        }
        pump(0.65)
        try confirm(target, reordered: reordered)
        report("switched", arrived)
    }

    func confirm(_ target: NativeSpaceID, reordered: Bool = false) throws {
        let order = reordered ? swapped : original.order
        let reading = sample()
        guard let reading, reading.current == target, reading.order == order else {
            if let reading { report("unexpected desktop state", reading) }
            throw AcceptanceError("Expected active desktop \(target.managedID) in order \(order.map(\.managedID)) on display \(displayID)")
        }
    }

    func reorder() throws {
        log("A4 operator step within the GUI lease: open Mission Control and expand the primary display’s Spaces bar.")
        log("Swap thumbnail slots \(firstIndex + 1) and \(secondIndex + 1) from the left, including any full-screen slots.")
        log("Click slot \(firstIndex + 1) after the swap to enter the top/bottom desktop. Waiting up to 45 seconds.")
        try awaitOrder(swapped, current: second, label: "reordered", cleanup: false)
    }

    func restore() throws {
        guard let reading = sample() else { throw AcceptanceError("Cannot confirm the original desktop order during cleanup") }
        if reading.order == original.order {
            try visit(first, cleanup: true)
        } else {
            report("cleanup before restore", reading)
            let requested = original.order.map(\.managedID)
            log("A4 operator step: restore original Mission Control order \(requested), then select original slot \(firstIndex + 1).")
            if reading.order == swapped {
                log("Swap thumbnail slots \(firstIndex + 1) and \(secondIndex + 1) again, then click slot \(firstIndex + 1).")
            }
            try awaitOrder(original.order, current: first, label: "restored", cleanup: true)
        }
        guard let final = sample(), final.order == original.order, final.current == first else {
            throw AcceptanceError("Original native desktop selection or order was not restored")
        }
        report("cleanup confirmed", final)
        log("A4 final active app=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown")")
    }

    private func awaitOrder(_ order: [NativeSpaceID], current: NativeSpaceID, label: String, cleanup: Bool) throws {
        do {
            _ = try wait.until("Mission Control order \(order.map(\.managedID)), active \(current.managedID)",
                               timeout: 45, cleanup: cleanup) {
                self.sample().flatMap { $0.order == order && $0.current == current ? $0 : nil }
            }
            pump(0.65)
            guard let settled = sample(), settled.order == order, settled.current == current else {
                throw AcceptanceError("The Mission Control order or selection changed while settling")
            }
            report(label, settled)
        } catch {
            if let observed = sample() { report("last observation", observed) }
            throw error
        }
    }

    private func switchOneDesktop(right: Bool) throws {
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            throw AcceptanceError("Could not create a native shortcut event source")
        }
        let arrow = right ? kVK_RightArrow : kVK_LeftArrow
        let arrowFlags: CGEventFlags = [.maskControl, .maskNumericPad, .maskSecondaryFn]
        let route: [(Int, Bool, CGEventFlags)] = [(kVK_Control, true, .maskControl), (arrow, true, arrowFlags),
                                                 (arrow, false, arrowFlags), (kVK_Control, false, [])]
        let events = try route.map { key, down, flags in
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down) else {
                throw AcceptanceError("Could not create a Control-arrow shortcut event")
            }
            if key == kVK_Control { event.type = .flagsChanged }
            event.flags = flags
            return event
        }
        for event in events {
            event.post(tap: .cghidEventTap)
            pump(0.08)
        }
    }
}

private struct DesktopLayout {
    let space: NativeSpaceID
    let panes: [Pane]
    let frames: [CGRect]
    let command: String
}

extension Wave2Session {
    func exerciseDesktops(_ desktops: NativeDesktops, menu: CowwaiMenu, checkReorder: Bool) -> AcceptanceResult {
        let group = "Wave 2 Spaces"
        var result = AcceptanceResult.passed
        do {
            try desktops.visit(desktops.first)
            try menu.create(group)
            let first = DesktopLayout(space: desktops.first, panes: try openCompanions("60-40", frames: [
                relative(0.10, 0.15, 0.38, 0.36), relative(0.53, 0.25, 0.38, 0.36)
            ]), frames: leftRight(0.6), command: "左右 60/40")
            try desktops.confirm(first.space)
            try installLayout(first, group: group, startingCount: 0, menu: menu)

            try desktops.visit(desktops.second)
            let height = (workArea.height / 2).rounded()
            let topBottom = [
                CGRect(x: workArea.minX, y: workArea.minY, width: workArea.width, height: height),
                CGRect(x: workArea.minX, y: workArea.minY + height, width: workArea.width, height: workArea.height - height)
            ]
            let second = DesktopLayout(space: desktops.second, panes: try openCompanions("top-bottom", frames: [
                relative(0.14, 0.07, 0.38, 0.34), relative(0.46, 0.56, 0.38, 0.34)
            ]), frames: topBottom, command: "上下均分")
            try desktops.confirm(second.space)
            try installLayout(second, group: group, startingCount: first.panes.count, menu: menu)

            for trip in 1...3 {
                for (layout, hidden) in [(first, second), (second, first)] {
                    try desktops.visit(layout.space)
                    try verifyDesktop(layout, hidden: hidden, on: desktops, label: "A4 trip \(trip)")
                }
            }
            try replayLayout(second, hidden: first, on: desktops, group: group, menu: menu)
            try desktops.visit(first.space)
            try replayLayout(first, hidden: second, on: desktops, group: group, menu: menu)
            log("PASS A4 three round trips and group recall on both desktops")
            if checkReorder {
                try desktops.reorder()
                try replayLayout(second, hidden: first, on: desktops, group: group, menu: menu, reordered: true)
                try desktops.visit(desktops.first, reordered: true)
                try replayLayout(first, hidden: second, on: desktops, group: group, menu: menu, reordered: true)
                try desktops.visit(desktops.second, reordered: true)
            } else {
                log("NOT_RUN A4 Mission Control reorder in a4-layouts mode")
            }
        } catch let blocker as CowwaiStatusUnavailable {
            result = .notRun
            log("NOT_RUN A4 \(blocker)")
        } catch {
            result = .failed
            log("FAIL A4 \(error)")
        }

        do { try desktops.restore() }
        catch {
            result = .failed
            log("FAIL A4 desktop cleanup \(error)")
        }
        if result == .passed && checkReorder { log("PASS A4 both layouts reapplied after reordering; original desktop order and selection restored") }
        return result
    }

    private func installLayout(_ layout: DesktopLayout, group: String, startingCount: Int, menu: CowwaiMenu) throws {
        for (index, pane) in layout.panes.enumerated() { try add(pane, to: group, count: startingCount + index, menu: menu) }
        try focus(layout.panes[0])
        try menu.perform([groupItem(group, startingCount + layout.panes.count), "此顯示器的配置", layout.command])
        try expectFrames(layout.panes, layout.frames, label: "A4 initial \(layout.command) desktop=\(layout.space.managedID)")
    }

    private func verifyDesktop(_ layout: DesktopLayout, hidden: DesktopLayout, on desktops: NativeDesktops,
                               label: String, reordered: Bool = false) throws {
        let label = "\(label) \(layout.command) desktop=\(layout.space.managedID)"
        try expectFrames(layout.panes, layout.frames, label: label, hidden: hidden.panes)
        try desktops.confirm(layout.space, reordered: reordered)
        let focused = layout.panes.first { $0.window.isFocused }?.window.id
        log("\(label) keyboard PID=\(AX.keyboardApplicationPID ?? 0) focused fixture=\(String(describing: focused))")
    }

    private func replayLayout(_ layout: DesktopLayout, hidden: DesktopLayout, on desktops: NativeDesktops,
                              group: String, menu: CowwaiMenu, reordered: Bool = false) throws {
        let phase = reordered ? "A4 reordered recall" : "A4 round-trip recall"
        try verifyDesktop(layout, hidden: hidden, on: desktops, label: phase, reordered: reordered)
        try focus(layout.panes[0])
        var displaced = layout.frames
        displaced[0] = displaced[0].insetBy(dx: 30, dy: 0)
        try AX.place(layout.panes[0].window.element, displaced[0])
        try expectFrames(layout.panes, displaced, label: "\(phase) displaced first pane", hidden: hidden.panes)
        try desktops.confirm(layout.space, reordered: reordered)
        try menu.perform([groupItem(group, layout.panes.count + hidden.panes.count), "切換至此群組"])
        try verifyDesktop(layout, hidden: hidden, on: desktops, label: "\(phase) reapplied", reordered: reordered)
        try verifyFocus(layout.panes, requireKeyboard: true)
        try desktops.confirm(layout.space, reordered: reordered)
    }
}
