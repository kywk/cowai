import AppKit

@main
struct StatusItemTests {
    @MainActor static func main() {
        let owner: pid_t = 101
        let item = AX.app(owner)
        let foreign = AX.app(102)
        let frame = CGRect(x: 400, y: 0, width: 25, height: 25)
        let center = CGPoint(x: 412.5, y: 12.5)

        do {
            try require(CowwaiMenu.verifiedPoint(for: item, owner: owner, frame: frame) {
                $0 == center ? item : nil
            } == center, "Expected the exact owned item to supply a click point")
            try require(CowwaiMenu.verifiedPoint(for: item, owner: owner, frame: frame) { _ in foreign } == nil,
                        "A hit owned by another PID must block a click")
            try require(CowwaiMenu.verifiedPoint(for: foreign, owner: owner, frame: frame) { _ in foreign } == nil,
                        "A foreign AX target must block a click")
            try require(CowwaiMenu.verifiedPoint(for: item, owner: owner, frame: frame) { _ in nil } == nil,
                        "An off-screen or covered item must block a click")
            try require(CowwaiMenu.verifiedPoint(for: item, owner: owner, frame: nil) { _ in item } == nil,
                        "An item without a frame must block a click")
            log("PASS status item click ownership and geometry")
        } catch {
            log("FAIL \(error)")
            exit(1)
        }
    }
}
