import AppKit
import ApplicationServices

/// Window positions in this adapter use the Accessibility top-left coordinate space.
enum WindowOperations {
    private static let sheetsAttribute = "AXSheets"

    struct Details {
        let frame: CGRect
        let minimumSize: CGSize
    }

    struct Sample {
        let frame: CGRect
        let details: Details?
    }

    static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    static func frame(of window: AXUIElement) -> CGRect? {
        guard let position = attribute(kAXPositionAttribute, of: window),
              let dimensions = attribute(kAXSizeAttribute, of: window) else { return nil }
        return frame(position: position, dimensions: dimensions)
    }

    static func windows(of pid: pid_t) -> [AXUIElement] {
        windowList(of: pid) ?? []
    }

    static func windowList(of pid: pid_t) -> [AXUIElement]? {
        attribute(kAXWindowsAttribute, of: application(pid)) as? [AXUIElement]
    }

    static func details(of window: AXUIElement) -> Details? {
        sample(of: window)?.details
    }

    static func sample(of window: AXUIElement) -> Sample? {
        let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute,
                     kAXMinimizedAttribute, "AXFullScreen", kAXModalAttribute, sheetsAttribute, "AXMinSize"]
        var result: CFArray?
        AXUIElementSetMessagingTimeout(window, 0.15)
        guard AXUIElementCopyMultipleAttributeValues(window, names as CFArray, [], &result) == .success,
              let values = result as? [AnyObject], values.count == names.count,
              let frame = frame(position: values[2], dimensions: values[3]) else { return nil }
        // Ineligible windows still contribute geometry to the hit's reverse match.
        guard values[0] as? String == kAXWindowRole, values[1] as? String == kAXStandardWindowSubrole,
              values[4] as? Bool != true, values[5] as? Bool != true, values[6] as? Bool != true,
              (values[7] as? [AXUIElement])?.isEmpty != false else { return Sample(frame: frame, details: nil) }
        return Sample(frame: frame, details: Details(frame: frame, minimumSize: size(from: values[8]) ?? .zero))
    }

    static func frontmostHasDialog() -> Bool {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid() else { return false }
        return hasDialog(in: pid)
    }

    static func hasDialog(in pid: pid_t, targetWindow: AXUIElement? = nil) -> Bool {
        hasDialog(in: application(pid), targetWindow: targetWindow, read: dialogAttributes)
    }

    static func hasDialog(in app: AXUIElement, targetWindow: AXUIElement? = nil,
                          read: (AXUIElement, [String]) -> [String: AnyObject]) -> Bool {
        let focus = read(app, [kAXFocusedWindowAttribute, kAXFocusedUIElementAttribute])
        guard let window = element(focus[kAXFocusedWindowAttribute]) ?? targetWindow else { return false }

        let dialogRoles = [kAXSheetRole, kAXDialogSubrole, kAXSystemDialogSubrole]
        let dialogFields = [kAXRoleAttribute, kAXSubroleAttribute, kAXModalAttribute]
        func isDialog(_ attributes: [String: AnyObject]) -> Bool {
            let role = attributes[kAXRoleAttribute] as? String
            let subrole = attributes[kAXSubroleAttribute] as? String
            return dialogRoles.contains(role ?? "") || subrole == kAXDialogSubrole || subrole == kAXSystemDialogSubrole
                || attributes[kAXModalAttribute] as? Bool == true
        }

        func reportsModalOrSheets(_ window: AXUIElement) -> Bool {
            let attributes = read(window, dialogFields + [sheetsAttribute])
            return isDialog(attributes) || (attributes[sheetsAttribute] as? [AXUIElement])?.isEmpty == false
        }
        if reportsModalOrSheets(window) { return true }

        // A sheet or dialog can own the focused control while AXFocusedWindow still names its host window.
        if let control = element(focus[kAXFocusedUIElementAttribute]), !CFEqual(control, window) {
            let controlAttributes = read(control, dialogFields + [kAXTopLevelUIElementAttribute, kAXParentAttribute])
            if isDialog(controlAttributes) { return true }
            if let topLevel = element(controlAttributes[kAXTopLevelUIElementAttribute]), !CFEqual(topLevel, window),
               isDialog(read(topLevel, dialogFields)) { return true }

            var parent = element(controlAttributes[kAXParentAttribute])
            for _ in 0..<8 {
                guard let ancestor = parent, !CFEqual(ancestor, window), !CFEqual(ancestor, app) else { break }
                let attributes = read(ancestor, dialogFields + [kAXParentAttribute])
                if isDialog(attributes) { return true }
                parent = element(attributes[kAXParentAttribute])
            }
        }

        func hasDialogChild(_ window: AXUIElement) -> Bool {
            let children = read(window, [kAXChildrenAttribute])[kAXChildrenAttribute] as? [AXUIElement] ?? []
            return children.contains { dialogRoles.contains(read($0, [kAXRoleAttribute])[kAXRoleAttribute] as? String ?? "") }
        }

        if hasDialogChild(window) { return true }
        // A background app can report a different focused window from the handback target.
        guard let targetWindow, !CFEqual(window, targetWindow) else { return false }
        return reportsModalOrSheets(targetWindow) || hasDialogChild(targetWindow)
    }

    private static func dialogAttributes(_ element: AXUIElement, _ names: [String]) -> [String: AnyObject] {
        var result: CFArray?
        AXUIElementSetMessagingTimeout(element, 0.15)
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &result) == .success,
              let values = result as? [AnyObject], values.count == names.count else { return [:] }
        return Dictionary(uniqueKeysWithValues: zip(names, values))
    }

    private static func element(_ value: AnyObject?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func draggableChrome(at point: CGPoint) -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.15)
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &element) == .success,
              let element, let role = attribute(kAXRoleAttribute, of: element) as? String else { return false }
        return [kAXWindowRole, "AXTitleBar", kAXToolbarRole, kAXGroupRole, kAXStaticTextRole].contains(role)
    }

    private static func application(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        return app
    }

    static func frame(position: CFTypeRef, dimensions: CFTypeRef) -> CGRect? {
        guard CFGetTypeID(position) == AXValueGetTypeID(), let size = size(from: dimensions) else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point), point.x.isFinite, point.y.isFinite else { return nil }
        return CGRect(origin: point, size: size)
    }

    private static func size(from value: CFTypeRef) -> CGSize? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size), size.width.isFinite, size.height.isFinite,
              size.width >= 0, size.height >= 0 else { return nil }
        return size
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
        // Some apps adjust the origin when they clamp a resize.
        if resize == .success {
            return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position) == .success
        }
        return move == .success
    }

    static func raise(_ window: AXUIElement) -> Bool {
        AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
    }

    static func focus(_ window: AXUIElement) -> Bool {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success,
              let app = NSRunningApplication(processIdentifier: pid) else { return false }
        let raised = raise(window)
        let main = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        if !app.isActive {
            let frontmost = AXUIElementSetAttributeValue(application(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            if frontmost != .success {
                if #available(macOS 14, *) {
                    _ = app.activate()
                } else {
                    _ = app.activate(options: [.activateIgnoringOtherApps])
                }
            }
        }
        let focused = AXUIElementSetAttributeValue(window, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        return focused == .success || main == .success || raised
    }
}
