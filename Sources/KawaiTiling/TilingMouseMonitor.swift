import CoreGraphics
import Foundation

enum TilingMouseEvent {
    case down(CGPoint)
    case dragged(CGPoint)
    case up(CGPoint)
    case cancelled
}

@MainActor
final class TilingMouseMonitor {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var receive: ((TilingMouseEvent) -> Void)?

    func start(receive: @escaping (TilingMouseEvent) -> Void) throws {
        if let tap, CGEvent.tapIsEnabled(tap: tap) {
            self.receive = receive
            return
        }

        stop()
        let mask = [CGEventType.leftMouseDown, .leftMouseDragged, .leftMouseUp].reduce(CGEventMask(0)) {
            $0 | (CGEventMask(1) << $1.rawValue)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: tilingMouseCallback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            throw TilingInputError.dragMonitorUnavailable
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            throw TilingInputError.dragMonitorUnavailable
        }

        self.receive = receive
        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    func stop() {
        if let source { CFRunLoopSourceInvalidate(source) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
        receive = nil
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .leftMouseDown: receive?(.down(event.unflippedLocation))
        case .leftMouseDragged: receive?(.dragged(event.unflippedLocation))
        case .leftMouseUp: receive?(.up(event.unflippedLocation))
        case .tapDisabledByTimeout:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            receive?(.cancelled)
        case .tapDisabledByUserInput:
            receive?(.cancelled)
        default:
            break
        }
    }
}

private let tilingMouseCallback: CGEventTapCallBack = { _, type, event, context in
    if let context {
        // The tap's source is installed on the main run loop.
        MainActor.assumeIsolated {
            Unmanaged<TilingMouseMonitor>.fromOpaque(context).takeUnretainedValue().handle(type: type, event: event)
        }
    }
    return Unmanaged.passUnretained(event)
}
