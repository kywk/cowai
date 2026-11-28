import Foundation

/// Bridges native callbacks that are dispatched on the main thread.
func withMainRunLoop<T: Sendable>(_ operation: @MainActor () -> T) -> T {
    if #available(macOS 14.0, *) {
        return MainActor.assumeIsolated(operation)
    }

    // Swift 5.9 only provides assumeIsolated on macOS 14 and newer.
    precondition(Thread.isMainThread)
    return withoutActuallyEscaping(operation) { operation in
        let call = unsafeBitCast(operation, to: (() -> T).self)
        return call()
    }
}
