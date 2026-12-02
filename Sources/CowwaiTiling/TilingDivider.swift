import CoreGraphics

public struct TilingDivider: Equatable {
    public enum Orientation: Equatable {
        /// A line between left and right panes, moved along x.
        case vertical
        /// A line between bottom and top panes, moved along y.
        case horizontal

        var axis: TilingAxis { self == .vertical ? .x : .y }
    }

    public let orientation: Orientation
    /// The left or bottom pane.
    public let leading: TilingWindow
    /// The right or top pane.
    public let trailing: TilingWindow

    public init(orientation: Orientation, leading: TilingWindow, trailing: TilingWindow) {
        self.orientation = orientation
        self.leading = leading
        self.trailing = trailing
    }
}

public struct TilingDividerLayout: Equatable {
    public let leadingFrame: CGRect
    public let trailingFrame: CGRect
    /// The x or y coordinate of the shared edge in global AppKit points.
    public let position: CGFloat
    /// The leading pane's share of the total span along the adjustment axis.
    public let fraction: CGFloat

    func frame(for side: TilingDividerGeometry.Side) -> CGRect {
        side == .leading ? leadingFrame : trailingFrame
    }
}

/// Host operations for one divider gesture. Reads and writes must revalidate the original site.
public struct TilingDividerPlacement {
    let isCurrent: @MainActor () -> Bool
    let readFrames: @MainActor () -> [AnyHashable: CGRect]
    let setFrame: @MainActor (AnyHashable, CGRect) -> CGRect?
    let commit: @MainActor (TilingDividerLayout) -> Bool
    let didReject: @MainActor (_ framesRestored: Bool) -> Void

    public init(isCurrent: @escaping @MainActor () -> Bool = { true },
                readFrames: @escaping @MainActor () -> [AnyHashable: CGRect],
                setFrame: @escaping @MainActor (AnyHashable, CGRect) -> CGRect?,
                commit: @escaping @MainActor (TilingDividerLayout) -> Bool = { _ in true },
                didReject: @escaping @MainActor (Bool) -> Void = { _ in }) {
        self.isCurrent = isCurrent
        self.readFrames = readFrames
        self.setFrame = setFrame
        self.commit = commit
        self.didReject = didReject
    }
}

extension TilingGeometry {
    /// Calculates a split for two adjacent panes with matching perpendicular spans.
    public static func dividerLayout(for divider: TilingDivider, position: CGFloat) -> TilingDividerLayout? {
        TilingDividerGeometry(divider)?.layout(at: position)
    }
}

struct TilingDividerGeometry {
    enum Side {
        case leading, trailing

        var opposite: Side { self == .leading ? .trailing : .leading }
    }

    static let tolerance: CGFloat = 1

    let divider: TilingDivider
    let axis: TilingAxis
    let originalPosition: CGFloat
    private let outerSpan: ClosedRange<CGFloat>
    private let allowedPositions: ClosedRange<CGFloat>

    init?(_ divider: TilingDivider) {
        let leading = divider.leading
        let trailing = divider.trailing
        guard leading.id != trailing.id, leading.frame.isTilingFrame, trailing.frame.isTilingFrame else { return nil }

        let axis = divider.orientation.axis
        let first = axis.span(of: leading.frame)
        let second = axis.span(of: trailing.frame)
        let firstCross = axis.perpendicular.span(of: leading.frame)
        let secondCross = axis.perpendicular.span(of: trailing.frame)
        // Allow one point of round-off when identifying a shared edge.
        guard abs(first.upperBound - second.lowerBound) <= Self.tolerance,
              abs(firstCross.lowerBound - secondCross.lowerBound) <= Self.tolerance,
              abs(firstCross.upperBound - secondCross.upperBound) <= Self.tolerance else { return nil }

        let firstMinimum = axis.length(of: leading.minimumSize)
        let secondMinimum = axis.length(of: trailing.minimumSize)
        guard firstMinimum.isFinite, secondMinimum.isFinite else { return nil }
        let lower = first.lowerBound + max(1, firstMinimum)
        let upper = second.upperBound - max(1, secondMinimum)
        guard lower <= upper else { return nil }

        self.divider = divider
        self.axis = axis
        self.originalPosition = (first.upperBound + second.lowerBound) / 2
        self.outerSpan = first.lowerBound...second.upperBound
        self.allowedPositions = lower...upper
    }

    func window(on side: Side) -> TilingWindow {
        side == .leading ? divider.leading : divider.trailing
    }

    func layout(at position: CGFloat) -> TilingDividerLayout? {
        guard position.isFinite else { return nil }
        let seam = min(max(position, allowedPositions.lowerBound), allowedPositions.upperBound)
        let leading = axis.replacingSpan(in: divider.leading.frame, with: outerSpan.lowerBound...seam)
        let trailing = axis.replacingSpan(in: divider.trailing.frame, with: seam...outerSpan.upperBound)
        return TilingDividerLayout(leadingFrame: leading, trailingFrame: trailing, position: seam,
                                   fraction: (seam - outerSpan.lowerBound) / (outerSpan.upperBound - outerSpan.lowerBound))
    }

    func layout(fitting actualFrame: CGRect, on side: Side) -> TilingDividerLayout? {
        let size = axis.length(of: actualFrame.size)
        return layout(at: side == .leading ? outerSpan.lowerBound + size : outerSpan.upperBound - size)
    }

    func appliedLayout(leading: CGRect, trailing: CGRect) -> TilingDividerLayout? {
        guard leading.isTilingFrame, trailing.isTilingFrame else { return nil }
        let first = axis.span(of: leading)
        let second = axis.span(of: trailing)
        let seam = (first.upperBound + second.lowerBound) / 2
        guard abs(first.upperBound - second.lowerBound) <= Self.tolerance,
              let expected = layout(at: seam),
              leading.matchesTilingFrame(expected.leadingFrame, tolerance: Self.tolerance),
              trailing.matchesTilingFrame(expected.trailingFrame, tolerance: Self.tolerance) else { return nil }
        return TilingDividerLayout(leadingFrame: leading, trailingFrame: trailing, position: seam,
                                   fraction: (seam - first.lowerBound) / (second.upperBound - first.lowerBound))
    }
}
