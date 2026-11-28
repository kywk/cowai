import AppKit
import ApplicationServices
import KawaiCore
import KawaiFocus
import KawaiRecovery

struct RecoveryCensus {
    var windows: [WindowID: ObservedRecoveryWindow] = [:]
    var incompleteAppIDs: Set<String> = []
    var expiredWindows: [WindowID] = []
}

extension VisibleWindows {
    func recoveryCensus(for bundleIDs: Set<String>, useWindowNumbers: Bool) -> RecoveryCensus {
        var census = RecoveryCensus()
        guard !bundleIDs.isEmpty else { return census }
        for app in NSWorkspace.shared.runningApplications {
            guard let appID = app.bundleIdentifier, bundleIDs.contains(appID),
                  app.processIdentifier != getpid(), !app.isTerminated, app.activationPolicy == .regular else { continue }
            let pid = app.processIdentifier
            guard app.isFinishedLaunching, let elements = WindowOperations.windowList(of: pid) else {
                census.incompleteAppIDs.insert(appID)
                continue
            }

            var complete = true
            var handles: Set<FocusWindow> = []
            for element in elements {
                guard let handle = FocusWindow(element: element), handle.processIdentifier == pid else {
                    complete = false
                    continue
                }
                guard handles.insert(handle).inserted else { continue }
                do {
                    if let metadata = try WindowOperations.recoveryMetadata(of: element, appID: appID) {
                        let id = recoveryID(for: handle, in: app, useWindowNumbers: useWindowNumbers)
                        census.windows[id] = metadata
                    }
                } catch {
                    complete = false
                }
            }
            if complete {
                census.expiredWindows += forgetMissing(processID: pid, keeping: handles)
            } else {
                census.incompleteAppIDs.insert(appID)
            }
        }
        return census
    }

    func recoveryMetadata(for window: LiveWindow) -> ObservedRecoveryWindow? {
        guard let appID = NSRunningApplication(processIdentifier: window.id.processID)?.bundleIdentifier else { return nil }
        return try? WindowOperations.recoveryMetadata(of: window.handle.element, appID: appID)
    }
}

private extension WindowOperations {
    enum MetadataError: Error { case unreadable }

    static func recoveryMetadata(of window: AXUIElement, appID: String) throws -> ObservedRecoveryWindow? {
        let attributes = [kAXRoleAttribute, kAXSubroleAttribute, kAXDocumentAttribute, kAXTitleAttribute]
        var result: CFArray?
        AXUIElementSetMessagingTimeout(window, 0.15)
        guard AXUIElementCopyMultipleAttributeValues(window, attributes as CFArray, [], &result) == .success,
              let values = result as? [AnyObject], values.count == attributes.count,
              let role = values[0] as? String else { throw MetadataError.unreadable }
        guard role == kAXWindowRole else { return nil }
        try checkMetadataError(values[1])
        guard values[1] as? String == kAXStandardWindowSubrole else { return nil }
        try checkMetadataError(values[2])
        let document = documentID(from: values[2])
        let title = values[3] as? String
        return ObservedRecoveryWindow(identity: .init(appID: appID, documentID: document), title: title)
    }

    static func checkMetadataError(_ value: AnyObject) throws {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return }
        let axValue = value as! AXValue
        guard AXValueGetType(axValue) == .axError else { return }
        var error = AXError.success
        guard AXValueGetValue(axValue, .axError, &error),
              [.success, .noValue, .attributeUnsupported, .notImplemented].contains(error) else {
            throw MetadataError.unreadable
        }
    }

    static func documentID(from value: AnyObject) -> String? {
        let url: URL?
        if let string = value as? String, string.hasPrefix("/") {
            url = URL(fileURLWithPath: string)
        } else {
            url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:))
        }
        guard let url else { return nil }
        if url.isFileURL, !url.path.isEmpty { return url.standardizedFileURL.absoluteString }
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil else { return nil }
        return url.absoluteString
    }
}
