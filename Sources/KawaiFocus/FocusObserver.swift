import AppKit
import ApplicationServices

public enum FocusObservationError: Error {
    case accessibilityNotTrusted
}

/// Observes window focus on the main run loop. Callbacks run synchronously on the main actor.
@MainActor
public final class FocusObserver {
    private let workspace = NSWorkspace.shared
    private let onEvent: @MainActor (FocusEvent) -> Void
    private let onDiagnostic: (@MainActor (FocusDiagnostic) -> Void)?
    private var session: ObservationSession?

    public init(
        onEvent: @escaping @MainActor (FocusEvent) -> Void,
        onDiagnostic: (@MainActor (FocusDiagnostic) -> Void)? = nil
    ) {
        self.onEvent = onEvent
        self.onDiagnostic = onDiagnostic
    }

    public var isRunning: Bool { session != nil }

    public static func isAccessibilityTrusted() -> Bool { AXIsProcessTrusted() }

    /// Starts observing regular apps, including future launches. Calling again is safe.
    public func start() throws {
        guard Self.isAccessibilityTrusted() else {
            stop()
            throw FocusObservationError.accessibilityNotTrusted
        }
        guard session == nil else { return }

        let session = ObservationSession(center: workspace.notificationCenter)
        self.session = session
        let sessionID = session.id
        for name in [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
        ] {
            let token = session.center.addObserver(forName: name, object: workspace, queue: .main) {
                [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication else { return }
                MainActor.assumeIsolated {
                    guard let self, let session = self.session, session.id == sessionID else { return }
                    self.workspaceChanged(name, app: app, session: session)
                }
            }
            session.tokens.append(token)
        }

        for app in workspace.runningApplications {
            observe(app, in: session)
        }
    }

    public func stop() {
        let previousSession = session
        session = nil
        previousSession?.invalidate()
    }

    /// Registers a one-shot expectation before an operation can move focus.
    /// A different operation ID replaces the previous operation's expectations.
    @discardableResult
    public func expectFocus(
        on window: FocusWindow,
        operationID: UInt64,
        validFor: TimeInterval = 0.5
    ) -> Bool {
        guard let session else { return false }
        return session.expectations.expect(
            window,
            operationID: operationID,
            at: ProcessInfo.processInfo.systemUptime,
            validFor: validFor
        )
    }

    public func cancelExpectedFocus(operationID: UInt64) {
        session?.expectations.cancel(operationID: operationID)
    }

    /// Reads the current eligible window without emitting an event or consuming an expectation.
    public func currentFocusedWindow() -> FocusWindow? {
        guard Self.isAccessibilityTrusted(),
              let app = workspace.frontmostApplication,
              shouldObserve(app) else { return nil }
        let element = session?.registrations[app.processIdentifier]?.element
            ?? makeApplicationElement(app.processIdentifier)
        if case let .window(window) = readWindow(app: app, element: element, notificationElement: nil) {
            return window
        }
        return nil
    }

    private func workspaceChanged(
        _ name: Notification.Name,
        app: NSRunningApplication,
        session: ObservationSession
    ) {
        guard checkTrust() else { return }
        switch name {
        case NSWorkspace.didTerminateApplicationNotification:
            let pid = app.processIdentifier
            session.registrations.removeValue(forKey: pid)
            session.expectations.removeWindows { $0.processIdentifier == pid }
        case NSWorkspace.didActivateApplicationNotification:
            onEvent(.applicationActivated(app))
            // An app that was still starting may accept registration now.
            observe(app, in: session)
        case NSWorkspace.didLaunchApplicationNotification:
            observe(app, in: session)
        default:
            break
        }
    }

    private func shouldObserve(_ app: NSRunningApplication) -> Bool {
        let pid = app.processIdentifier
        return app.activationPolicy == .regular && !app.isTerminated && pid > 0 && pid != getpid()
    }

    private func observe(_ app: NSRunningApplication, in session: ObservationSession) {
        let pid = app.processIdentifier
        guard self.session === session, shouldObserve(app),
              session.registrations[pid] == nil else { return }

        var observer: AXObserver?
        let creation = AXObserverCreate(pid, focusCallback, &observer)
        guard creation == .success, let observer else {
            onDiagnostic?(.registrationFailed(app, stage: .createObserver, error: creation))
            return
        }

        let element = makeApplicationElement(pid)
        let context = CallbackContext(owner: self, pid: pid)
        let result = AXObserverAddNotification(
            observer,
            element,
            kAXFocusedWindowChangedNotification as CFString,
            Unmanaged.passUnretained(context).toOpaque()
        )
        guard result == .success else {
            onDiagnostic?(.registrationFailed(app, stage: .addNotification, error: result))
            return
        }
        guard self.session === session, session.registrations[pid] == nil else { return }

        session.registrations[pid] = AXRegistration(
            observer: observer, app: app, element: element, context: context
        )
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        onDiagnostic?(.observing(app))
    }

    fileprivate func windowChanged(observer: AXObserver, pid: pid_t, element: AXUIElement) {
        guard let session, let registration = session.registrations[pid],
              registration.observer === observer, checkTrust() else { return }

        let reading = readWindow(app: registration.app, element: registration.element, notificationElement: element)
        guard self.session === session, session.registrations[pid] === registration else { return }
        switch reading {
        case let .ignored(reason):
            onDiagnostic?(.ignoredWindowChange(registration.app, reason: reason))
        case let .window(window):
            if let operationID = session.expectations.match(window, at: ProcessInfo.processInfo.systemUptime) {
                onEvent(.expectedWindowFocused(window, operationID: operationID))
            } else {
                onEvent(.windowFocused(window))
            }
        }
    }

    private func checkTrust() -> Bool {
        guard Self.isAccessibilityTrusted() else {
            stop()
            onDiagnostic?(.accessibilityTrustLost)
            return false
        }
        return true
    }

    private enum WindowReading {
        case window(FocusWindow)
        case ignored(FocusDiagnostic.IgnoreReason)
    }

    private func readWindow(
        app: NSRunningApplication,
        element: AXUIElement,
        notificationElement: AXUIElement?
    ) -> WindowReading {
        let pid = app.processIdentifier
        guard workspace.frontmostApplication?.processIdentifier == pid else {
            return .ignored(.backgroundApplication)
        }
        guard let focused = axElement(kAXFocusedWindowAttribute, of: element),
              let window = FocusWindow(element: focused), window.processIdentifier == pid else {
            return .ignored(.focusedWindowUnavailable)
        }
        if let notificationElement, !CFEqual(notificationElement, element),
           !CFEqual(notificationElement, focused) {
            return .ignored(.supersededNotification)
        }

        // Use a per-element timeout for these reads and restore the default before passing the handle on.
        AXUIElementSetMessagingTimeout(focused, axReadTimeout)
        defer { AXUIElementSetMessagingTimeout(focused, 0) }
        let attributes = axAttributes(
            [kAXRoleAttribute, kAXSubroleAttribute, kAXModalAttribute, kAXMinimizedAttribute],
            of: focused
        )
        guard attributes.count == 4,
              attributes[0] as? String == kAXWindowRole,
              attributes[1] as? String == kAXStandardWindowSubrole else {
            return .ignored(.nonStandardWindow)
        }
        if attributes[2] as? Bool == true { return .ignored(.modalWindow) }
        if attributes[3] as? Bool == true { return .ignored(.minimizedWindow) }

        if let child = axElement(kAXFocusedUIElementAttribute, of: element), !CFEqual(child, focused) {
            AXUIElementSetMessagingTimeout(child, axReadTimeout)
            defer { AXUIElementSetMessagingTimeout(child, 0) }
            let childAttributes = axAttributes([kAXRoleAttribute, kAXTopLevelUIElementAttribute], of: child)
            if childAttributes.count == 2 {
                let role = childAttributes[0] as? String
                if role == kAXSheetRole || role == kAXDrawerRole {
                    return .ignored(.differentTopLevelElement)
                }
                if let topLevel = asAXElement(childAttributes[1]), !CFEqual(topLevel, focused) {
                    return .ignored(.differentTopLevelElement)
                }
            }
        }

        // AX reads can span another selection. Confirm the same window immediately before delivery.
        guard let latest = axElement(kAXFocusedWindowAttribute, of: element), CFEqual(latest, focused),
              workspace.frontmostApplication?.processIdentifier == pid else {
            return .ignored(.supersededNotification)
        }
        return .window(window)
    }
}

private final class ObservationSession {
    let id = UUID()
    let center: NotificationCenter
    var tokens: [NSObjectProtocol] = []
    var registrations: [pid_t: AXRegistration] = [:]
    var expectations = FocusExpectations<FocusWindow>()

