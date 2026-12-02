import AppKit
import CoreFoundation
import CowwaiRecovery

@MainActor
final class RecoveryWriter {
    typealias Save = @Sendable (RecoveryState) throws -> Void
    typealias Cancel = @MainActor () -> Void
    typealias Schedule = @MainActor (Duration, @escaping @MainActor () -> Void) -> Cancel

    private struct Snapshot: Sendable {
        let revision: UInt64
        let state: RecoveryState
    }

    private static let recentWriteDelay: Duration = .milliseconds(250)
    private let queue = DispatchQueue(label: "local.cowwai.WindowManager.recovery-writer", qos: .utility)
    private let save: Save
    private let schedule: Schedule
    private var revision: UInt64 = 0
    private var persistedRevision: UInt64 = 0
    private var writing = false
    private var pending: Snapshot?
    private var pendingIsReady = false
    private var cancelScheduledWrite: Cancel?
    private var flushCompletions: [@MainActor (Bool) -> Void] = []
    private(set) var error: Error?

    init(save: @escaping Save, schedule: Schedule? = nil) {
        self.save = save
        self.schedule = schedule ?? Self.scheduleWrite
    }

    var hasPendingWrites: Bool { writing || pending != nil }

    func enqueue(_ state: RecoveryState, coalescingRecent: Bool) {
        revision += 1
        pending = Snapshot(revision: revision, state: state)
        if !coalescingRecent || error != nil || pendingIsReady || !flushCompletions.isEmpty {
            makePendingReady()
        } else if cancelScheduledWrite == nil {
            // Subsequent focus changes replace the snapshot without moving its deadline.
            cancelScheduledWrite = schedule(Self.recentWriteDelay) { [weak self] in self?.makePendingReady() }
        }
    }

    func flush(_ completion: (@MainActor (Bool) -> Void)? = nil) {
        guard hasPendingWrites else { completion?(true); return }
        if let completion { flushCompletions.append(completion) }
        makePendingReady()
    }

    func discardFailedWrite() {
        // A failed save leaves the newest snapshot pending and the queue idle.
        precondition(!writing && error != nil)
        pending = nil
    }

    private func makePendingReady() {
        cancelScheduledWrite?()
        cancelScheduledWrite = nil
        pendingIsReady = pending != nil
        startWriteIfReady()
    }

    private func startWriteIfReady() {
        guard !writing, pendingIsReady, let snapshot = pending else { return }
        pending = nil
        pendingIsReady = false
        writing = true
        queue.async { [self, save] in
            let result: Result<Void, Error> = Result { try save(snapshot.state) }
            let runLoop = CFRunLoopGetMain()
            // AppKit waits for the termination reply in modal panel mode.
            let modes = [RunLoop.Mode.default, .modalPanel, .eventTracking].map(\.rawValue)
            CFRunLoopPerformBlock(runLoop, modes as CFArray) {
                MainActor.assumeIsolated { self.didWrite(snapshot, result: result) }
            }
            CFRunLoopWakeUp(runLoop)
        }
    }

    private func didWrite(_ snapshot: Snapshot, result: Result<Void, Error>) {
        writing = false
        switch result {
        case .success:
            persistedRevision = snapshot.revision
            if persistedRevision == revision {
                error = nil
                finishFlushes(success: true)
            } else {
                startWriteIfReady()
            }
        case .failure(let failure):
            pending = pending ?? snapshot
            pendingIsReady = false
            cancelScheduledWrite?()
            cancelScheduledWrite = nil
            error = failure
            finishFlushes(success: false)
        }
    }

    private func finishFlushes(success: Bool) {
        let completions = flushCompletions
        flushCompletions.removeAll()
        for completion in completions { completion(success) }
    }

    private static func scheduleWrite(delay: Duration, action: @escaping @MainActor () -> Void) -> Cancel {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: delay)
        let task = Task {
            do { try await clock.sleep(until: deadline) } catch { return }
            guard !Task.isCancelled else { return }
            action()
        }
        return { task.cancel() }
    }
}
