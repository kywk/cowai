import CoreGraphics
import Foundation

/// Stable app and document identifiers supplied by the platform adapter.
public struct RecoveryWindowIdentity: Codable, Hashable, Sendable {
    public let appID: String
    public let documentID: String?

    public init(appID: String, documentID: String? = nil) {
        self.appID = appID
        self.documentID = documentID
    }
}

public struct SavedMember: Codable, Equatable, Sendable {
    public let id: UUID
    public let identity: RecoveryWindowIdentity
    public let title: String?

    public init(id: UUID = UUID(), identity: RecoveryWindowIdentity, title: String? = nil) {
        self.id = id
        self.identity = identity
        self.title = title
    }
}

public struct SavedLayoutLocation: Codable, Hashable, Sendable {
    public let spaceID: String
    public let displayID: String

    public init(spaceID: String, displayID: String) {
        self.spaceID = spaceID
        self.displayID = displayID
    }
}

public indirect enum SavedSplitTree: Codable, Equatable, Sendable {
    public enum Direction: String, Codable, Sendable {
        case leftRight
        case topBottom
    }

    case pane(UUID?)
    case split(direction: Direction, ratio: Double, first: SavedSplitTree, second: SavedSplitTree)

    fileprivate func validate(members: Set<UUID>, panes: inout Set<UUID>) throws {
        switch self {
        case .pane(nil):
            break
        case .pane(let memberID?):
            guard members.contains(memberID) else { throw RecoveryStateError.memberOutsideGroup(memberID) }
            guard panes.insert(memberID).inserted else { throw RecoveryStateError.duplicatePane(memberID) }
        case .split(_, let ratio, let first, let second):
            guard ratio > 0, ratio < 1 else { throw RecoveryStateError.invalidSplitRatio }
            try first.validate(members: members, panes: &panes)
            try second.validate(members: members, panes: &panes)
        }
    }
}

public struct SavedPlacement: Codable, Equatable, Sendable {
    public let memberID: UUID
    public let frame: CGRect

    public init(memberID: UUID, frame: CGRect) {
        self.memberID = memberID
        self.frame = frame
    }
}

public struct SavedLayout: Codable, Equatable, Sendable {
    public let location: SavedLayoutLocation
    /// The original display's work area at capture, in the same global coordinates as the placements.
    public let visibleFrame: CGRect
    public let placements: [SavedPlacement]
    public let splitTree: SavedSplitTree?

    public init(location: SavedLayoutLocation, visibleFrame: CGRect,
                placements: [SavedPlacement] = [], splitTree: SavedSplitTree? = nil) {
        self.location = location
        self.visibleFrame = visibleFrame
        self.placements = placements
        self.splitTree = splitTree
    }
}

public struct SavedGroup: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let members: [SavedMember]
    public let layouts: [SavedLayout]
    public let recentMemberIDs: [UUID]

    public init(id: String, name: String, members: [SavedMember] = [], layouts: [SavedLayout] = [],
                recentMemberIDs: [UUID] = []) {
        self.id = id
        self.name = name
        self.members = members
        self.layouts = layouts
        self.recentMemberIDs = recentMemberIDs
    }
}

public enum RecoveryStateError: Error, Equatable {
    case unsupportedVersion(Int)
    case duplicateGroup(String)
    case duplicateMember(UUID)
    case invalidRecentMembers(groupID: String)
    case duplicateLayout(groupID: String, location: SavedLayoutLocation)
    case memberOutsideGroup(UUID)
    case duplicatePane(UUID)
    case duplicatePlacement(memberID: UUID, spaceID: String)
    case invalidSplitRatio
    case invalidFrame
}

/// The durable configuration. Member IDs are allocated once and shared by layouts and recency.
public struct RecoveryState: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public let version: Int
    public let groups: [SavedGroup]

    public init(groups: [SavedGroup] = []) throws {
        var groupIDs: Set<String> = []
        var memberIDs: Set<UUID> = []
        for group in groups {
            guard groupIDs.insert(group.id).inserted else { throw RecoveryStateError.duplicateGroup(group.id) }
            for member in group.members {
                guard memberIDs.insert(member.id).inserted else { throw RecoveryStateError.duplicateMember(member.id) }
            }
            try Self.validateLayouts(in: group)
        }
        version = Self.currentVersion
        self.groups = groups
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .version)
        guard version == Self.currentVersion else { throw RecoveryStateError.unsupportedVersion(version) }
        try self.init(groups: container.decode([SavedGroup].self, forKey: .groups))
    }

    private enum CodingKeys: String, CodingKey {
        case version, groups
    }

    private static func validateLayouts(in group: SavedGroup) throws {
        let members = Set(group.members.map(\.id))
        let recent = Set(group.recentMemberIDs)
        guard recent.count == group.recentMemberIDs.count, recent.isSubset(of: members) else {
            throw RecoveryStateError.invalidRecentMembers(groupID: group.id)
        }

        var locations: Set<SavedLayoutLocation> = []
        var placedBySpace: [String: Set<UUID>] = [:]
        for layout in group.layouts {
            let location = layout.location
            guard locations.insert(location).inserted else {
                throw RecoveryStateError.duplicateLayout(groupID: group.id, location: location)
            }
            guard layout.visibleFrame.isUsableRecoveryFrame else { throw RecoveryStateError.invalidFrame }
            var panes: Set<UUID> = []
            try layout.splitTree?.validate(members: members, panes: &panes)
            for placement in layout.placements {
                let memberID = placement.memberID
                guard members.contains(memberID) else { throw RecoveryStateError.memberOutsideGroup(memberID) }
                guard placement.frame.isUsableRecoveryFrame else { throw RecoveryStateError.invalidFrame }
                guard placedBySpace[location.spaceID, default: []].insert(memberID).inserted else {
                    throw RecoveryStateError.duplicatePlacement(memberID: memberID, spaceID: location.spaceID)
                }
            }
        }
    }
}
