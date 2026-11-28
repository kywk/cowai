import AppKit
import ApplicationServices
import CowaiCore
import CowaiFocus
import CowaiSpaces
import CowaiTiling

struct DesktopScene {
    struct QuartzWindow {
        let number: CGWindowID
        let pid: pid_t
        let frame: CGRect
    }

    let spaces: SpaceSnapshot
    let windowList: [QuartzWindow]
    private let primaryTop: CGFloat

    init?(_ spaces: SpaceSnapshot) {
        guard spaces.status != .settling,
              let primary = spaces.displays.first(where: { $0.id == CGMainDisplayID() }) ?? spaces.displays.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return nil }
        self.spaces = spaces
        primaryTop = primary.frame.maxY
        windowList = windows.compactMap { info in
            guard (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue != 0,
                  let number = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != getpid(),
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty else { return nil }
            return QuartzWindow(number: number, pid: pid, frame: frame)
        }
    }

    // Both directions are reflections around the primary display, including displays above it.
    func flip(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: primaryTop - frame.maxY, width: frame.width, height: frame.height)
    }

    func location(on display: SpaceSnapshot.Display) -> LayoutLocation? {
        guard let id = display.id, let key = spaces.layoutKey(for: id) else { return nil }
        // Managed IDs can be read even when the reported UUID is missing. The model lives
        // alongside a single observer for this process and never writes these IDs to disk.
        return LayoutLocation(spaceID: SpaceID(String(key.spaceID.managedID)),
                              displayID: DisplayID(key.displayUUID.uuidString))
    }

    func display(for frame: CGRect) -> SpaceSnapshot.Display? {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return spaces.displays.compactMap { display -> (SpaceSnapshot.Display, CGFloat, Bool)? in
            let overlap = frame.intersection(display.frame)
            guard !overlap.isNull, !overlap.isEmpty else { return nil }
            return (display, overlap.width * overlap.height, display.frame.contains(center))
        }.max { ($0.1, $0.2 ? 1 : 0) < ($1.1, $1.2 ? 1 : 0) }?.0
    }
}

struct LiveWindow {
    let id: WindowID
    let handle: FocusWindow
    let display: SpaceSnapshot.Display
    let location: LayoutLocation?
    let frame: CGRect
    let minimumSize: CGSize

    var tiling: TilingWindow { TilingWindow(id: id, frame: frame, minimumSize: minimumSize) }
}

@MainActor
final class VisibleWindows {
    private struct Identity: Hashable {
        let handle: FocusWindow
        let launchDate: Date?
    }

    private struct Registration {
        let identity: Identity
        var quartzNumber: CGWindowID?
    }

    // Loaded on demand when experimental desktop identification is enabled.
    private lazy var windowNumbers = ExperimentalWindowNumbers()
    private var ids: [Identity: WindowID] = [:]
    private var registrations: [WindowID: Registration] = [:]

    func resolve(_ id: WindowID, in scene: DesktopScene) -> LiveWindow? {
        guard let identity = registrations[id]?.identity, let verified = verify(identity.handle, in: scene),
              verified.id == id else { return nil }
        return verified
    }

    func verify(_ handle: FocusWindow, in scene: DesktopScene) -> LiveWindow? {
        guard let (app, details, quartz) = eligibleWindow(handle, in: scene),
              let display = scene.display(for: scene.flip(quartz.frame)) else { return nil }

        let location = scene.location(on: display)
        if scene.spaces.status == .identified, location == nil { return nil }
        let id = register(handle, launchDate: app.launchDate, number: quartz.number)
        return LiveWindow(id: id, handle: handle, display: display, location: location,
                          frame: scene.flip(details.frame), minimumSize: details.minimumSize)
    }

    /// During a display transition an active Quartz window may still have its old coordinates.
    func displacedWindowOutsideDisplays(_ id: WindowID, in scene: DesktopScene) -> FocusWindow? {
        guard let registration = registrations[id],
              let (app, _, quartz) = eligibleWindow(registration.identity.handle, in: scene),
              app.launchDate == registration.identity.launchDate, registration.quartzNumber == quartz.number,
              scene.display(for: scene.flip(quartz.frame)) == nil else { return nil }
        return registration.identity.handle
    }

    func window(at point: CGPoint, in scene: DesktopScene) -> LiveWindow? {
        guard let hit = scene.windowList.first(where: { scene.flip($0.frame).contains(point) }) else { return nil }
        let bounds = scene.flip(hit.frame)
        guard point.y >= bounds.maxY - 28 || !bounds.insetBy(dx: 4, dy: 4).contains(point) else { return nil }
        for element in WindowOperations.windows(of: hit.pid) {
            guard let handle = FocusWindow(element: element), let window = verify(handle, in: scene),
                  registrations[window.id]?.quartzNumber == hit.number else { continue }
            return window
        }
        return nil
    }

