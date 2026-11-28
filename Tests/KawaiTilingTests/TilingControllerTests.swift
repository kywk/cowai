import CoreGraphics
import XCTest
import KawaiTiling

final class TilingControllerTests: XCTestCase {
    @MainActor
    func testRestoreKeepsFirstFrameAcrossActionsAndFailedWrites() {
        let windowID = AnyHashable(1)
        let area = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let initial = CGRect(x: 100, y: 200, width: 400, height: 300)
        var current = initial
        var canWrite = true
        var changes: [TilingChange] = []
        let controller = TilingController(
            focusedWindow: { TilingWindow(id: windowID, frame: current) },
            dragTarget: { _ in nil },
            setFrame: { id, frame in
                guard id == windowID, canWrite else { return nil }
                current = frame
                return current
            },
            didApply: { changes.append($0) },
            displays: { [TilingDisplay(id: 1, frame: area, visibleFrame: area)] }
        )

        XCTAssertEqual(controller.perform(.half(.left)), CGRect(x: 0, y: 0, width: 500, height: 800))
        XCTAssertEqual(controller.perform(.maximize), area)
        canWrite = false
        XCTAssertNil(controller.perform(.restore))
        XCTAssertEqual(current, area)
        canWrite = true
        XCTAssertEqual(controller.perform(.restore), initial)
        XCTAssertEqual(changes.last, .window(id: windowID, frame: initial))
        XCTAssertEqual(changes.count, 3)
        XCTAssertNil(controller.perform(.restore))
    }

    @MainActor
    func testDividerUsesReadBackMinimumAndRestoresBothFramesOnFailure() throws {
        let leftID = AnyHashable(1)
        let rightID = AnyHashable(2)
        let left = CGRect(x: 0, y: 30, width: 500, height: 700)
        let right = CGRect(x: 500, y: 30, width: 500, height: 700)
        var frames = [leftID: left, rightID: right]
        var failingRequest: CGRect?
        var changes: [TilingChange] = []
        let controller = TilingController(
            focusedWindow: { nil },
            dragTarget: { _ in nil },
            setFrame: { id, request in
                if id == rightID && request == failingRequest {
                    frames[id] = request.offsetBy(dx: 20, dy: 0)
                    return nil
                }
                var actual = request
                if id == rightID { actual.size.width = max(260, request.width) }
                frames[id] = actual
                return actual
            },
            didApply: { changes.append($0) }
        )
        let divider = TilingDivider(orientation: .vertical, leading: TilingWindow(id: leftID, frame: left),
                                    trailing: TilingWindow(id: rightID, frame: right))
        let applied = try XCTUnwrap(controller.adjustDivider(divider, to: 950))
        XCTAssertEqual(applied.position, 740)
        XCTAssertEqual(applied.fraction, 0.74)
        XCTAssertEqual(applied.leadingFrame.maxX, applied.trailingFrame.minX)
        XCTAssertEqual(applied.trailingFrame.maxX, right.maxX)
        XCTAssertEqual(frames[leftID], applied.leadingFrame)
        XCTAssertEqual(frames[rightID], applied.trailingFrame)
        XCTAssertEqual(changes, [.divider(divider, layout: applied)])

        let current = TilingDivider(orientation: .vertical,
                                    leading: TilingWindow(id: leftID, frame: applied.leadingFrame),
                                    trailing: TilingWindow(id: rightID, frame: applied.trailingFrame))
        failingRequest = CGRect(x: 400, y: 30, width: 600, height: 700)
        XCTAssertNil(controller.adjustDivider(current, to: 400))
        XCTAssertEqual(frames[leftID], applied.leadingFrame)
        XCTAssertEqual(frames[rightID], applied.trailingFrame)
        XCTAssertEqual(changes.count, 1)
    }
}
