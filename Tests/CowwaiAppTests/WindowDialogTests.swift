import ApplicationServices
import Testing
@testable import CowwaiApp

struct WindowDialogTests {
    enum ReportedFocus: CaseIterable {
        case document, sibling, noWindow
    }

    enum DirectChild: CaseIterable {
        case sheetRole, dialogSubrole, systemDialogSubrole, modalFlag, ordinary

        var attributes: [String: AnyObject] {
            switch self {
            case .sheetRole:
                return [kAXRoleAttribute: kAXSheetRole as NSString]
            case .dialogSubrole:
                return [kAXRoleAttribute: kAXWindowRole as NSString, kAXSubroleAttribute: kAXDialogSubrole as NSString]
            case .systemDialogSubrole:
                return [kAXRoleAttribute: kAXWindowRole as NSString, kAXSubroleAttribute: kAXSystemDialogSubrole as NSString]
            case .modalFlag:
                return [kAXRoleAttribute: kAXWindowRole as NSString, kAXSubroleAttribute: kAXStandardWindowSubrole as NSString,
                        kAXModalAttribute: NSNumber(value: true)]
            case .ordinary:
                return [kAXRoleAttribute: kAXWindowRole as NSString, kAXSubroleAttribute: kAXStandardWindowSubrole as NSString,
                        kAXModalAttribute: NSNumber(value: false)]
            }
        }
    }

    @Test(arguments: DirectChild.allCases, ReportedFocus.allCases)
    func classifiesDirectChildWithOneAttributeRead(_ child: DirectChild, _ focus: ReportedFocus) {
        var snapshot = SafariFocusSnapshot()
        switch focus {
        case .document:
            break
        case .sibling:
            snapshot.targetWindow = Node.window.element
            snapshot.attributes[.app] = [kAXFocusedWindowAttribute: Node.sibling.element]
            snapshot.attributes[.sibling] = snapshot.attributes[.window]
        case .noWindow:
            snapshot.targetWindow = Node.window.element
            snapshot.attributes[.app] = [:]
        }
        snapshot.attributes[.window]?[kAXChildrenAttribute] = [Node.child.element] as NSArray
        snapshot.attributes[.child] = child.attributes

        var childListReads = 0
        var childReads: [Set<String>] = []
        let hasDialog = snapshot.hasDialog { node, keys in
            if node == .window, keys.contains(kAXChildrenAttribute) { childListReads += 1 }
            if node == .child { childReads.append(Set(keys)) }
        }
        #expect(hasDialog == (child != .ordinary))
        #expect(childListReads == 1)
        #expect(childReads == [[kAXRoleAttribute, kAXSubroleAttribute, kAXModalAttribute]])
    }

    @Test func topLevelSheetProtectsInputWhenWindowReportsNoSheets() {
        var snapshot = SafariFocusSnapshot()
        snapshot.attributes[.field]?[kAXTopLevelUIElementAttribute] = Node.sheet.element
        #expect(snapshot.hasDialog())
    }

    @Test func promptInFocusedControlAncestryProtectsInput() {
        var snapshot = SafariFocusSnapshot()
        snapshot.attributes[.group]?[kAXRoleAttribute] = kAXDialogSubrole as NSString
        #expect(snapshot.hasDialog())
    }

    @Test func standardWindowWithOrdinaryEditorPermitsGroupShortcut() {
        let snapshot = SafariFocusSnapshot()
        #expect(!snapshot.hasDialog())
    }

    @Test func standaloneDialogStillProtectsInput() {
        var snapshot = SafariFocusSnapshot()
        snapshot.attributes[.window]?[kAXSubroleAttribute] = kAXDialogSubrole as NSString
        #expect(snapshot.hasDialog())
    }

    private enum Node: pid_t {
        case app = 40_001, window, field, group, sheet, sibling, child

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

        func hasDialog(recordRead: (Node, [String]) -> Void = { _, _ in }) -> Bool {
            WindowOperations.hasDialog(in: Node.app.element, targetWindow: targetWindow) { element, keys in
                var pid: pid_t = 0
                guard AXUIElementGetPid(element, &pid) == .success, let node = Node(rawValue: pid) else { return [:] }
                recordRead(node, keys)
                return attributes[node]?.filter { keys.contains($0.key) } ?? [:]
            }
        }
    }
}