    func forget(processID: pid_t) -> [WindowID] {
        forgetMissing(processID: processID, keeping: [])
    }

    func forgetMissing(processID: pid_t, keeping handles: Set<FocusWindow>) -> [WindowID] {
        let expired = registrations.compactMap { id, value in
            id.processID == processID && !handles.contains(value.identity.handle) ? id : nil
        }
        for id in expired { unregister(id) }
        return expired
    }

    func recoveryID(for handle: FocusWindow, in app: NSRunningApplication, useWindowNumbers: Bool) -> WindowID {
        register(handle, launchDate: app.launchDate, number: useWindowNumbers ? windowNumbers?.number(for: handle.element) : nil)
    }

    func registeredID(for handle: FocusWindow) -> WindowID? {
        guard let app = NSRunningApplication(processIdentifier: handle.processIdentifier), !app.isTerminated else { return nil }
        return ids[Identity(handle: handle, launchDate: app.launchDate)]
    }

    private func register(_ handle: FocusWindow, launchDate: Date?, number: CGWindowID?) -> WindowID {
        let identity = Identity(handle: handle, launchDate: launchDate)
        if let id = ids[identity], let registration = registrations[id] {
            if let previous = registration.quartzNumber, let number, previous != number {
                unregister(id)
            } else {
                if let number { registrations[id]?.quartzNumber = number }
                return id
            }
        }
        let id = WindowID(processID: handle.processIdentifier, token: UUID().uuidString)
        ids[identity] = id
        registrations[id] = Registration(identity: identity, quartzNumber: number)
        return id
    }

    private func unregister(_ id: WindowID) {
        if let registration = registrations.removeValue(forKey: id) { ids.removeValue(forKey: registration.identity) }
    }

    private func eligibleWindow(_ handle: FocusWindow, in scene: DesktopScene)
        -> (NSRunningApplication, WindowOperations.Details, DesktopScene.QuartzWindow)? {
        let pid = handle.processIdentifier
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              app.activationPolicy == .regular, !app.isHidden,
              scene.windowList.contains(where: { $0.pid == pid }),
              let details = WindowOperations.details(of: handle.element),
              let quartz = match(handle, frame: details.frame, in: scene) else { return nil }
        return (app, details, quartz)
    }

    private func match(_ handle: FocusWindow, frame: CGRect, in scene: DesktopScene) -> DesktopScene.QuartzWindow? {
        let pid = handle.processIdentifier
        if scene.spaces.status == .identified, let number = windowNumbers?.number(for: handle.element) {
            return scene.windowList.first { $0.number == number && $0.pid == pid }
        }

        // Public APIs expose separate AX and Quartz lists. Require an unambiguous match
        // in both directions, even when an off-screen AX sibling shares the same bounds.
        let matchingQuartz = scene.windowList.filter { $0.pid == pid && $0.frame.matches(frame, tolerance: 1) }
        guard matchingQuartz.count == 1, let quartz = matchingQuartz.first else { return nil }
        let matchingAX = WindowOperations.windows(of: pid).filter {
            // Include every reported window in the comparison when its bounds are available.
            let bounds = CFEqual($0, handle.element) ? frame : WindowOperations.frame(of: $0)
            return bounds?.matches(quartz.frame, tolerance: 1) == true
        }
        guard matchingAX.count == 1, let element = matchingAX.first, CFEqual(element, handle.element) else { return nil }
        return quartz
    }
}

private final class ExperimentalWindowNumbers {
    private typealias ReadWindowNumber = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private let read: ReadWindowNumber

    init?() {
        // ApplicationServices is already in the process. Look up this optional SPI at runtime.
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2) // Darwin RTLD_DEFAULT
        guard let read = dlsym(defaultHandle, "_AXUIElementGetWindow") else { return nil }
        self.read = unsafeBitCast(read, to: ReadWindowNumber.self)
    }

    func number(for element: AXUIElement) -> CGWindowID? {
        var number = kCGNullWindowID
        guard read(element, &number) == .success, number != kCGNullWindowID else { return nil }
        return number
    }
}

extension CGRect {
    func matches(_ other: CGRect, tolerance: CGFloat) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance
            && abs(maxX - other.maxX) <= tolerance && abs(maxY - other.maxY) <= tolerance
    }
}
