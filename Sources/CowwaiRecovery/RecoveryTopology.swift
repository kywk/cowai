import CoreGraphics
import Foundation

/// A transient placement proposal for the window executor.
public struct RecoveryPlacement: Equatable, Sendable {
    public let memberID: UUID
    public let displayID: String
    public let frame: CGRect
    public let isFallback: Bool
}

/// Connected display work areas keyed by stable display ID, in the same coordinate system as saved frames.
public struct RecoveryTopology: Sendable {
    public let visibleFrames: [String: CGRect]
    public let primaryDisplayID: String?

    public init(visibleFrames: [String: CGRect], primaryDisplayID: String? = nil) {
        self.visibleFrames = visibleFrames
        self.primaryDisplayID = primaryDisplayID
    }

    /// Project the captured frames onto the original display or a visible fallback.
    /// The caller chooses the saved desktop layout and applies proposals to eligible live windows.
    public func placements(for layout: SavedLayout) -> [RecoveryPlacement] {
        let sourceArea = layout.visibleFrame
        let sourceID = layout.location.displayID
        guard sourceArea.isUsableRecoveryFrame, let destination = destination(for: sourceID) else { return [] }

        return layout.placements.compactMap { placement in
            guard placement.frame.isUsableRecoveryFrame else { return nil }
            let original = placement.frame.fitted(in: sourceArea)
            let frame = destination.frame == sourceArea ? original : original.projected(from: sourceArea,
                                                                                         into: destination.frame)
            guard frame.isUsableRecoveryFrame else { return nil }
            return RecoveryPlacement(memberID: placement.memberID, displayID: destination.id,
                                     frame: frame, isFallback: destination.id != sourceID)
        }
    }

    private func destination(for sourceID: String) -> (id: String, frame: CGRect)? {
        if let source = visibleFrames[sourceID] {
            return source.isUsableRecoveryFrame ? (sourceID, source) : nil
        }
        let usable = visibleFrames.filter { $0.value.isUsableRecoveryFrame }
        if let primaryDisplayID, let primary = usable[primaryDisplayID] {
            return (primaryDisplayID, primary)
        }
        guard let firstID = usable.keys.min(), let first = usable[firstID] else { return nil }
        return (firstID, first)
    }
}

extension CGRect {
    var isUsableRecoveryFrame: Bool {
        !isInfinite && origin.x.isFinite && origin.y.isFinite && size.width > 0 && size.height > 0
            && maxX.isFinite && maxY.isFinite && maxX > origin.x && maxY > origin.y
    }

    fileprivate func fitted(in area: CGRect) -> CGRect {
        let width = min(self.width, area.width)
        let height = min(self.height, area.height)
        let x = max(area.minX, min(minX, area.maxX - width))
        let y = max(area.minY, min(minY, area.maxY - height))
        return CGRect(x: x, y: y, width: width, height: height)
    }

    fileprivate func projected(from source: CGRect, into area: CGRect) -> CGRect {
        let frame = CGRect(x: area.minX + ((minX - source.minX) / source.width) * area.width,
                           y: area.minY + ((minY - source.minY) / source.height) * area.height,
                           width: (width / source.width) * area.width,
                           height: (height / source.height) * area.height)
        return frame.fitted(in: area)
    }
}
