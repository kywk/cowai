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
        let snapshot = observer.snapshot()
        guard let original = Self.read(snapshot), let index = original.order.firstIndex(of: original.current) else {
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

    private static func read(_ snapshot: SpaceSnapshot) -> Reading? {
        let displayID = CGMainDisplayID()
        guard let key = snapshot.layoutKey(for: displayID),
              let display = snapshot.displays.first(where: { $0.id == displayID }) else { return nil }
        return Reading(current: key.spaceID, spaces: display.orderedSpaces)
    }

    private func sample() -> Reading? { Self.read(observer.snapshot()) }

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
        report("switched", arrived)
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

extension Wave2Session {
    func exerciseDesktops(_ desktops: NativeDesktops, menu: KawaiMenu, checkReorder: Bool) -> AcceptanceResult {
        let group = "Wave 2 Spaces"
        var result = AcceptanceResult.passed
        do {
            try desktops.visit(desktops.first)
            try menu.create(group)
            let leftRight = leftRight(0.6)
            let first = try openCompanions("60-40", frames: [relative(0.10, 0.15, 0.38, 0.36), relative(0.53, 0.25, 0.38, 0.36)])
            try installLayout(first, group: group, startingCount: 0, command: "左右 60/40", frames: leftRight, menu: menu)

            try desktops.visit(desktops.second)
            let height = (workArea.height / 2).rounded()
            let topBottom = [CGRect(x: workArea.minX, y: workArea.minY, width: workArea.width, height: height),
                             CGRect(x: workArea.minX, y: workArea.minY + height, width: workArea.width, height: workArea.height - height)]
            let second = try openCompanions("top-bottom", frames: [relative(0.14, 0.07, 0.38, 0.34), relative(0.46, 0.56, 0.38, 0.34)])
            try installLayout(second, group: group, startingCount: 2, command: "上下均分", frames: topBottom, menu: menu)

            for trip in 1...3 {
                try desktops.visit(desktops.first)
                try verifyDesktop(first, frames: leftRight, hidden: second, label: "A4 trip \(trip) 60/40")
                try desktops.visit(desktops.second)
                try verifyDesktop(second, frames: topBottom, hidden: first, label: "A4 trip \(trip) top/bottom")
            }
            log("PASS A4 independent desktop layouts and three round trips")
            if checkReorder {
                try desktops.visit(desktops.first)
                try desktops.reorder()
                try replayLayout(second, frames: topBottom, hidden: first, group: group, menu: menu)
                try desktops.visit(desktops.first, reordered: true)
                try replayLayout(first, frames: leftRight, hidden: second, group: group, menu: menu)
                try desktops.visit(desktops.second, reordered: true)
            } else {
                log("NOT_RUN A4 Mission Control reorder in a4-layouts mode")
            }
        } catch let blocker as KawaiStatusUnavailable {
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

    private func installLayout(_ panes: [Pane], group: String, startingCount: Int,
                               command: String, frames: [CGRect], menu: KawaiMenu) throws {
        for (index, pane) in panes.enumerated() { try add(pane, to: group, count: startingCount + index, menu: menu) }
        try focus(panes[0])
        try menu.perform([groupItem(group, startingCount + panes.count), "此顯示器的配置", command])
        try expectFrames(panes, frames, label: "A4 initial \(command)")
    }

    private func verifyDesktop(_ panes: [Pane], frames: [CGRect], hidden: [Pane], label: String) throws {
        try wait.check("opposite desktop fixture windows off screen") {
            let onScreen = Set(QuartzWindow.onScreen().map(\.id))
            return hidden.allSatisfy { !onScreen.contains($0.window.id) }
        }
        try expectFrames(panes, frames, label: label)
    }

    private func replayLayout(_ panes: [Pane], frames: [CGRect], hidden: [Pane], group: String, menu: KawaiMenu) throws {
        let label = "A4 reordered \(panes[0].window.label)"
        try verifyDesktop(panes, frames: frames, hidden: hidden, label: label)
        try focus(panes[0])
        let displaced = frames[0].insetBy(dx: 30, dy: 0)
        try AX.place(panes[0].window.element, displaced)
        try expectFrames([panes[0]], [displaced], label: "\(label) displaced first pane")
        try menu.perform([groupItem(group, 4), "切換至此群組"])
        try verifyDesktop(panes, frames: frames, hidden: hidden, label: "\(label) reapplied")
        try verifyFocus(panes)
    }
}
