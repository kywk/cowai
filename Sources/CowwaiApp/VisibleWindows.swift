import AppKit
import ApplicationServices
import CowwaiCore
import CowwaiFocus
import CowwaiSpaces
import CowwaiTiling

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
        var lastFocusedAt: UInt64? = nil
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
        guard let (app, details, quartz) = eligibleWindow(handle, in: scene) else { return nil }
        return liveWindow(handle, launchDate: app.launchDate, details: details, quartz: quartz, in: scene)
    }

    /// Reads each owning application once for this workspace observation.
    func observePublicMembers(_ ids: [WindowID], in scene: DesktopScene) -> [LiveWindow] {
        let quartzByPID = Dictionary(grouping: scene.windowList, by: \.pid)
        var observations: [WindowID: LiveWindow] = [:]
        for (pid, members) in Dictionary(grouping: ids, by: \.processID) {
            guard let quartz = quartzByPID[pid], let app = eligibleApplication(pid) else { continue }
            let launchDate = app.launchDate
            let candidates = members.compactMap { id -> (id: WindowID, handle: FocusWindow)? in
                guard let identity = registrations[id]?.identity, identity.launchDate == launchDate else { return nil }
                return (id, identity.handle)
            }
            guard !candidates.isEmpty else { continue }
            let reading = PublicWindowRead(members: Set(candidates.map(\.handle.element)), quartz: quartz,
                                          readWindows: { publicWindowList(of: app) })
            for (id, handle) in candidates {
                guard let (details, quartz) = reading.match(handle.element),
                      let window = liveWindow(handle, launchDate: launchDate, details: details, quartz: quartz, in: scene),
                      window.id == id else { continue }
                observations[id] = window
            }
        }
        // Group order breaks ties between focus observations in the same millisecond.
        return ids.compactMap { observations[$0] }
    }

    private func liveWindow(_ handle: FocusWindow, launchDate: Date?, details: WindowOperations.Details,
                            quartz: DesktopScene.QuartzWindow, in scene: DesktopScene) -> LiveWindow? {
        guard let display = scene.display(for: scene.flip(quartz.frame)) else { return nil }

        let location = scene.location(on: display)
        if scene.spaces.status == .identified, location == nil { return nil }
        let id = register(handle, launchDate: launchDate, number: quartz.number)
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

        if scene.spaces.status != .identified {
            guard let app = eligibleApplication(hit.pid),
                  let match = PublicWindowRead.matchHit(hit, quartz: scene.windowList,
                                                       readWindows: { publicWindowList(of: app) }),
                  let handle = FocusWindow(element: match.element),
                  handle.processIdentifier == hit.pid else { return nil }
            return liveWindow(handle, launchDate: app.launchDate, details: match.details, quartz: hit, in: scene)
        }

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

    func hasLiveMissingWindow(processID: pid_t, keeping handles: Set<FocusWindow>, elementsEmpty: Bool,
                              liveQuartzWindows: () -> [pid_t: Set<CGWindowID>]?) -> Bool {
        let missing = registrations.values.filter {
            $0.identity.handle.processIdentifier == processID && !handles.contains($0.identity.handle)
        }
        guard !missing.isEmpty else { return false }
        guard let quartzByPID = liveQuartzWindows() else { return true }
        let liveNumbers = quartzByPID[processID] ?? []
        if missing.contains(where: { $0.quartzNumber.map(liveNumbers.contains) ?? false }) { return true }
        return elementsEmpty && !liveNumbers.isEmpty
    }

    func recoveryID(for handle: FocusWindow, in app: NSRunningApplication, useWindowNumbers: Bool) -> WindowID {
        register(handle, launchDate: app.launchDate, number: useWindowNumbers ? windowNumbers?.number(for: handle.element) : nil)
    }

    func registeredID(for handle: FocusWindow) -> WindowID? {
        guard let app = NSRunningApplication(processIdentifier: handle.processIdentifier), !app.isTerminated else { return nil }
        return ids[Identity(handle: handle, launchDate: app.launchDate)]
    }

    func recordObservedFocus(_ id: WindowID, at time: UInt64) {
        registrations[id]?.lastFocusedAt = time
    }

    func clearObservedFocus(_ id: WindowID) {
        registrations[id]?.lastFocusedAt = nil
    }

    func mostRecentlyFocused(in ids: [WindowID]) -> WindowID? {
        var recent: (id: WindowID, time: UInt64)?
        for id in ids {
            if let time = registrations[id]?.lastFocusedAt, recent.map({ time > $0.time }) ?? true {
                recent = (id, time)
            }
        }
        return recent?.id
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
        guard let app = eligibleApplication(pid), scene.windowList.contains(where: { $0.pid == pid }),
              let details = WindowOperations.details(of: handle.element),
              let quartz = match(handle, frame: details.frame, in: scene, app: app) else { return nil }
        return (app, details, quartz)
    }

    private func eligibleApplication(_ pid: pid_t) -> NSRunningApplication? {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              app.activationPolicy == .regular, !app.isHidden else { return nil }
        return app
    }

    private func publicWindowList(of app: NSRunningApplication) -> [AXUIElement] {
        let pid = app.processIdentifier
        guard let elements = WindowOperations.windowList(of: pid) else { return [] }
        if app.isFinishedLaunching { clearFocusMissing(processID: pid, keeping: Set(elements)) }
        return elements
    }

    func clearFocusMissing(processID: pid_t, keeping elements: Set<AXUIElement>) {
        // AXWindows includes windows outside this scene, so lack of Quartz visibility does not expire focus.
        for (id, registration) in registrations where id.processID == processID && registration.lastFocusedAt != nil {
            if !elements.contains(registration.identity.handle.element) { clearObservedFocus(id) }
        }
    }

    private func match(_ handle: FocusWindow, frame: CGRect, in scene: DesktopScene,
                       app: NSRunningApplication) -> DesktopScene.QuartzWindow? {
        let pid = handle.processIdentifier
        if scene.spaces.status == .identified, let number = windowNumbers?.number(for: handle.element) {
            return scene.windowList.first { $0.number == number && $0.pid == pid }
        }

        return PublicWindowRead.match(handle.element, frame: frame, quartz: scene.windowList.filter { $0.pid == pid },
                                      readWindows: { publicWindowList(of: app) }, readFrame: WindowOperations.frame)
    }
}

