import Darwin
import Testing
@testable import CowwaiApp
import CowwaiCore

@MainActor
struct NamingDialogTests {
    private let safariA = WindowID(processID: 42, token: "safari-a")

    enum Event: Equatable {
        case capture, prompt, save(String), resolve(WindowID), focus(WindowID)
    }

    @Test(arguments: [nil, "Renamed"] as [String?])
    func cancelAndSaveRestoreTheDocumentCapturedBeforeThePrompt(_ name: String?) {
        let dialog = NamingDialog()
        let safariB = WindowID(processID: safariA.processID, token: "safari-b")
        var currentDocument = safariA
        var events: [Event] = []

        dialog.run(
            capture: {
                events.append(.capture)
                return currentDocument
            },
            prompt: {
                events.append(.prompt)
                currentDocument = safariB
                return name
            },
            save: { events.append(.save($0)) },
            isSafeToRestore: { true },
            frontmostPID: { getpid() },
            resolve: {
                events.append(.resolve($0))
                return $0
            },
            focus: { events.append(.focus($0)) }
        )

        var expected: [Event] = [.capture, .prompt]
        if let name { expected.append(.save(name)) }
        expected.append(contentsOf: [.resolve(safariA), .focus(safariA)])
        #expect(events == expected)
    }

    enum UnsafeHandback: CaseIterable {
        case unverified, unavailable, otherAppFrontmost, anotherModal
        case switchedAwayAndBack, lostFocusDuringVerification
    }

    @Test(arguments: UnsafeHandback.allCases)
    func skipsUnsafeHandback(_ interruption: UnsafeHandback) {
        let dialog = NamingDialog()
        let otherPID: pid_t = getpid() + 1
        var frontmost = getpid()
        var verified: [WindowID] = []
        var focused: [WindowID] = []

        dialog.run(
            capture: { interruption == .unverified ? nil : safariA },
            prompt: {
                if interruption == .otherAppFrontmost { frontmost = otherPID }
                if interruption == .switchedAwayAndBack { dialog.interrupt() }
                return "Renamed"
            },
            save: { _ in },
            isSafeToRestore: { interruption != .anotherModal },
            frontmostPID: { frontmost },
            resolve: {
                verified.append($0)
                if interruption == .lostFocusDuringVerification { frontmost = otherPID }
                return interruption == .unavailable ? nil : $0
            },
            focus: { focused.append($0) }
        )

        #expect(focused.isEmpty)
        switch interruption {
        case .unavailable, .lostFocusDuringVerification:
            #expect(verified == [safariA])
        case .unverified, .otherAppFrontmost, .anotherModal, .switchedAwayAndBack:
            #expect(verified.isEmpty)
        }
    }
}
