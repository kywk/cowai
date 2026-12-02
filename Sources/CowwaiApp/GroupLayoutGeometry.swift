import CoreGraphics
import CowwaiCore
import CowwaiRecovery
import CowwaiTiling
import Foundation

enum GroupLayoutGeometry {
    private static let tolerance: CGFloat = 1

    static func placements(_ tree: SplitTree, in area: CGRect) -> [(WindowID, CGRect)] {
        panes(tree, in: area).compactMap { pane in pane.member.map { ($0, pane.frame) } }
    }

    static func panes(_ tree: SplitTree, in area: CGRect) -> [(member: WindowID?, frame: CGRect)] {
        switch tree {
        case .pane(let member):
            return [(member, area)]
        case .split(let direction, let ratio, let first, let second):
            let (firstArea, secondArea) = splitAreas(area, direction: direction, ratio: ratio)
            return panes(first, in: firstArea) + panes(second, in: secondArea)
        }
    }

    static func panes(_ tree: SavedSplitTree, in area: CGRect) -> [(member: UUID?, frame: CGRect)] {
        switch tree {
        case .pane(let member):
            return [(member, area)]
        case .split(let direction, let ratio, let first, let second):
            let (firstArea, secondArea) = splitAreas(area, direction: direction == .leftRight ? .leftRight : .topBottom,
                                                    ratio: ratio)
            return panes(first, in: firstArea) + panes(second, in: secondArea)
        }
    }

    /// Returns true if any two frames overlap by more than the edge tolerance.
    static func hasOverlap(_ frames: [CGRect]) -> Bool {
        for i in frames.indices {
            for j in frames.indices where j > i {
                let overlap = frames[i].intersection(frames[j])
                if !overlap.isNull, overlap.width > tolerance, overlap.height > tolerance {
                    return true
                }
            }
        }
        return false
    }

    /// Captures rectangular panes and gaps within the display's work area.
    static func capture(_ frames: [(WindowID, CGRect)], in area: CGRect) -> SplitTree? {
        guard Set(frames.map(\.0)).count == frames.count, !hasOverlap(frames.map(\.1)) else { return nil }
        for (_, frame) in frames {
            guard !frame.isEmpty, area.insetBy(dx: -tolerance, dy: -tolerance).contains(frame) else { return nil }
        }
        return partition(frames, in: area, empty: .pane(nil), pane: { .pane($0) }, split: SplitTree.split)
    }

    static func split(_ windows: [WindowID], direction: SplitDirection, firstShare: Double? = nil) -> SplitTree {
        guard let first = windows.first else { return .pane(nil) }
        guard windows.count > 1 else { return .pane(first) }
        return .split(direction: direction, ratio: firstShare ?? 1 / Double(windows.count), first: .pane(first),
                      second: split(Array(windows.dropFirst()), direction: direction))
    }

    /// Rebuilds the same leaves, including explicit gaps and saved members without a current window ID.
    static func updatingDivider(in tree: SplitTree, saved: SavedSplitTree?, bindings: [WindowID: UUID],
                                divider: TilingDivider, layout: TilingDividerLayout,
                                in area: CGRect) -> (live: SplitTree, saved: SavedSplitTree)? {
        let original = panes(tree, in: area)
        guard let leading = divider.leading.id.base as? WindowID, let trailing = divider.trailing.id.base as? WindowID,
              let first = original.first(where: { $0.member == leading })?.frame,
              let second = original.first(where: { $0.member == trailing })?.frame else { return nil }
        let projected = TilingDivider(orientation: divider.orientation, leading: TilingWindow(id: leading, frame: first),
                                      trailing: TilingWindow(id: trailing, frame: second))
        guard let expected = TilingGeometry.dividerLayout(for: projected, position: layout.position),
              layout.leadingFrame.matches(expected.leadingFrame, tolerance: tolerance),
              layout.trailingFrame.matches(expected.trailingFrame, tolerance: tolerance) else { return nil }

        let persisted = saved.map { panes($0, in: area) }
        guard persisted.map({ $0.count == original.count }) ?? true else { return nil }
        typealias PaneMembers = (live: WindowID?, saved: UUID?)
        let committed = [leading: layout.leadingFrame, trailing: layout.trailingFrame]
        var frames: [(PaneMembers, CGRect)] = []
        for (member, originalFrame) in original {
            let bound = member.flatMap { bindings[$0] }
            var savedMember = bound
            if let persisted {
                guard let pane = persisted.first(where: { $0.frame == originalFrame }),
                      member == nil || pane.member == nil || pane.member == bound else { return nil }
                savedMember = pane.member ?? bound
            }
            frames.append(((member, savedMember), member.flatMap { committed[$0] } ?? originalFrame))
        }
        guard frames.allSatisfy({ !$0.1.isEmpty }), !hasOverlap(frames.map(\.1)) else { return nil }

        return partition(frames, in: area, empty: nil, pane: {
            (live: SplitTree.pane($0.live), saved: SavedSplitTree.pane($0.saved))
        }) {
            direction, ratio, first, second in
            (SplitTree.split(direction: direction, ratio: ratio, first: first.live, second: second.live),
             SavedSplitTree.split(direction: direction == .leftRight ? .leftRight : .topBottom,
                                  ratio: ratio, first: first.saved, second: second.saved))
        }
    }