/// One synchronous public-mode read of a single application's windows.
struct PublicWindowRead {
    typealias Match = (details: WindowOperations.Details, quartz: DesktopScene.QuartzWindow)
    private let matches: [AXUIElement: Match]

    init(members: Set<AXUIElement>, quartz: [DesktopScene.QuartzWindow], readWindows: () -> [AXUIElement],
         readDetails: (AXUIElement) -> WindowOperations.Details? = WindowOperations.details,
         readFrame: (AXUIElement) -> CGRect? = WindowOperations.frame) {
        let elements = readWindows()
        let reported = Set(elements)
        var frames: [AXUIElement: CGRect] = [:]
        var candidates: [AXUIElement: Match] = [:]
        for element in members.intersection(reported) {
            guard let member = readDetails(element) else { continue }
            frames[element] = member.frame
            if let match = Self.uniqueQuartz(for: member.frame, in: quartz) {
                candidates[element] = (member, match)
            }
        }
        guard !candidates.isEmpty else { matches = [:]; return }

        // All reported siblings can make an otherwise eligible member ambiguous.
        for element in reported where frames[element] == nil { frames[element] = readFrame(element) }
        matches = candidates.filter { element, candidate in
            Self.isUniqueAXMatch(element, frame: candidate.details.frame, quartz: candidate.quartz,
                                 elements: elements, readFrame: { frames[$0] })
        }
    }

    func match(_ element: AXUIElement) -> Match? {
        matches[element]
    }

    static func matchHit(_ hit: DesktopScene.QuartzWindow, quartz: [DesktopScene.QuartzWindow],
                         readWindows: () -> [AXUIElement],
                         readWindow: (AXUIElement) -> WindowOperations.Sample? = WindowOperations.sample)
        -> (element: AXUIElement, details: WindowOperations.Details)? {
        let elements = readWindows()
        var samples: [AXUIElement: WindowOperations.Sample] = [:]
        for element in elements where samples[element] == nil {
            guard let sample = readWindow(element) else { return nil }
            samples[element] = sample
        }

        // Use the original list here so repeated occurrences still make the match ambiguous.
        guard let element = uniqueAX(for: hit, elements: elements, readFrame: { samples[$0]?.frame }),
              let details = samples[element]?.details,
              uniqueQuartz(for: details.frame, in: quartz.filter { $0.pid == hit.pid })?.number == hit.number
        else { return nil }
        return (element, details)
    }

    static func match(_ element: AXUIElement, frame: CGRect, quartz: [DesktopScene.QuartzWindow],
                      readWindows: () -> [AXUIElement], readFrame: (AXUIElement) -> CGRect?) -> DesktopScene.QuartzWindow? {
        guard let quartz = uniqueQuartz(for: frame, in: quartz),
              isUniqueAXMatch(element, frame: frame, quartz: quartz, elements: readWindows(), readFrame: readFrame)
        else { return nil }
        return quartz
    }

    private static func uniqueQuartz(for frame: CGRect, in quartz: [DesktopScene.QuartzWindow]) -> DesktopScene.QuartzWindow? {
        // Public APIs expose separate AX and Quartz lists. Require an unambiguous match
        // in both directions, even when an off-screen AX sibling shares the same bounds.
        let matches = quartz.filter { $0.frame.matches(frame, tolerance: 1) }
        return matches.count == 1 ? matches.first : nil
    }

    private static func isUniqueAXMatch(_ element: AXUIElement, frame: CGRect, quartz: DesktopScene.QuartzWindow,
                                        elements: [AXUIElement], readFrame: (AXUIElement) -> CGRect?) -> Bool {
        let match = uniqueAX(for: quartz, elements: elements) {
            CFEqual($0, element) ? frame : readFrame($0)
        }
        return match.map { CFEqual($0, element) } == true
    }

    private static func uniqueAX(for quartz: DesktopScene.QuartzWindow, elements: [AXUIElement],
                                 readFrame: (AXUIElement) -> CGRect?) -> AXUIElement? {
        let matches = elements.filter { readFrame($0)?.matches(quartz.frame, tolerance: 1) == true }
        return matches.count == 1 ? matches.first : nil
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
