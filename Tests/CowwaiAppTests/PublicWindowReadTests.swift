import ApplicationServices
import Testing
@testable import CowwaiApp

struct PublicWindowReadTests {
    @Test(arguments: [5, 10, 20])
    func readsTheListAndEachMembersDetailsOnce(_ count: Int) {
        let elements = (0..<count).map(element)
        let quartz = elements.indices.map { quartzWindow($0, frame: frame(x: CGFloat($0) * 20)) }
        let ax = AXReadings(elements: elements, frames: Dictionary(uniqueKeysWithValues: zip(elements, quartz.map(\.frame))))

        let observation = ax.observe(members: elements, quartz: quartz)

        #expect(elements.map { observation.match($0)?.quartz.number } == quartz.map { Optional($0.number) })
        #expect(ax.listReads == 1)
        #expect(elements.allSatisfy { ax.detailsReads[$0] == 1 })
        #expect(ax.frameReads.isEmpty)
    }

    @Test func rejectsMultipleQuartzMatches() {
        let member = element(0)
        let bounds = frame(x: 10)
        let ax = AXReadings(elements: [member], frames: [member: bounds])
        let quartz = [quartzWindow(0, frame: bounds), quartzWindow(1, frame: bounds.offsetBy(dx: 0.8, dy: 0))]

        #expect(ax.observe(members: [member], quartz: quartz).match(member) == nil)
    }

    @Test(arguments: [false, true])
    func includesAllReportedSiblingsInTheReverseMatch(_ siblingIsMember: Bool) {
        let member = element(0)
        let companion = element(1)
        let sibling = element(2)
        let unreadable = element(3)
        let bounds = frame(x: 10)
        let companionBounds = frame(x: 40)
        let quartz = [quartzWindow(0, frame: bounds.offsetBy(dx: 0.9, dy: 0)), quartzWindow(1, frame: companionBounds)]
        let ax = AXReadings(elements: [member, companion, sibling, unreadable],
                            frames: [member: bounds, companion: companionBounds, sibling: bounds.offsetBy(dx: 1.8, dy: 0)])
        ax.ineligible = [sibling]

        let members = siblingIsMember ? [member, companion, sibling] : [member, companion]
        let observation = ax.observe(members: members, quartz: quartz)

        #expect(observation.match(member) == nil)
        #expect(observation.match(sibling) == nil)
        #expect(observation.match(companion)?.quartz.number == quartz[1].number)
        #expect(ax.frameReads == [sibling: 1, unreadable: 1])
    }

    @Test func repeatedAXEntriesRemainAmbiguous() {
        let member = element(0)
        let bounds = frame(x: 10)
        let ax = AXReadings(elements: [member, element(0)], frames: [member: bounds])

        let observation = ax.observe(members: [member], quartz: [quartzWindow(0, frame: bounds)])

        #expect(observation.match(member) == nil)
        #expect(ax.detailsReads == [member: 1])
    }

    @Test(arguments: [false, true])
    func rechecksIdentityAfterTheReadOperation(_ memberStaysOpen: Bool) {
        let member = element(0)
        let sibling = element(1)
        let bounds = frame(x: 10)
        let quartz = quartzWindow(0, frame: bounds)
        let ax = AXReadings(elements: [member], frames: [member: bounds, sibling: bounds])
        let observation = ax.observe(members: [member], quartz: [quartz])
        #expect(observation.match(member)?.quartz.number == quartz.number)

        ax.elements = memberStaysOpen ? [member, sibling] : [sibling]
        let freshMatch = PublicWindowRead.match(member, frame: bounds, quartz: [quartz],
                                                readWindows: ax.readWindows, readFrame: ax.readFrame)

        #expect(freshMatch == nil)
        #expect(ax.listReads == 2)
        #expect(ax.frameReads == [sibling: 1])
        #expect(observation.match(member)?.quartz.number == quartz.number)
    }

    private func element(_ index: Int) -> AXUIElement {
        // Local stand-ins for distinct AX handles returned by one application.
        AXUIElementCreateApplication(pid_t(90_000 + index))
    }

    private func frame(x: CGFloat) -> CGRect { CGRect(x: x, y: 20, width: 200, height: 100) }

    private func quartzWindow(_ index: Int, frame: CGRect) -> DesktopScene.QuartzWindow {
        DesktopScene.QuartzWindow(number: CGWindowID(index + 1), pid: 42, frame: frame)
    }

    private final class AXReadings {
        var elements: [AXUIElement]
        let frames: [AXUIElement: CGRect]
        var ineligible: Set<AXUIElement> = []
        private(set) var listReads = 0
        private(set) var detailsReads: [AXUIElement: Int] = [:]
        private(set) var frameReads: [AXUIElement: Int] = [:]

        init(elements: [AXUIElement], frames: [AXUIElement: CGRect]) {
            self.elements = elements
            self.frames = frames
        }

        func observe(members: [AXUIElement], quartz: [DesktopScene.QuartzWindow]) -> PublicWindowRead {
            PublicWindowRead(members: Set(members), quartz: quartz, readWindows: readWindows,
                             readDetails: readDetails, readFrame: readFrame)
        }

        func readWindows() -> [AXUIElement] {
            listReads += 1
            return elements
        }

        private func readDetails(_ element: AXUIElement) -> WindowOperations.Details? {
            detailsReads[element, default: 0] += 1
            guard let frame = frames[element], !ineligible.contains(element) else { return nil }
            return .init(frame: frame, minimumSize: .zero)
        }

        func readFrame(_ element: AXUIElement) -> CGRect? {
            frameReads[element, default: 0] += 1
            return frames[element]
        }
    }
}
