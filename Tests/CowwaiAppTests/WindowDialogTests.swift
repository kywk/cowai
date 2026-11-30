import ApplicationServices
import Testing
@testable import CowwaiApp

struct WindowDialogTests {
    @Test func standardWindowWithAttachedSheetProtectsInput() {
        var snapshot = SafariFocusSnapshot()
        snapshot.attributes[.window]?[kAXChildrenAttribute] = [Node.sheet.element] as NSArray
        #expect(snapshot.hasDialog)
    }

    @Test(arguments: [false, true])
    func backgroundDocumentWithAttachedSheetProtectsInput(_ reportsFocusedSibling: Bool) {
        var snapshot = SafariFocusSnapshot()
        snapshot.attributes[.app] = reportsFocusedSibling ? [kAXFocusedWindowAttribute: Node.sibling.element] : [:]
        snapshot.attributes[.sibling] = snapshot.attributes[.window]
        snapshot.targetWindow = Node.window.element
        #expect(!snapshot.hasDialog)

        snapshot.attributes[.window]?[kAXChildrenAttribute] = [Node.sheet.element] as NSArray
        #expect(snapshot.hasDialog)
    }

    @Test func topLevelSheetProtectsInputWhenWindowReportsNoSheets() {
        var snapshot = SafariFocusSnapshot()
        snapshot.attributes[.field]?[kAXTopLevelUIElementAttribute] = Node.sheet.element
        #expect(snapshot.hasDialog)
    }

    @Test func promptInFocusedControlAncestryProtectsInput() {
        var snapshot = SafariFocusSnapshot()
        snapshot.attributes[.group]?[kAXRoleAttribute] = kAXDialogSubrole as NSString
        #expect(snapshot.hasDialog)
    }

    @Test func standardWindowWithOrdinaryEditorPermitsGroupShortcut() {
        let snapshot = SafariFocusSnapshot()
        #expect(!snapshot.hasDialog)
    }

    @Test func standaloneDialogStillProtectsInput() {
        var snapshot = SafariFocusSnapshot()
        snapshot.attributes[.window]?[kAXSubroleAttribute] = kAXDialogSubrole as NSString
        #expect(snapshot.hasDialog)
    }

    private enum Node: pid_t {
        case app = 40_001, window, field, group, sheet, sibling

        var element: AXUIElement { AXUIElementCreateApplication(rawValue) }
    }

    private struct SafariFocusSnapshot {
        var targetWindow: AXUIElement?
        var attributes: [Node: [String: AnyObject]] = [
            .app: [kAXFocusedWindowAttribute: Node.window.element, kAXFocusedUIElementAttribute: Node.field.element],
            .window: [kAXRoleAttribute: kAXWindowRole as NSString, kAXSubroleAttribute: kAXStandardWindowSubrole as NSString,
                      "AXSheets": [] as NSArray],
            .field: [kAXRoleAttribute: kAXTextFieldRole as NSString, kAXTopLevelUIElementAttribute: Node.window.element,
                     kAXParentAttribute: Node.group.element],
            .group: [kAXRoleAttribute: kAXGroupRole as NSString, kAXParentAttribute: Node.window.element],
            .sheet: [kAXRoleAttribute: kAXSheetRole as NSString]
        ]

        var hasDialog: Bool {
            WindowOperations.hasDialog(in: Node.app.element, targetWindow: targetWindow) { element, keys in
                var pid: pid_t = 0
                guard AXUIElementGetPid(element, &pid) == .success, let node = Node(rawValue: pid),
                      let values = attributes[node] else { return [:] }
                return values.filter { keys.contains($0.key) }
            }
        }
    }
}
