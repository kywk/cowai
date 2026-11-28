import AppKit
import ApplicationServices

/// Window positions in this adapter use the Accessibility top-left coordinate space.
enum WindowOperations {
    static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    static func frame(of window: AXUIElement) -> CGRect? {
        guard let position = attribute(kAXPositionAttribute, of: window),
              let dimensions = attribute(kAXSizeAttribute, of: window),
              CFGetTypeID(position) == AXValueGetTypeID(),
              CFGetTypeID(dimensions) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(dimensions as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    @discardableResult
    static func place(_ window: AXUIElement, in frame: CGRect) -> Bool {
        guard !frame.isEmpty, frame.width.isFinite, frame.height.isFinite,
              frame.origin.x.isFinite, frame.origin.y.isFinite else { return false }
        var point = frame.origin
        var size = frame.size
        guard let position = AXValueCreate(.cgPoint, &point),
              let dimensions = AXValueCreate(.cgSize, &size) else { return false }
        // Move first so the receiving display determines application size constraints.
        let move = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        let resize = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions)
        return move == .success && resize == .success
    }

    static func raise(_ window: AXUIElement) -> Bool {
        AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
    }

    static func focus(_ window: AXUIElement) -> Bool {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success,
              let app = NSRunningApplication(processIdentifier: pid) else { return false }
        if #available(macOS 14, *) {
            guard app.activate() else { return false }
        } else {
            guard app.activate(options: [.activateIgnoringOtherApps]) else { return false }
        }
        let main = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        return raise(window) && main == .success
    }
}
