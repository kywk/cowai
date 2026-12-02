import AppKit
import ApplicationServices
import CowwaiCore
import CowwaiFocus
import CowwaiRecovery
import Testing
import os
@testable import CowwaiApp

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RecoveryWriteTests {
    private let a = GroupID("a")
    private let b = GroupID("b")
    private let windowA = WindowID(processID: 42, token: "safari-a")
    private let windowB = WindowID(processID: 42, token: "safari-b")
    private let otherA = WindowID(processID: 84, token: "editor-a")
    private let memberA = SavedMember(identity: .init(appID: "com.apple.Safari", documentID: "file:///a"))
    private let memberB = SavedMember(identity: .init(appID: "com.apple.Safari", documentID: "file:///b"))
    private let otherMemberA = SavedMember(identity: .init(appID: "example.editor", documentID: "file:///editor"))

    @Test func recentFocusUsesTheFirstDeadlineAndWritesTheLatestSnapshotOffMain() async throws {
        try await withRecovery { app, store, clock, writes in
            let initial = try #require(app.recovery.saved)
            #expect(initial.groups.map(\.members) == [[memberA, otherMemberA], [memberB]])
            let safari = try #require(FocusWindow(element: AXUIElementCreateApplication(windowA.processID)))
            let editor = try #require(FocusWindow(element: AXUIElementCreateApplication(otherA.processID)))
            try app.model.assign(windowA, to: a)
            try app.model.assign(otherA, to: a)
            try app.model.assign(windowB, to: b)

            app.recordUserFocus(safari, registeredID: windowA, at: 0)
            #expect(app.recovery.saved?.groups[0].recentMemberIDs == [memberA.id])
            #expect(clock.deadline == .milliseconds(250))
            clock.advance(by: .milliseconds(100))
            app.recordUserFocus(safari, registeredID: windowB, at: 100)
            clock.advance(by: .milliseconds(149))
            app.recordUserFocus(editor, registeredID: otherA, at: 249)
            #expect(app.recovery.saved?.groups.map(\.recentMemberIDs) == [[otherMemberA.id, memberA.id], [memberB.id]])
            #expect(clock.deadline == .milliseconds(250))
            #expect(writes.count == 0)
            #expect(try store.load() == initial)

            clock.advance(by: .milliseconds(1))
            var attempts = writes.attempts.makeAsyncIterator()
            let write = try #require(await attempts.next())
            #expect(write.state == app.recovery.saved)
            #expect(!write.wasOnMainThread)
            write.finish()
            let saved = await app.recovery.flush()
            #expect(saved)
            #expect(writes.count == 1)
            #expect(CoordinatorRecovery(store: store).saved == write.state)
        }
    }

    @Test func olderWriteCannotCompleteQuitWithDeletionAndLayoutStillPending() async throws {
        let settings = AppState(groups: [.init(id: a.rawValue, name: "New name", shortcut: nil)])
        try await withRecovery(settings: settings) { app, store, clock, writes in
            // Focus also repairs the stale group name, making this first edit structural.
            app.recordRecoveryFocus(windowA, in: a)
            #expect(clock.deadline == nil)
            var attempts = writes.attempts.makeAsyncIterator()
            let old = try #require(await attempts.next())
            #expect(old.state.groups[0].name == "New name")

            app.recordRecoveryFocus(windowB, in: b)
            #expect(clock.deadline == .milliseconds(250))
            app.delete(b)
            #expect(clock.deadline == nil)
            let site = RecoveryLocation.desktop(space: UUID(), display: UUID())
            let area = CGRect(x: 0, y: 24, width: 800, height: 600)
            let layout = SavedLayout(location: site.placementLocation, visibleFrame: area, splitTree: .pane(memberA.id))
            #expect(app.recovery.capture(layout, at: .init(group: a, location: site), members: [memberA.id]))
            app.recordRecoveryFocus(otherA, in: a)
            #expect(clock.deadline == nil)
            #expect(app.recovery.saved?.groups.map(\.id) == [a.rawValue])

            var replies: [Bool] = []
            let quit = AsyncStream<Bool>.makeStream()
            let decision = app.requestQuit {
                replies.append($0)
                quit.continuation.yield($0)
            }
            #expect(decision == .terminateLater)
            #expect(writes.count == 1)
            old.finish()
            let latest = try #require(await attempts.next())
            #expect(replies.isEmpty)
            #expect(try store.load() == old.state)
            #expect(latest.state.groups.map(\.id) == [a.rawValue])
            #expect(latest.state.groups.first?.layouts == [layout])
            #expect(latest.state.groups.first?.recentMemberIDs == [otherMemberA.id, memberA.id])
            latest.finish()

            var quitReplies = quit.stream.makeAsyncIterator()
            let saved = await quitReplies.next()
            #expect(saved == true)
            #expect(replies == [true])
            #expect(writes.count == 2)
            #expect(CoordinatorRecovery(store: store).saved == latest.state)
        }
    }

    @Test func normalQuitFlushesBeforeTheFocusDeadlineAndFreezesEdits() async throws {
        try await withRecovery { app, store, clock, writes in
            let initial = try #require(app.recovery.saved)
            app.recordRecoveryFocus(windowA, in: a)
            let latest = try #require(app.recovery.saved)
            #expect(latest != initial)
            #expect(clock.deadline == .milliseconds(250))

            let quit = AsyncStream<Bool>.makeStream()
            let decision = app.requestQuit { _ = quit.continuation.yield($0) }
            #expect(decision == .terminateLater)
            #expect(clock.deadline == nil)
            app.delete(a)
            app.recovery.update(initial)
            #expect(app.model.groups[a] != nil)
            #expect(app.recovery.saved == latest)

            var attempts = writes.attempts.makeAsyncIterator()
            let write = try #require(await attempts.next())
            #expect(write.state == latest)
            write.finish()
            var quitReplies = quit.stream.makeAsyncIterator()
            let saved = await quitReplies.next()
            #expect(saved == true)
            #expect(writes.count == 1)
            #expect(CoordinatorRecovery(store: store).saved == latest)
        }
    }

    enum FailedQuitChoice: CaseIterable { case retryQuit, retrySave, resumeWithEdit, discard }

    @Test(arguments: FailedQuitChoice.allCases)
    func failedQuitKeepsTheLatestSnapshotUntilRetryOrDiscard(_ choice: FailedQuitChoice) async throws {
        try await withRecovery { app, store, clock, writes in
            let initial = try #require(app.recovery.saved)
            app.rename(a, to: "Renamed")
            var attempts = writes.attempts.makeAsyncIterator()
            let old = try #require(await attempts.next())
            app.recordRecoveryFocus(windowA, in: a)
            app.recordRecoveryFocus(windowB, in: b)
            let latest = try #require(app.recovery.saved)
            #expect(old.state != latest)

            let quit = AsyncStream<Bool>.makeStream()
            var replies = quit.stream.makeAsyncIterator()
            let decision = app.requestQuit { _ = quit.continuation.yield($0) }
            #expect(decision == .terminateLater)
            old.finish(succeeding: false)
            let firstReply = await replies.next()
            try #require(firstReply == false)
            #expect(app.recovery.canRetrySave)
            #expect(app.recovery.status != nil)
            #expect(app.recovery.hasPendingWrites)
            #expect(app.recovery.saved == latest)
            #expect(try store.load() == initial)
            #expect(writes.count == 1)

            switch choice {
            case .discard:
                app.discardAfterFailedQuit()
                let discard = app.requestQuit { _ in Issue.record("Discard should quit immediately") }
                #expect(discard == .terminateNow)
                #expect(!app.recovery.hasPendingWrites)
                #expect(writes.count == 1)
                #expect(try store.load() == initial)
                return
            case .retryQuit:
                let retry = app.requestQuit { _ = quit.continuation.yield($0) }
                #expect(retry == .terminateLater)
            case .retrySave:
                app.continueAfterFailedQuit()
                app.recovery.retrySaving()
            case .resumeWithEdit:
                app.continueAfterFailedQuit()
                app.recordRecoveryFocus(otherA, in: a)
                #expect(clock.deadline == nil)
                #expect(app.recovery.saved?.groups[0].recentMemberIDs == [otherMemberA.id, memberA.id])
            }

            let retried = try #require(await attempts.next())
            #expect(retried.state == app.recovery.saved)
            #expect(app.recovery.status != nil)
            retried.finish()
            let saved: Bool
            if choice == .retryQuit {
                saved = await replies.next() == true
            } else {
                saved = await app.recovery.flush()
            }
            #expect(saved)
            #expect(app.recovery.status == nil)
            #expect(writes.count == 2)
            #expect(try store.load() == retried.state)
        }
    }

    private func withRecovery(settings: AppState = AppState(),
                              _ exercise: @MainActor (CowwaiCoordinator, RecoveryStore, ManualClock, ControlledWrites) async throws -> Void)
        async throws {
        let suite = "cowwai-recovery-writer-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = RecoveryStore(fileURL: directory.appendingPathComponent("recovery.json"))
        // Version 1 predates the writer and permits omitted optional member titles.
        let legacy = """
        {"version":1,"groups":[
          {"id":"a","name":"Planning","members":[
            {"id":"\(memberA.id)","identity":{"appID":"com.apple.Safari","documentID":"file:///a"}},
            {"id":"\(otherMemberA.id)","identity":{"appID":"example.editor","documentID":"file:///editor"}}
          ],"layouts":[],"recentMemberIDs":[]},
          {"id":"b","name":"Writing","members":[
            {"id":"\(memberB.id)","identity":{"appID":"com.apple.Safari","documentID":"file:///b"}}
          ],"layouts":[],"recentMemberIDs":[]}
        ]}
        """
        try Data(legacy.utf8).write(to: store.fileURL)
        let appStore = AppStateStore(defaults: defaults)
        appStore.save(settings)
        let clock = ManualClock()
        let writes = ControlledWrites(store: store)
        let writer = RecoveryWriter(save: { try writes.save($0) }, schedule: clock.schedule)
        let recovery = CoordinatorRecovery(store: store, writer: writer)
        let app = CowwaiCoordinator(store: appStore, recovery: recovery)
        recovery.reconcile(RecoveryCensus(windows: [windowA: .init(identity: memberA.identity),
                                                   otherA: .init(identity: otherMemberA.identity),
                                                   windowB: .init(identity: memberB.identity)]))
        try await exercise(app, store, clock, writes)
    }
}

