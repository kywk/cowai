import CoreGraphics
import Testing
import KawaiTiling

struct TilingControllerTests {
    @MainActor
    @Test func testRestoreKeepsFirstFrameAcrossActionsAndFailedWrites() {
        let area = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let initial = CGRect(x: 100, y: 200, width: 400, height: 300)
        var current = initial
        var canWrite = true
        var changes: [TilingChange] = []
        let controller = TilingController(
            focusedWindow: { TilingWindow(id: 1, frame: current) },
            dragTarget: { _ in nil },
            setFrame: { id, frame in
                guard id == AnyHashable(1), canWrite else { return nil }
                current = frame
                return current
            },
            didApply: { changes.append($0) },
            displays: { [TilingDisplay(id: 1, frame: area, visibleFrame: area)] }
        )

        #expect(controller.perform(.half(.left)) == CGRect(x: 0, y: 0, width: 500, height: 800))
        #expect(controller.perform(.maximize) == area)
        canWrite = false
        #expect(controller.perform(.restore) == nil)
        #expect(current == area)
        canWrite = true
        #expect(controller.perform(.restore) == initial)
        #expect(changes.last == .window(id: 1, frame: initial))
        #expect(changes.count == 3)
        #expect(controller.perform(.restore) == nil)
    }

    @MainActor
    @Test func testDividerUsesReadBackMinimumAndRestoresBothFramesOnFailure() throws {
        let left = CGRect(x: 0, y: 30, width: 500, height: 700)
        let right = CGRect(x: 500, y: 30, width: 500, height: 700)
        var frames: [AnyHashable: CGRect] = [1: left, 2: right]
        var failingRequest: CGRect?
        var changes: [TilingChange] = []
        let controller = TilingController(
            focusedWindow: { nil },
            dragTarget: { _ in nil },
            setFrame: { id, request in
                if id == AnyHashable(2) && request == failingRequest { return nil }
                var actual = request
                if id == AnyHashable(2) { actual.size.width = max(260, request.width) }
                frames[id] = actual
                return actual
            },
            didApply: { changes.append($0) }
        )
        let divider = TilingDivider(orientation: .vertical, leading: TilingWindow(id: 1, frame: left),
                                    trailing: TilingWindow(id: 2, frame: right))
        let applied = try #require(controller.adjustDivider(divider, to: 950))
        #expect(applied.position == 740)
        #expect(applied.fraction == 0.74)
        #expect(applied.leadingFrame.maxX == applied.trailingFrame.minX)
        #expect(applied.trailingFrame.maxX == right.maxX)
        #expect(frames[1] == applied.leadingFrame)
        #expect(frames[2] == applied.trailingFrame)
        #expect(changes == [.divider(divider, layout: applied)])

        let current = TilingDivider(orientation: .vertical,
                                    leading: TilingWindow(id: 1, frame: applied.leadingFrame),
                                    trailing: TilingWindow(id: 2, frame: applied.trailingFrame))
        failingRequest = CGRect(x: 400, y: 30, width: 600, height: 700)
        #expect(controller.adjustDivider(current, to: 400) == nil)
        #expect(frames[1] == applied.leadingFrame)
        #expect(frames[2] == applied.trailingFrame)
        #expect(changes.count == 1)
    }
}
