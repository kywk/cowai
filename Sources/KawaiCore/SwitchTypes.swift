public enum WindowAvailability: Equatable, Sendable {
    case available
    case minimized
    case closed
    case fullScreen
}

public struct WindowObservation: Equatable, Sendable {
    public let spaceID: SpaceID?
    public let displayID: DisplayID?
    public let availability: WindowAvailability

    public init(spaceID: SpaceID?, displayID: DisplayID?, availability: WindowAvailability = .available) {
        self.spaceID = spaceID
        self.displayID = displayID
        self.availability = availability
    }
}

/// Replaces the previous observation. Missing windows are unavailable to the
/// executor and keep their group membership and saved panes.
public struct WorkspaceSnapshot: Equatable, Sendable {
    public let activeSpaceID: SpaceID?
    public let windows: [WindowID: WindowObservation]

    public init(activeSpaceID: SpaceID?, windows: [WindowID: WindowObservation]) {
        self.activeSpaceID = activeSpaceID
        self.windows = windows
    }
}

public struct SwitchID: Hashable, Sendable {
    public let sequence: UInt64
}

public enum FocusObservation: Equatable, Sendable {
    case applicationActivated
    case window(WindowID)
    case dialog
    case unresolved
}

public enum FocusOrigin: Equatable, Sendable {
    /// The observer identified a new user selection.
    case user
    /// Acknowledges an effect emitted by the identified switch, including late feedback.
    case executor(SwitchID)
    /// The observer could not reliably attribute the event.
    case unknown
}

public enum SwitchEvent: Equatable, Sendable {
    case workspaceChanged(WorkspaceSnapshot)
    case focus(FocusObservation, origin: FocusOrigin)
    case shortcut(GroupID)
    case completed(SwitchID, focusedWindow: WindowID?)
    case tick
}

public struct SwitchPlan: Equatable, Sendable {
    public let id: SwitchID
    public let groupID: GroupID
    public let spaceID: SpaceID
    public let deadlineMilliseconds: UInt64

    /// Saved layouts projected onto currently arrangeable members on each display.
    public let layouts: [DisplayID: SplitTree]

    /// Raise in this order, then restore input focus to `focusTarget`.
    /// The listed windows are the candidates for executor-induced focus feedback.
    public let windowsToRaise: [WindowID]
    public let focusTarget: WindowID
}

public enum SwitchOperation: Equatable, Sendable {
    case arrange(WindowID, on: DisplayID)
    case raise(WindowID)
    case focus(WindowID)
}
