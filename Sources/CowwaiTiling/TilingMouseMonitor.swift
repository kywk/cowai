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

    fileprivate func handle(type: CGEventType, at point: CGPoint) {
        switch type {
        case .leftMouseDown: receive?(.down(point))
        case .leftMouseDragged: receive?(.dragged(point))
        case .leftMouseUp: receive?(.up(point))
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
        let monitor = Unmanaged<TilingMouseMonitor>.fromOpaque(context).takeUnretainedValue()
        let point: CGPoint
        switch type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp: point = event.unflippedLocation
        default: point = .zero
        }
        // The tap's source is installed on the main run loop.
        withMainRunLoop { monitor.handle(type: type, at: point) }
    }
    return Unmanaged.passUnretained(event)
}
