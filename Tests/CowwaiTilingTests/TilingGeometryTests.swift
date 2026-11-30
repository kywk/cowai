import CoreGraphics
import Testing
@testable import CowwaiTiling

struct TilingGeometryTests {
    private let display = TilingDisplay(id: 1, frame: CGRect(x: -1200, y: -20, width: 1200, height: 950),
                                       visibleFrame: CGRect(x: -1180, y: 0, width: 1170, height: 900))
    private let window = TilingWindow(id: 1, frame: CGRect(x: -900, y: 180, width: 400, height: 300))

    @Test func testFractionsAndCornersUseVisibleFrame() {
        let placements: [(TilingAction, CGRect)] = [
            (.half(.left), CGRect(x: -1180, y: 0, width: 585, height: 900)),
            (.half(.right), CGRect(x: -595, y: 0, width: 585, height: 900)),
            (.half(.bottom), CGRect(x: -1180, y: 0, width: 1170, height: 450)),
            (.half(.top), CGRect(x: -1180, y: 450, width: 1170, height: 450)),
            (.quarter(.bottomLeft), CGRect(x: -1180, y: 0, width: 585, height: 450)),
            (.quarter(.bottomRight), CGRect(x: -595, y: 0, width: 585, height: 450)),
            (.quarter(.topLeft), CGRect(x: -1180, y: 450, width: 585, height: 450)),
            (.quarter(.topRight), CGRect(x: -595, y: 450, width: 585, height: 450)),
            (.third(.left), CGRect(x: -1180, y: 0, width: 390, height: 900)),
            (.third(.right), CGRect(x: -400, y: 0, width: 390, height: 900)),
            (.third(.bottom), CGRect(x: -1180, y: 0, width: 1170, height: 300)),
            (.third(.top), CGRect(x: -1180, y: 600, width: 1170, height: 300)),
            (.middleThird(along: .x), CGRect(x: -790, y: 0, width: 390, height: 900)),
            (.middleThird(along: .y), CGRect(x: -1180, y: 300, width: 1170, height: 300)),
            (.twoThirds(.left), CGRect(x: -1180, y: 0, width: 780, height: 900)),
            (.twoThirds(.right), CGRect(x: -790, y: 0, width: 780, height: 900)),
            (.twoThirds(.bottom), CGRect(x: -1180, y: 0, width: 1170, height: 600)),
            (.twoThirds(.top), CGRect(x: -1180, y: 300, width: 1170, height: 600)),
        ]

        for (action, expected) in placements {
            #expect(TilingGeometry.frame(for: action, window: window, displays: [display]) == expected, "\(action)")
        }
    }

    @Test func testCenterMaximizeRestoreAndMinimumSize() {
        #expect(TilingGeometry.frame(for: .center, window: window, displays: [display]) == CGRect(x: -795, y: 300, width: 400, height: 300))
        #expect(TilingGeometry.frame(for: .maximize, window: window, displays: [display]) == display.visibleFrame)
        #expect(TilingGeometry.frame(for: .restore, window: window, displays: [display]) == nil)
        #expect(TilingGeometry.frame(for: .restore, window: window, displays: [], restoreFrame: window.frame) == window.frame)

        let large = TilingWindow(id: window.id, frame: window.frame, minimumSize: CGSize(width: 700, height: 500))
        #expect(TilingGeometry.frame(for: .quarter(.topRight), window: large, displays: [display]) == CGRect(x: -710, y: 400, width: 700, height: 500))
        let oversized = TilingWindow(id: window.id, frame: window.frame, minimumSize: CGSize(width: 1200, height: 500))
        #expect(TilingGeometry.frame(for: .maximize, window: oversized, displays: [display]) == nil)
    }

