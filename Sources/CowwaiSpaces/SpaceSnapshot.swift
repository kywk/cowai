import CoreGraphics
import Foundation

/// An experimental identity for use within the lifetime of one observer.
public struct NativeSpaceID: Hashable, Sendable {
    public let managedID: UInt64
    public let reportedUUID: UUID?
    let observerID: UUID
}

/// Key a group's in-memory configuration by both the desktop and the display.
public struct SpaceLayoutKey: Hashable, Sendable {
    public let spaceID: NativeSpaceID
    public let displayUUID: UUID
}

public struct SpaceSnapshot: Equatable, Sendable {
    public enum Status: String, Sendable {
        case identified
        case publicOnly
        case settling
        case noDisplays
        case skyLightUnavailable
        case unexpectedSpaceData
        case unmatchedDisplays
    }

    public struct Space: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case desktop
            case fullScreen
            case other(UInt64)

            init(rawType: UInt64) {
                switch rawType {
                case 0: self = .desktop
                case 4: self = .fullScreen
                default: self = .other(rawType)
                }
            }
        }

        public let id: NativeSpaceID
        public let kind: Kind
    }

    public struct Display: Equatable, Sendable {
        public let id: CGDirectDisplayID?
        public let uuid: UUID?
        /// Frames in AppKit global screen coordinates, in points.
        public let frame: CGRect
        public let visibleFrame: CGRect
        public internal(set) var currentSpace: Space?
        public internal(set) var orderedSpaces: [Space] = []
    }

    public let status: Status
    public let displaysHaveSeparateSpaces: Bool
    public let displays: [Display]

    /// Nil suspends automatic layout reads and writes for the requested display.
    /// Check window eligibility separately before using the returned key.
    public func layoutKey(for displayID: CGDirectDisplayID) -> SpaceLayoutKey? {
        guard status == .identified,
              let display = displays.first(where: { $0.id == displayID }),
              let uuid = display.uuid,
              let space = display.currentSpace,
              space.kind == .desktop else { return nil }

        return SpaceLayoutKey(spaceID: space.id, displayUUID: uuid)
    }
}
