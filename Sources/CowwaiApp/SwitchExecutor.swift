import CowwaiCore
import Dispatch

@MainActor
enum SwitchExecutor {
    enum Outcome<Target> {
        case interrupted
        case focusUnverified
        case focused(Target)
    }

    static func run<Placement, Target>(
        _ plan: SwitchPlan, placements: [Placement],
        isCurrent: () -> Bool, arrange: (Placement) -> Void, raise: (WindowID) -> Void,
        requestFocus: () -> Target?, verifyFocus: (Target) -> Bool,
        sleep: @MainActor (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0 * 1_000_000) }
    ) async -> Outcome<Target> {
        func current() -> Bool {
            !Task.isCancelled && isCurrent()
        }

        for placement in placements {
            await nextMainQueueTurn()
            guard current() else { return .interrupted }
            arrange(placement)
        }
        for id in plan.windowsToRaise where id != plan.focusTarget {
            await nextMainQueueTurn()
            guard current() else { return .interrupted }
            raise(id)
        }
        await nextMainQueueTurn()
        guard current(), let target = requestFocus() else { return .interrupted }

        // Activation is asynchronous. Poll the actual focused window after the request.
        for _ in 0..<12 {
            do { try await sleep(25) } catch { return .interrupted }
            guard current() else { return .interrupted }
            if verifyFocus(target) { return .focused(target) }
        }
        return .focusUnverified
    }

    private static func nextMainQueueTurn() async {
        // Give pending focus and input callbacks a chance to run between window operations.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
