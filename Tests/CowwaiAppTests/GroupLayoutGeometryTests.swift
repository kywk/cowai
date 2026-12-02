import CoreGraphics
import CowwaiCore
import CowwaiTiling
import Testing
@testable import CowwaiApp

struct GroupLayoutGeometryTests {
    private let first = WindowID(processID: 42, token: "first")
    private let second = WindowID(processID: 42, token: "second")
    private let area = CGRect(x: -1000, y: 44, width: 1000, height: 800)

    @Test func keepsTheFirstShareOnEitherSplitAxis() throws {
        let leftRight = GroupLayoutGeometry.split([first, second], direction: .leftRight, firstShare: 0.6)
        let topBottom = GroupLayoutGeometry.split([first, second], direction: .topBottom, firstShare: 0.6)
        let left = GroupLayoutGeometry.placements(leftRight, in: area)[0].1
        let top = GroupLayoutGeometry.placements(topBottom, in: area)[0].1

        #expect(left == CGRect(x: -1000, y: 44, width: 600, height: 800))
        #expect(top == CGRect(x: -1000, y: 364, width: 1000, height: 480))
        #expect(GroupLayoutGeometry.capture(GroupLayoutGeometry.placements(leftRight, in: area), in: area) == leftRight)
        #expect(GroupLayoutGeometry.capture(GroupLayoutGeometry.placements(topBottom, in: area), in: area) == topBottom)
    }

    @Test func capturesPanesWithGapsAndRejectsOverlaps() throws {
        let left = CGRect(x: -990, y: 100, width: 460, height: 600)
        let right = CGRect(x: -500, y: 100, width: 480, height: 600)
        let tree = try #require(GroupLayoutGeometry.capture([(first, left), (second, right)], in: area))
        let replay = Dictionary(uniqueKeysWithValues: GroupLayoutGeometry.placements(tree, in: area))

        #expect(replay[first] == left)
        #expect(replay[second] == right)
        #expect(GroupLayoutGeometry.capture([(first, left), (second, right.offsetBy(dx: -50, dy: 0))], in: area) == nil)
    }

    @Test func adjustsAChildDividerWithoutFillingAnEmptyPane() throws {
        let panes = GroupLayoutGeometry.split([first, second], direction: .leftRight)
        let tree = SplitTree.split(direction: .topBottom, ratio: 0.5, first: .pane(nil), second: panes)
        let original = Dictionary(uniqueKeysWithValues: GroupLayoutGeometry.placements(tree, in: area))
        let divider = TilingDivider(orientation: .vertical,
            leading: TilingWindow(id: first, frame: try #require(original[first])),
            trailing: TilingWindow(id: second, frame: try #require(original[second])))
        let proposal = try #require(TilingGeometry.dividerLayout(for: divider, position: -400))
        let updated = try #require(GroupLayoutGeometry.updatingDivider(in: tree, saved: nil, bindings: [:],
                                                        divider: divider, layout: proposal, in: area))
        let replay = Dictionary(uniqueKeysWithValues: GroupLayoutGeometry.placements(updated.live, in: area))

        #expect(replay[first] == CGRect(x: -1000, y: 44, width: 600, height: 400))
        #expect(replay[second] == CGRect(x: -400, y: 44, width: 400, height: 400))
        #expect(GroupLayoutGeometry.panes(updated.live, in: area).first?.frame == CGRect(x: -1000, y: 444, width: 1000, height: 400))
    }

    @Test func detectsOverlapBetweenFrames() {
        let left = CGRect(x: 0, y: 0, width: 500, height: 800)
        let rightAdjacent = CGRect(x: 500, y: 0, width: 500, height: 800)
        let rightOverlapping = CGRect(x: 450, y: 0, width: 500, height: 800)

        #expect(!GroupLayoutGeometry.hasOverlap([left, rightAdjacent]))
        #expect(GroupLayoutGeometry.hasOverlap([left, rightOverlapping]))
    }
}
