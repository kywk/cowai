import CoreGraphics

public enum TilingEdge: CaseIterable, Hashable {
    case left, right, bottom, top

    var axis: TilingAxis { self == .left || self == .right ? .x : .y }
    var isLeading: Bool { self == .left || self == .bottom }
}

public enum TilingCorner: CaseIterable, Hashable {
    case bottomLeft, bottomRight, topLeft, topRight

    var edges: (TilingEdge, TilingEdge) {
        switch self {
        case .bottomLeft: (.left, .bottom)
        case .bottomRight: (.right, .bottom)
        case .topLeft: (.left, .top)
        case .topRight: (.right, .top)
        }
    }
}

public enum TilingAction: Equatable {
    case half(TilingEdge)
    case quarter(TilingCorner)
    case third(TilingEdge)
    case middleThird(along: TilingAxis)
    case twoThirds(TilingEdge)
    case center
    case maximize
    case restore
    case moveToAdjacentDisplay(TilingEdge)
}

public struct TilingDisplay: Equatable {
    public let id: UInt32
    /// Full display frame in global AppKit points.
    public let frame: CGRect
    /// Work area in global AppKit points, excluding the Dock and menu bar.
    public let visibleFrame: CGRect

    public init(id: UInt32, frame: CGRect, visibleFrame: CGRect) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame
    }

    var workArea: CGRect? {
        guard frame.isTilingFrame, visibleFrame.isTilingFrame else { return nil }
        let intersection = frame.intersection(visibleFrame)
        return intersection.isTilingFrame ? intersection : nil
    }
}

public struct TilingWindow: Equatable {
    /// An ID that stays unique for the lifetime of the window.
    public let id: AnyHashable
    /// Frame in global AppKit points.
    public let frame: CGRect
    /// Minimum outer frame size in points. Use zero for an unknown dimension.
    public let minimumSize: CGSize

    public init(id: AnyHashable, frame: CGRect, minimumSize: CGSize = .zero) {
        self.id = id
        self.frame = frame
        self.minimumSize = minimumSize
    }
}

public enum TilingGeometry {
    public static func frame(
        for action: TilingAction,
        window: TilingWindow,
        displays: [TilingDisplay],
        restoreFrame: CGRect? = nil
    ) -> CGRect? {
        guard window.frame.isTilingFrame else { return nil }
        if action == .restore {
            return restoreFrame.flatMap { $0.isTilingFrame ? $0 : nil }
        }

        let displays = displays.filter { $0.workArea != nil }
        guard let display = bestDisplay(for: window.frame, among: displays),
              let area = display.workArea else { return nil }

        if case .moveToAdjacentDisplay(let edge) = action {
            guard let destination = adjacentDisplay(to: display, toward: edge, among: displays),
                  let destinationArea = destination.workArea,
                  let size = fittedSize(window.frame.size, minimum: window.minimumSize, in: destinationArea)
            else { return nil }
            let x = transferredOrigin(on: .x, of: window.frame, from: area, to: destinationArea, size: size)
            let y = transferredOrigin(on: .y, of: window.frame, from: area, to: destinationArea, size: size)
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }

        return placement(for: action, size: window.frame.size, minimum: window.minimumSize, in: area)
    }

    /// Physical screen edges snap to halves, and corners snap to quarters.
    public static func snapFrame(
        at point: CGPoint,
        displays: [TilingDisplay],
        minimumSize: CGSize = .zero,
        edgeDistance: CGFloat = 16
    ) -> CGRect? {
        guard edgeDistance.isFinite, edgeDistance >= 0, point.x.isFinite, point.y.isFinite else { return nil }
        let displays = displays.filter { $0.workArea != nil }
        // Quartz can report the inclusive top edge in AppKit coordinates.
        guard let display = displays.first(where: { $0.frame.contains(point) }) ?? displays.first(where: {
            TilingAxis.x.span(of: $0.frame).contains(point.x) && TilingAxis.y.span(of: $0.frame).contains(point.y)
        }), let area = display.workArea else { return nil }

        let screen = display.frame
        let horizontal = nearEdge(point.x, in: screen.minX...screen.maxX, within: edgeDistance, leading: .left, trailing: .right)
        let vertical = nearEdge(point.y, in: screen.minY...screen.maxY, within: edgeDistance, leading: .bottom, trailing: .top)
        let action: TilingAction
        switch (horizontal, vertical) {
        case (.left?, .bottom?): action = .quarter(.bottomLeft)
        case (.right?, .bottom?): action = .quarter(.bottomRight)
        case (.left?, .top?): action = .quarter(.topLeft)
        case (.right?, .top?): action = .quarter(.topRight)
        default:
            guard let edge = horizontal ?? vertical else { return nil }
            action = .half(edge)
        }
        return placement(for: action, size: .zero, minimum: minimumSize, in: area)
    }

