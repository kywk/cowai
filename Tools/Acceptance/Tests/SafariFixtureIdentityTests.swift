import AppKit

@main
struct SafariFixtureIdentityTests {
    static func main() {
        let safari: pid_t = 101
        let frame = CGRect(x: 20, y: 90, width: 700, height: 600)
        let existing = QuartzWindow(id: 11, pid: safari, layer: 0, frame: frame)
        let created = QuartzWindow(id: 12, pid: safari, layer: 0, frame: frame)
        let unrelated = QuartzWindow(id: 13, pid: 102, layer: 0, frame: frame)

        do {
            try require(FixtureWindow.matchingID(in: [existing], pid: safari, frame: frame, excluding: [existing.id]) == nil,
                        "A pre-existing Safari window at the candidate AX frame must not be owned")
            try require(FixtureWindow.matchingID(in: [created, unrelated], pid: safari, frame: frame,
                                                 excluding: [existing.id]) == created.id,
                        "The new same-PID window must be identified despite a foreign window at the same frame")
            try require(FixtureWindow.matchingID(in: [existing, created], pid: safari, frame: frame,
                                                 excluding: [existing.id]) == nil,
                        "Two Safari windows at the same frame must remain ambiguous")
            log("PASS Safari fixture WindowServer identity")
        } catch {
            log("FAIL \(error)")
            exit(1)
        }
    }
}
