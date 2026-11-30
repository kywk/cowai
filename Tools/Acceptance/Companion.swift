import AppKit

@main
struct Companion {
    @MainActor static func main() {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--acceptance-token"), arguments.indices.contains(flag + 1) else {
            exit(64)
        }
        let app = NSApplication.shared
        let delegate = FixtureDelegate(token: arguments[flag + 1])
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class FixtureDelegate: NSObject, NSApplicationDelegate {
    let token: String
    var windows: [NSWindow] = []

    init(token: String) { self.token = token }

    func applicationDidFinishLaunching(_ notification: Notification) {
        for (index, side) in ["A", "B"].enumerated() {
            let offset = CGFloat(index * 75)
            let window = NSWindow(contentRect: CGRect(x: 80 + offset, y: 100 + offset, width: 310, height: 240),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "cowwai Acceptance \(token) Companion \(side)"
            window.isRestorable = false
            window.isReleasedWhenClosed = false
            window.minSize = CGSize(width: 235, height: 140)
            let editor = NSTextField()
            editor.setAccessibilityLabel("Companion \(side) typing")
            editor.translatesAutoresizingMaskIntoConstraints = false
            if let content = window.contentView {
                content.addSubview(editor)
                NSLayoutConstraint.activate([
                    editor.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
                    editor.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
                    editor.topAnchor.constraint(equalTo: content.topAnchor, constant: 40)
                ])
            }
            window.initialFirstResponder = editor
            windows.append(window)
            window.orderFrontRegardless()
        }
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}
