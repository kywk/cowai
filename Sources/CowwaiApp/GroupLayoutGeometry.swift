import CoreGraphics
import CowwaiCore

enum GroupLayoutGeometry {
    private static let tolerance: CGFloat = 1

    static func placements(_ tree: SplitTree, in area: CGRect) -> [(WindowID, CGRect)] {
        switch tree {
        case .pane(let member):
            return member.map { [($0, area)] } ?? []
        case .split(let direction, let ratio, let first, let second):
            let axis = Axis(direction)
            let extent = (axis.length(of: area) * ratio).rounded()
            let share = direction == .leftRight ? area.minX + extent : area.maxY - extent
            let (lower, upper) = axis.divide(area, at: share)
            let (firstArea, secondArea) = direction == .leftRight ? (lower, upper) : (upper, lower)
            return placements(first, in: firstArea) + placements(second, in: secondArea)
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
        for (_, frame) in frames {
            guard !frame.isEmpty, area.insetBy(dx: -tolerance, dy: -tolerance).contains(frame) else { return nil }
        }
        return partition(frames, in: area)
    }

    static func split(_ windows: [WindowID], direction: SplitDirection, firstShare: Double? = nil) -> SplitTree {
        guard let first = windows.first else { return .pane(nil) }
        guard windows.count > 1 else { return .pane(first) }
        return .split(direction: direction, ratio: firstShare ?? 1 / Double(windows.count), first: .pane(first),
                      second: split(Array(windows.dropFirst()), direction: direction))
    }

    static func updatingDivider(in tree: SplitTree, direction: SplitDirection,
                                first: WindowID, second: WindowID, ratio: Double) -> SplitTree {
        guard case .split(let oldDirection, let oldRatio, let left, let right) = tree else { return tree }
        if oldDirection == direction, left == .pane(first), right == .pane(second) {
            return .split(direction: direction, ratio: ratio, first: left, second: right)
        }
        return .split(direction: oldDirection, ratio: oldRatio,
                      first: updatingDivider(in: left, direction: direction, first: first, second: second, ratio: ratio),
                      second: updatingDivider(in: right, direction: direction, first: first, second: second, ratio: ratio))
    }

    private static func partition(_ frames: [(WindowID, CGRect)], in area: CGRect) -> SplitTree? {
        guard let (member, frame) = frames.first else { return .pane(nil) }
        if frames.count == 1, frame.matches(area, tolerance: tolerance) { return .pane(member) }

        for axis in [Axis.x, .y] {
            let low = axis.minimum(of: area)
            let high = axis.maximum(of: area)
            let seams = Set(frames.flatMap { [axis.minimum(of: $0.1), axis.maximum(of: $0.1)] }).sorted()
            for seam in seams where seam > low + tolerance && seam < high - tolerance {
                let before = frames.filter { axis.maximum(of: $0.1) <= seam + tolerance }
                let after = frames.filter { axis.minimum(of: $0.1) >= seam - tolerance }
                guard Set(before.map(\.0) + after.map(\.0)).count == frames.count,
                      before.count + after.count == frames.count else { continue }
                let (lower, upper) = axis.divide(area, at: seam)
                guard let a = partition(before, in: lower), let b = partition(after, in: upper) else { return nil }
                let ratio = (seam - low) / (high - low)
                return axis == .x ? .split(direction: .leftRight, ratio: ratio, first: a, second: b)
                    : .split(direction: .topBottom, ratio: 1 - ratio, first: b, second: a)
            }
        }
        return nil
    }

    private enum Axis {
        case x, y

        init(_ direction: SplitDirection) { self = direction == .leftRight ? .x : .y }

        func minimum(of frame: CGRect) -> CGFloat { self == .x ? frame.minX : frame.minY }
        func maximum(of frame: CGRect) -> CGFloat { self == .x ? frame.maxX : frame.maxY }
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
