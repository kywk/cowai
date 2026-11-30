import AppKit
import CowwaiCore

@MainActor
final class NamingDialog {
    private var activationGeneration: UInt64 = 0

    func interrupt() { activationGeneration &+= 1 }

    func run<Document>(capture: () -> WindowID?, prompt: () -> String?, save: (String) -> Void,
                       isSafeToRestore: () -> Bool, frontmostPID: () -> pid_t?,
                       resolve: (WindowID) -> Document?, focus: (Document) -> Void) {
        let activation = activationGeneration
        let previous = capture()
        if let name = prompt() { save(name) }

        func ownsFocus() -> Bool {
            activation == activationGeneration && isSafeToRestore() && frontmostPID() == getpid()
        }

        // Window verification can take long enough for the user to switch apps.
        guard let previous, ownsFocus(), let document = resolve(previous), ownsFocus() else { return }
        focus(document)
    }

    static func askName(_ title: String, initial: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(string: initial)
        field.frame.size = NSSize(width: 250, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "儲存")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
