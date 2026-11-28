import AppKit
import ApplicationServices

@MainActor
public final class SpaceObserver {
    public enum Mode: String, Sendable {
        case publicOnly
        case experimentalSkyLight
    }

    public enum Event: String, Sendable {
        case initial
        case activeSpaceChanged
        case displayConfigurationChanged
        case settled
    }

    public typealias Update = @MainActor (Event, SpaceSnapshot) -> Void

    private let mode: Mode
    private let observerID = UUID()
    private lazy var skyLight = SkyLightSpaceReader()
    private var registrations: [NotificationRegistration] = []
    private var pendingSettlement: Task<Void, Never>?
    private var onUpdate: Update?

    public init(mode: Mode = .publicOnly) {
        self.mode = mode
    }

    deinit { pendingSettlement?.cancel() }

    /// Deliver an initial snapshot and subsequent invalidations on the main actor.
    /// Call stop() before starting again with a new handler.
    public func start(_ onUpdate: @escaping Update) {
        guard self.onUpdate == nil else { return }
        self.onUpdate = onUpdate

        let workspace = NSWorkspace.shared
        observe(.activeSpaceChanged, name: NSWorkspace.activeSpaceDidChangeNotification,
                center: workspace.notificationCenter, object: workspace)
        observe(.displayConfigurationChanged, name: NSApplication.didChangeScreenParametersNotification,
                center: .default)
        onUpdate(.initial, snapshot())
    }

    public func stop() {
        onUpdate = nil
        registrations.removeAll()
        pendingSettlement?.cancel()
        pendingSettlement = nil
    }

    /// Sample the current state. Re-read before applying a queued layout.
    public func snapshot() -> SpaceSnapshot {
        let displays = NSScreen.screens.map(Self.captureDisplay)
        let separateSpaces = NSScreen.screensHaveSeparateSpaces

        func unavailable(_ status: SpaceSnapshot.Status) -> SpaceSnapshot {
            SpaceSnapshot(status: status, displaysHaveSeparateSpaces: separateSpaces, displays: displays)
        }

        guard pendingSettlement == nil else { return unavailable(.settling) }
        guard !displays.isEmpty else { return unavailable(.noDisplays) }
        guard mode == .experimentalSkyLight else { return unavailable(.publicOnly) }
        guard let payload = skyLight?.read() else { return unavailable(.skyLightUnavailable) }
        guard let records = ManagedDisplaySpaces.decode(payload, observerID: observerID) else {
            return unavailable(.unexpectedSpaceData)
        }
        guard let identified = ManagedDisplaySpaces.match(records, to: displays, separateSpaces: separateSpaces) else {
            return unavailable(.unmatchedDisplays)
        }

        return SpaceSnapshot(status: .identified, displaysHaveSeparateSpaces: separateSpaces, displays: identified)
    }

    private static func captureDisplay(_ screen: NSScreen) -> SpaceSnapshot.Display {
        let screenNumber = NSDeviceDescriptionKey("NSScreenNumber")
        let id = (screen.deviceDescription[screenNumber] as? NSNumber)?.uint32Value
        var uuid: UUID?
        if let id, id != 0, let displayUUID = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() {
            uuid = UUID(uuidString: CFUUIDCreateString(nil, displayUUID) as String)
        }

        return SpaceSnapshot.Display(id: id, uuid: uuid, frame: screen.frame, visibleFrame: screen.visibleFrame)
    }

    private func observe(_ event: Event, name: Notification.Name, center: NotificationCenter, object: Any? = nil) {
        let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.invalidate(event) }
        }
        registrations.append(NotificationRegistration(center: center, token: token))
    }

    private func invalidate(_ event: Event) {
        guard let onUpdate else { return }
        pendingSettlement?.cancel()
        pendingSettlement = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.pendingSettlement = nil
            self.onUpdate?(.settled, self.snapshot())
        }
        onUpdate(event, snapshot())
    }
}

private final class NotificationRegistration {
    private let center: NotificationCenter
    private let token: NSObjectProtocol

    init(center: NotificationCenter, token: NSObjectProtocol) {
        self.center = center
        self.token = token
    }

    deinit { center.removeObserver(token) }
}