    init(center: NotificationCenter) {
        self.center = center
    }

    func invalidate() {
        for token in tokens { center.removeObserver(token) }
        tokens.removeAll()
        registrations.removeAll()
        expectations = .init()
    }

    deinit { invalidate() }
}

@MainActor
private final class CallbackContext {
    weak var owner: FocusObserver?
    let pid: pid_t

    init(owner: FocusObserver, pid: pid_t) {
        self.owner = owner
        self.pid = pid
    }
}

private final class AXRegistration {
    let observer: AXObserver
    let app: NSRunningApplication
    let element: AXUIElement
    let context: CallbackContext

    init(observer: AXObserver, app: NSRunningApplication, element: AXUIElement, context: CallbackContext) {
        self.observer = observer
        self.app = app
        self.element = element
        self.context = context
    }

    deinit {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        if !Thread.isMainThread {
            // Keep the refcon alive until any main-loop callback already in flight can return.
            DispatchQueue.main.async { [context] in withExtendedLifetime(context) {} }
        }
    }
}

// These handles arrive on the main run loop and are used synchronously on that same executor.
private struct AXWindowChange: @unchecked Sendable {
    let observer: AXObserver
    let element: AXUIElement
}

private let focusCallback: AXObserverCallback = { observer, element, _, refcon in
    guard let refcon else { return }
    let context = Unmanaged<CallbackContext>.fromOpaque(refcon).takeUnretainedValue()
    let change = AXWindowChange(observer: observer, element: element)
    MainActor.assumeIsolated {
        context.owner?.windowChanged(observer: change.observer, pid: context.pid, element: change.element)
    }
}

private let axReadTimeout: Float = 0.25

private func makeApplicationElement(_ pid: pid_t) -> AXUIElement {
    let element = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(element, axReadTimeout)
    return element
}

private func asAXElement(_ value: CFTypeRef) -> AXUIElement? {
    guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}

private func axElement(_ attribute: String, of element: AXUIElement) -> AXUIElement? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
          let value else { return nil }
    return asAXElement(value)
}

private func axAttributes(_ attributes: [String], of element: AXUIElement) -> [AnyObject] {
    var values: CFArray?
    guard AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, [], &values) == .success,
          let values else { return [] }
    return values as [AnyObject]
}
