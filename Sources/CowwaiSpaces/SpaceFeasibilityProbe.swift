#if COWWAI_SPACES_PROBE
import AppKit
import Darwin

@main
@MainActor
private final class SpaceFeasibilityProbe {
    private static let usage = "Usage: cowwai-spaces-probe [--experimental-skylight] [--watch]"
    private let mode: SpaceObserver.Mode
    private let timestamp = ISO8601DateFormatter()
    private var lastSnapshot: SpaceSnapshot?

    private init(mode: SpaceObserver.Mode) {
        self.mode = mode
        timestamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    static func main() {
        let options = Set(CommandLine.arguments.dropFirst())
        if options.contains("--help") {
            print(usage)
            return
        }
        guard options.isSubset(of: ["--experimental-skylight", "--watch"]) else {
            FileHandle.standardError.write(Data((usage + "\n").utf8))
            exit(EX_USAGE)
        }

        let mode: SpaceObserver.Mode = options.contains("--experimental-skylight") ? .experimentalSkyLight : .publicOnly
        let observer = SpaceObserver(mode: mode)
        let probe = SpaceFeasibilityProbe(mode: mode)
        if options.contains("--watch") {
            probe.watch(observer)
        } else {
            probe.record("sample", observer.snapshot())
        }
    }

    private func watch(_ observer: SpaceObserver) {
        let application = NSScreen.screens.isEmpty ? nil : NSApplication.shared
        application?.setActivationPolicy(.prohibited)

        observer.start { event, snapshot in
            self.record(event.rawValue, snapshot)
        }

        // A reorder can change the catalog while leaving the active desktop in place.
        let timer = Timer(timeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                let snapshot = observer.snapshot()
                if snapshot != self.lastSnapshot { self.record("poll", snapshot) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        if let application {
            application.run()
        } else {
            RunLoop.main.run()
        }
        timer.invalidate()
        observer.stop()
    }

    private func record(_ event: String, _ snapshot: SpaceSnapshot) {
        let displays: [[String: Any]] = snapshot.displays.map { display in
            [
                "cgDisplayID": jsonValue(display.id),
                "uuid": jsonValue(display.uuid?.uuidString),
                "frame": frame(display.frame),
                "visibleFrame": frame(display.visibleFrame),
                "currentSpace": jsonValue(display.currentSpace.map(spaceRecord)),
                "orderedSpaces": display.orderedSpaces.map(spaceRecord),
                "hasLayoutKey": display.id.flatMap { snapshot.layoutKey(for: $0) } != nil
            ]
        }
        let sample: [String: Any] = [
            "time": timestamp.string(from: Date()),
            "event": event,
            "mode": mode.rawValue,
            "status": snapshot.status.rawValue,
            "displaysHaveSeparateSpaces": snapshot.displaysHaveSeparateSpaces,
            "displays": displays
        ]

        do {
            var line = try JSONSerialization.data(withJSONObject: sample, options: .sortedKeys)
            line.append(0x0A)
            FileHandle.standardOutput.write(line)
            lastSnapshot = snapshot
        } catch {
            FileHandle.standardError.write(Data("Could not encode the Spaces sample: \(error)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    private func spaceRecord(_ space: SpaceSnapshot.Space) -> [String: Any] {
        let kind: String
        switch space.kind {
        case .desktop: kind = "desktop"
        case .fullScreen: kind = "fullScreen"
        case .other(let type): kind = "other(\(type))"
        }
        return ["managedID": String(space.id.managedID), "uuid": jsonValue(space.id.reportedUUID?.uuidString), "kind": kind]
    }

    private func frame(_ rect: CGRect) -> [CGFloat] {
        [rect.minX, rect.minY, rect.width, rect.height]
    }

    private func jsonValue(_ value: Any?) -> Any { value ?? NSNull() }
}
#endif