    @Test func testMoveSelectsDirectionalNeighborAndFitsItsWorkArea() {
        let source = TilingDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1200, height: 900),
                                   visibleFrame: CGRect(x: 0, y: 40, width: 1200, height: 840))
        let right = TilingDisplay(id: 2, frame: CGRect(x: 1200, y: -300, width: 800, height: 900),
                                  visibleFrame: CGRect(x: 1220, y: -300, width: 780, height: 870))
        let topFrame = CGRect(x: 0, y: 900, width: 1200, height: 900)
        let top = TilingDisplay(id: 3, frame: topFrame, visibleFrame: topFrame)
        let diagonalFrame = CGRect(x: 1200, y: 950, width: 1200, height: 900)
        let diagonal = TilingDisplay(id: 4, frame: diagonalFrame, visibleFrame: diagonalFrame)
        let displays = [diagonal, right, top, source]
        let window = TilingWindow(id: 1, frame: CGRect(x: 400, y: 260, width: 400, height: 400))

        #expect(TilingGeometry.frame(for: .moveToAdjacentDisplay(.right), window: window, displays: displays) == CGRect(x: 1410, y: -65, width: 400, height: 400))
        #expect(TilingGeometry.frame(for: .moveToAdjacentDisplay(.top), window: window, displays: displays) == CGRect(x: 400, y: 1150, width: 400, height: 400))
        #expect(TilingGeometry.frame(for: .moveToAdjacentDisplay(.left), window: window, displays: displays) == nil)

        let fullSize = TilingWindow(id: 2, frame: source.visibleFrame)
        #expect(TilingGeometry.frame(for: .moveToAdjacentDisplay(.right), window: fullSize, displays: displays) == CGRect(x: 1220, y: -285, width: 780, height: 840))

        let straddling = TilingWindow(id: 3, frame: CGRect(x: 1150, y: 120, width: 250, height: 300))
        #expect(TilingGeometry.frame(for: .maximize, window: straddling, displays: displays) == right.visibleFrame)
    }

    @Test func testSnapPreviewsPhysicalEdgesAndCancelsWhenLeaving() {
        let displays = [display]
        let corner = CGPoint(x: -1200, y: 930)
        let edge = CGPoint(x: -1198, y: 300)
        let inside = CGPoint(x: -600, y: 450)
        let cornerFrame = CGRect(x: -1180, y: 450, width: 585, height: 450)
        let edgeFrame = CGRect(x: -1180, y: 0, width: 585, height: 900)
        #expect(TilingGeometry.snapFrame(at: corner, displays: displays) == cornerFrame)
        #expect(TilingGeometry.snapFrame(at: edge, displays: displays) == edgeFrame)
        #expect(TilingGeometry.snapFrame(at: CGPoint(x: 20, y: 300), displays: displays) == nil)

        var drag = TilingDragSession(target: .move(window), origin: inside)
        #expect(drag.drop(at: corner, displays: displays, edgeDistance: 16) == nil)
        drag.update(at: corner, displays: displays, edgeDistance: 16)
        #expect(drag.preview == .snap(window, cornerFrame))
        #expect(drag.drop(at: corner, displays: displays, edgeDistance: 16) == drag.preview)
        #expect(drag.drop(at: edge, displays: displays, edgeDistance: 16) == nil)
        drag.update(at: inside, displays: displays, edgeDistance: 16)
        #expect(drag.preview == nil)
        #expect(drag.drop(at: inside, displays: displays, edgeDistance: 16) == nil)
    }

    @Test func testHorizontalDividerClampsBothMinimumsAndPreservesOuterEdges() throws {
        let bottom = TilingWindow(id: 1, frame: CGRect(x: -600, y: -900, width: 600, height: 450),
                                  minimumSize: CGSize(width: 100, height: 300))
        let top = TilingWindow(id: 2, frame: CGRect(x: -600, y: -450, width: 600, height: 450),
                               minimumSize: CGSize(width: 100, height: 200))
        let divider = TilingDivider(orientation: .horizontal, leading: bottom, trailing: top)

        let lower = try #require(TilingGeometry.dividerLayout(for: divider, position: -800))
        #expect(lower.position == -600)
        #expect(lower.leadingFrame.minY == -900)
        #expect(lower.leadingFrame.maxY == lower.trailingFrame.minY)
        #expect(lower.trailingFrame.maxY == 0)
        #expect(abs(lower.fraction - 1.0 / 3.0) < 1e-12)

        let upper = try #require(TilingGeometry.dividerLayout(for: divider, position: -80))
        #expect(upper.position == -200)
        #expect(upper.trailingFrame.height == 200)
        #expect(upper.trailingFrame.width == top.frame.width)
        #expect(TilingGeometry.dividerLayout(for: TilingDivider(orientation: .horizontal, leading: top, trailing: bottom),
                                                 position: -500) == nil)

        let origin = CGPoint(x: -450, y: -445)
        let release = CGPoint(x: -450, y: -345)
        var drag = TilingDragSession(target: .divider(divider), origin: origin)
        drag.update(at: release, displays: [], edgeDistance: 16)
        let displaced = try #require(TilingGeometry.dividerLayout(for: divider, position: -350))
        #expect(drag.drop(at: release, displays: [], edgeDistance: 16) == .divider(divider, displaced))
    }
}