    private static func placement(
        for action: TilingAction, size: CGSize, minimum: CGSize, in area: CGRect
    ) -> CGRect? {
        guard let size = fittedSize(size, minimum: minimum, in: area) else { return nil }
        switch action {
        case .half(let edge):
            return slice(area, at: edge, count: 1, of: 2, minimum: minimum)
        case .third(let edge):
            return slice(area, at: edge, count: 1, of: 3, minimum: minimum)
        case .middleThird(let axis):
            let span = axis.span(of: area)
            let length = span.upperBound - span.lowerBound
            let pane = max(length / 3, axis.length(of: minimum))
            let origin = span.lowerBound + (length - pane) / 2
            return axis.replacingSpan(in: area, with: origin...(origin + pane))
        case .twoThirds(let edge):
            return slice(area, at: edge, count: 2, of: 3, minimum: minimum)
        case .quarter(let corner):
            let (horizontal, vertical) = corner.edges
            let half = slice(area, at: horizontal, count: 1, of: 2, minimum: minimum)
            return slice(half, at: vertical, count: 1, of: 2, minimum: minimum)
        case .center:
            return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                          width: size.width, height: size.height)
        case .maximize:
            return area
        case .restore, .moveToAdjacentDisplay:
            return nil
        }
    }

    private static func fittedSize(_ size: CGSize, minimum: CGSize, in area: CGRect) -> CGSize? {
        guard minimum.width.isFinite, minimum.height.isFinite,
              minimum.width <= area.width, minimum.height <= area.height else { return nil }
        return CGSize(width: min(max(size.width, minimum.width), area.width),
                      height: min(max(size.height, minimum.height), area.height))
    }

    private static func slice(
        _ area: CGRect, at edge: TilingEdge, count: Int, of total: Int, minimum: CGSize
    ) -> CGRect {
        let extent = edge.axis.span(of: area)
        let leadingCount = edge.isLeading ? count : total - count
        let seam = extent.lowerBound + (extent.upperBound - extent.lowerBound) * CGFloat(leadingCount) / CGFloat(total)
        let length = max(0, edge.axis.length(of: minimum))
        let span = edge.isLeading
            ? extent.lowerBound...max(seam, extent.lowerBound + length)
            : min(seam, extent.upperBound - length)...extent.upperBound
        return edge.axis.replacingSpan(in: area, with: span)
    }

    private static func nearEdge(
        _ value: CGFloat, in span: ClosedRange<CGFloat>, within distance: CGFloat,
        leading: TilingEdge, trailing: TilingEdge
    ) -> TilingEdge? {
        let toLeading = value - span.lowerBound
        let toTrailing = span.upperBound - value
        guard min(toLeading, toTrailing) <= distance else { return nil }
        return toLeading <= toTrailing ? leading : trailing
    }

    private static func bestDisplay(for window: CGRect, among displays: [TilingDisplay]) -> TilingDisplay? {
        let center = CGPoint(x: window.midX, y: window.midY)
        func priority(_ display: TilingDisplay) -> (CGFloat, Int, CGFloat, UInt32) {
            let overlap = window.intersection(display.frame)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            let x = max(display.frame.minX - center.x, center.x - display.frame.maxX, 0)
            let y = max(display.frame.minY - center.y, center.y - display.frame.maxY, 0)
            return (-area, display.frame.contains(center) ? 0 : 1, hypot(x, y), display.id)
        }
        return displays.min { priority($0) < priority($1) }
    }

    private static func adjacentDisplay(
        to source: TilingDisplay, toward edge: TilingEdge, among displays: [TilingDisplay]
    ) -> TilingDisplay? {
        let axis = edge.axis
        let along = axis.span(of: source.frame)
        let across = axis.perpendicular.span(of: source.frame)
        let candidates = displays.compactMap { display -> (TilingDisplay, Int, CGFloat, CGFloat)? in
            guard display.id != source.id else { return nil }
            let candidate = axis.span(of: display.frame)
            let gap = edge.isLeading ? along.lowerBound - candidate.upperBound : candidate.lowerBound - along.upperBound
            guard gap >= 0 else { return nil }

            let cross = axis.perpendicular.span(of: display.frame)
            let crossGap = max(across.lowerBound - cross.upperBound, cross.lowerBound - across.upperBound)
            let centerOffset = abs((across.lowerBound + across.upperBound) - (cross.lowerBound + cross.upperBound))
            return (display, crossGap < 0 ? 0 : 1, hypot(gap, max(0, crossGap)), centerOffset)
        }
        return candidates.min { ($0.1, $0.2, $0.3, $0.0.id) < ($1.1, $1.2, $1.3, $1.0.id) }?.0
    }

    private static func transferredOrigin(
        on axis: TilingAxis, of window: CGRect, from source: CGRect, to destination: CGRect, size: CGSize
    ) -> CGFloat {
        let origin = axis.span(of: window).lowerBound
        let sourceSpan = axis.span(of: source)
        let sourceTravel = axis.length(of: source.size) - axis.length(of: window.size)
        let fraction = sourceTravel > 0 ? min(max((origin - sourceSpan.lowerBound) / sourceTravel, 0), 1) : 0.5
        let destinationTravel = axis.length(of: destination.size) - axis.length(of: size)
        return axis.span(of: destination).lowerBound + fraction * destinationTravel
    }
}

public enum TilingAxis: Equatable {
    case x, y

    var perpendicular: Self { self == .x ? .y : .x }

    func coordinate(of point: CGPoint) -> CGFloat { self == .x ? point.x : point.y }
    func length(of size: CGSize) -> CGFloat { self == .x ? size.width : size.height }
    func span(of frame: CGRect) -> ClosedRange<CGFloat> {
        self == .x ? frame.minX...frame.maxX : frame.minY...frame.maxY
    }

    func replacingSpan(in frame: CGRect, with span: ClosedRange<CGFloat>) -> CGRect {
        let length = span.upperBound - span.lowerBound
        return self == .x
            ? CGRect(x: span.lowerBound, y: frame.minY, width: length, height: frame.height)
            : CGRect(x: frame.minX, y: span.lowerBound, width: frame.width, height: length)
    }
}

extension CGRect {
    var isTilingFrame: Bool {
        size.width > 0 && size.height > 0 && minX.isFinite && minY.isFinite && maxX.isFinite && maxY.isFinite
    }

    func matchesTilingFrame(_ other: CGRect, tolerance: CGFloat = 0.5) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance
            && abs(maxX - other.maxX) <= tolerance && abs(maxY - other.maxY) <= tolerance
    }
}