    private static func splitAreas(_ area: CGRect, direction: SplitDirection, ratio: Double) -> (CGRect, CGRect) {
        let axis = Axis(direction)
        let extent = (axis.length(of: area) * ratio).rounded()
        let seam = direction == .leftRight ? area.minX + extent : area.maxY - extent
        let (lower, upper) = axis.divide(area, at: seam)
        return direction == .leftRight ? (lower, upper) : (upper, lower)
    }

    private static func partition<Member, Tree>(_ frames: [(Member, CGRect)], in area: CGRect, empty: Tree?,
                                                pane: (Member) -> Tree,
                                                split: (SplitDirection, Double, Tree, Tree) -> Tree) -> Tree? {
        guard let (member, frame) = frames.first else { return empty }
        // Use the same rounded regions as projection and verify every leaf against its input frame.
        if frames.count == 1, frame.matches(area, tolerance: tolerance) { return pane(member) }

        for axis in [Axis.x, .y] {
            let low = axis.minimum(of: area)
            let high = axis.maximum(of: area)
            let direction: SplitDirection = axis == .x ? .leftRight : .topBottom
            let edges = Set(frames.flatMap { [axis.minimum(of: $0.1), axis.maximum(of: $0.1)] }).sorted()
            for edge in edges where edge > low && edge < high {
                let ratio = axis == .x ? (edge - low) / (high - low) : (high - edge) / (high - low)
                let (firstArea, secondArea) = splitAreas(area, direction: direction, ratio: ratio)
                let lower = axis == .x ? firstArea : secondArea
                let seam = axis.maximum(of: lower)
                guard seam > low, seam < high else { continue }
                let before = frames.filter { axis.midpoint(of: $0.1) < seam }
                let after = frames.filter { axis.midpoint(of: $0.1) >= seam }
                guard before.allSatisfy({ axis.maximum(of: $0.1) <= seam + tolerance }),
                      after.allSatisfy({ axis.minimum(of: $0.1) >= seam - tolerance }) else { continue }
                let (first, second) = axis == .x ? (before, after) : (after, before)
                guard empty != nil || (!first.isEmpty && !second.isEmpty),
                      let a = partition(first, in: firstArea, empty: empty, pane: pane, split: split),
                      let b = partition(second, in: secondArea, empty: empty, pane: pane, split: split) else { continue }
                return split(direction, ratio, a, b)
            }
        }
        return nil
    }

    private enum Axis {
        case x, y

        init(_ direction: SplitDirection) { self = direction == .leftRight ? .x : .y }

        func minimum(of frame: CGRect) -> CGFloat { self == .x ? frame.minX : frame.minY }
        func maximum(of frame: CGRect) -> CGFloat { self == .x ? frame.maxX : frame.maxY }
        func midpoint(of frame: CGRect) -> CGFloat { self == .x ? frame.midX : frame.midY }
        func length(of frame: CGRect) -> CGFloat { self == .x ? frame.width : frame.height }

        func divide(_ area: CGRect, at seam: CGFloat) -> (CGRect, CGRect) {
            switch self {
            case .x:
                return (CGRect(x: area.minX, y: area.minY, width: seam - area.minX, height: area.height),
                        CGRect(x: seam, y: area.minY, width: area.maxX - seam, height: area.height))
            case .y:
                return (CGRect(x: area.minX, y: area.minY, width: area.width, height: seam - area.minY),
                        CGRect(x: area.minX, y: seam, width: area.width, height: area.maxY - seam))
            }
        }
    }
}
