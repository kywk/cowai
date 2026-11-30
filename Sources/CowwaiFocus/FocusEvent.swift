import AppKit
import ApplicationServices

/// An identity for a live AX window. Discard it when the window or its process exits.
public struct FocusWindow: Hashable {
    public let processIdentifier: pid_t
    public let element: AXUIElement

    /// Wraps a window element supplied by the caller, deriving its PID from AX.
    public init?(element: AXUIElement) {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid > 0 else { return nil }
        processIdentifier = pid
        self.element = element
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.processIdentifier == rhs.processIdentifier && CFEqual(lhs.element, rhs.element)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(processIdentifier)
        hasher.combine(CFHash(element))
    }
}

public enum FocusEvent {
    /// Workspace activation alone gives the coordinator no window selection.
    case applicationActivated(NSRunningApplication)
    /// An AX window change that was still current and had no matching expectation.
    case windowFocused(FocusWindow)
    /// An AX window change that matched a caller's pending focus operation.
    case expectedWindowFocused(FocusWindow, operationID: UInt64)
}

public enum FocusDiagnostic {
    public enum RegistrationStage: String {
        case createObserver
        case addNotification
    }

    public enum IgnoreReason: String {
        case backgroundApplication
        case focusedWindowUnavailable
        case supersededNotification
        case nonStandardWindow
        case modalWindow
        case minimizedWindow
        case differentTopLevelElement
    }

    case observing(NSRunningApplication)
    case registrationFailed(NSRunningApplication, stage: RegistrationStage, error: AXError)
    case ignoredWindowChange(NSRunningApplication, reason: IgnoreReason)
    case accessibilityTrustLost
}