@MainActor
private final class ManualClock {
    private var now: Duration = .zero
    private var scheduled: (deadline: Duration, action: @MainActor () -> Void)?
    var deadline: Duration? { scheduled?.deadline }

    func schedule(_ delay: Duration, _ action: @escaping @MainActor () -> Void) -> RecoveryWriter.Cancel {
        scheduled = (now + delay, action)
        return { [weak self] in self?.scheduled = nil }
    }

    func advance(by interval: Duration) {
        now += interval
        guard let scheduled, now >= scheduled.deadline else { return }
        self.scheduled = nil
        scheduled.action()
    }
}

private struct ControlledWrites: Sendable {
    struct Attempt: Sendable {
        let state: RecoveryState
        let wasOnMainThread = Thread.isMainThread
        private let shouldSave = OSAllocatedUnfairLock(initialState: false)
        private let response = DispatchSemaphore(value: 0)

        init(state: RecoveryState) { self.state = state }

        func finish(succeeding: Bool = true) {
            shouldSave.withLock { $0 = succeeding }
            response.signal()
        }

        func waitForResponse() throws {
            guard response.wait(timeout: .now() + .seconds(10)) == .success else { throw WriteError.noResponse }
            guard shouldSave.withLock({ $0 }) else { throw WriteError.failed }
        }
    }

    private enum WriteError: Error { case failed, noResponse }
    private let store: RecoveryStore
    private let arrivals = AsyncStream<Attempt>.makeStream()
    private let attemptsStarted = OSAllocatedUnfairLock(initialState: 0)
    var attempts: AsyncStream<Attempt> { arrivals.stream }
    var count: Int { attemptsStarted.withLock { $0 } }

    init(store: RecoveryStore) { self.store = store }

    func save(_ state: RecoveryState) throws {
        let attempt = Attempt(state: state)
        attemptsStarted.withLock { $0 += 1 }
        arrivals.continuation.yield(attempt)
        try attempt.waitForResponse()
        try store.save(state)
    }
}
