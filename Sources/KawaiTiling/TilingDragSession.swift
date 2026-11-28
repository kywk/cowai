import CoreGraphics

public enum TilingDragTarget: Equatable {
    case move(TilingWindow)
    case divider(TilingDivider)

    func includes(windowID: AnyHashable) -> Bool {
        switch self {
        case .move(let window): window.id == windowID
        case .divider(let divider): divider.leading.id == windowID || divider.trailing.id == windowID
        }
    }
}

struct TilingDragSession {
    enum Proposal: Equatable {
        case snap(TilingWindow, CGRect)
        case divider(TilingDivider, TilingDividerLayout)

        var target: TilingDragTarget {
            switch self {
            case .snap(let window, _): .move(window)
            case .divider(let divider, _): .divider(divider)
            }
        }

        var previewFrame: CGRect {
            switch self {
            case .snap(_, let frame):
                return frame
            case .divider(let divider, let layout):
                let line = (layout.position - 2)...(layout.position + 2)
                return divider.orientation.axis.replacingSpan(in: layout.leadingFrame, with: line)
            }
        }
    }

    let target: TilingDragTarget
    let origin: CGPoint
    private(set) var preview: Proposal?
    private var moved = false

    init(target: TilingDragTarget, origin: CGPoint) {
        self.target = target
        self.origin = origin
    }

    mutating func update(at point: CGPoint, displays: [TilingDisplay], edgeDistance: CGFloat) {
        moved = moved || hypot(point.x - origin.x, point.y - origin.y) >= 4
        preview = moved ? proposal(at: point, displays: displays, edgeDistance: edgeDistance) : nil
    }

    func drop(at point: CGPoint, displays: [TilingDisplay], edgeDistance: CGFloat) -> Proposal? {
        guard let preview, let final = proposal(at: point, displays: displays, edgeDistance: edgeDistance) else { return nil }
        switch final {
        case .snap: return preview == final ? final : nil
        case .divider: return final
        }
    }

    private func proposal(at point: CGPoint, displays: [TilingDisplay], edgeDistance: CGFloat) -> Proposal? {
        switch target {
        case .move(let window):
            guard window.frame.isTilingFrame,
                  let frame = TilingGeometry.snapFrame(at: point, displays: displays,
                                                       minimumSize: window.minimumSize, edgeDistance: edgeDistance)
            else { return nil }
            return .snap(window, frame)
        case .divider(let divider):
            guard let geometry = TilingDividerGeometry(divider) else { return nil }
            let displacement = geometry.axis.coordinate(of: point) - geometry.axis.coordinate(of: origin)
            guard let layout = geometry.layout(at: geometry.originalPosition + displacement) else { return nil }
            return .divider(divider, layout)
        }
    }
}
