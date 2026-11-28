import Foundation

struct FocusExpectations<Window: Hashable> {
    private var operationID: UInt64?
    private var deadlines: [Window: TimeInterval] = [:]

    mutating func expect(
        _ window: Window,
        operationID: UInt64,
        at now: TimeInterval,
        validFor: TimeInterval
    ) -> Bool {
        guard validFor.isFinite, validFor > 0 else { return false }
        if self.operationID != operationID {
            clear()
            self.operationID = operationID
        }
        deadlines = deadlines.filter { $0.value > now }
        deadlines[window] = now + validFor
        return true
    }

    mutating func match(_ window: Window, at now: TimeInterval) -> UInt64? {
        if let deadline = deadlines.removeValue(forKey: window), now < deadline {
            return operationID
        }
        // A different explicit selection supersedes the pending operation.
        clear()
        return nil
    }

    mutating func cancel(operationID: UInt64) {
        if self.operationID == operationID {
            clear()
        }
    }

    mutating func removeWindows(where shouldRemove: (Window) -> Bool) {
        deadlines = deadlines.filter { !shouldRemove($0.key) }
    }

    private mutating func clear() {
        operationID = nil
        deadlines.removeAll()
    }
}
