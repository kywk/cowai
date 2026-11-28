public struct GroupID: Hashable, Sendable {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }
}

/// A live top-level window. The observer keeps the pair stable for the window's
/// lifetime and unique in the coordinator's session, even if a process ID is reused.
public struct WindowID: Hashable, Sendable {
    public let processID: Int32
    public let token: String

    public init(processID: Int32, token: String) {
        self.processID = processID
        self.token = token
    }
}

public struct SpaceID: Hashable, Sendable {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }
}

public struct DisplayID: Hashable, Sendable {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }
}

public struct LayoutLocation: Hashable, Sendable {
    public let spaceID: SpaceID
    public let displayID: DisplayID

    public init(spaceID: SpaceID, displayID: DisplayID) {
        self.spaceID = spaceID
        self.displayID = displayID
    }
}

public enum SplitDirection: Equatable, Sendable {
    case leftRight
    case topBottom
}

public indirect enum SplitTree: Equatable, Sendable {
    case pane(WindowID?)

    /// The ratio is the share of the first pane along the split axis.
    case split(direction: SplitDirection, ratio: Double, first: SplitTree, second: SplitTree)

    func validate(members: Set<WindowID>, assigned: inout Set<WindowID>) throws {
        switch self {
        case .pane(nil):
            break
        case .pane(let window?):
            guard members.contains(window) else { throw GroupModelError.layoutMemberOutsideGroup(window) }
            guard assigned.insert(window).inserted else { throw GroupModelError.duplicateLayoutMember(window) }
        case .split(_, let ratio, let first, let second):
            guard ratio > 0, ratio < 1 else { throw GroupModelError.invalidSplitRatio }
            try first.validate(members: members, assigned: &assigned)
            try second.validate(members: members, assigned: &assigned)
        }
    }

    func mapMembers(_ transform: (WindowID) -> WindowID?) -> SplitTree {
        switch self {
        case .pane(let window):
            return .pane(window.flatMap(transform))
        case .split(let direction, let ratio, let first, let second):
            return .split(direction: direction, ratio: ratio,
                          first: first.mapMembers(transform), second: second.mapMembers(transform))
        }
    }

    func contains(_ window: WindowID) -> Bool {
        switch self {
        case .pane(let member):
            return member == window
        case .split(_, _, let first, let second):
            return first.contains(window) || second.contains(window)
        }
    }
}
