import CoreGraphics
import Foundation
import CowwaiRecovery
import Testing

@Suite struct CowwaiRecoveryTests {
    private let safari = "com.apple.Safari"
    private let notes = "com.apple.Notes"
    private let external = CGRect(x: -1600, y: -96, width: 1600, height: 1200)
    private let internalDisplay = CGRect(x: 0, y: 24, width: 800, height: 600)
    private let original = CGRect(x: -1400, y: 54, width: 800, height: 600)

    @Test func storeRoundTripsAndAtomicallyReplacesVersionedSnapshots() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("layouts").appendingPathComponent("recovery.json")
        let store = RecoveryStore(fileURL: url)
        let member = saved(document: "file:///report")
        let layout = externalLayout(for: member)
        let secondDesktop = SavedLayout(location: .init(spaceID: "desktop-2", displayID: "internal"),
                                        visibleFrame: internalDisplay, splitTree: .pane(member.id))
        let state = try RecoveryState(groups: [
            SavedGroup(id: "A", name: "Writing", members: [member], layouts: [layout, secondDesktop],
                       recentMemberIDs: [member.id]),
            SavedGroup(id: "B", name: "Reading", members: [saved()])
        ])

        #expect(try store.load() == nil)
        try store.save(state)
        #expect(try store.load() == state)
        #expect(try store.load()?.version == RecoveryState.currentVersion)
        let firstWrite = try Data(contentsOf: url)
        try store.save(state)
        #expect(try Data(contentsOf: url) == firstWrite)

        let empty = try RecoveryState()
        try store.save(empty)
        #expect(try store.load() == empty)

        try Data(#"{"version":99}"#.utf8).write(to: url)
        #expect(throws: RecoveryStateError.unsupportedVersion(99)) { try store.load() }
        try Data("{\"version\":1,".utf8).write(to: url)
        #expect(throws: DecodingError.self) { try store.load() }
    }

    @Test func rejectsCrossGroupMembershipAndConflictingPlacementsOnOneDesktop() throws {
        let member = saved()
        #expect(throws: RecoveryStateError.duplicateMember(member.id)) {
            try RecoveryState(groups: [
                SavedGroup(id: "A", name: "A", members: [member]),
                SavedGroup(id: "B", name: "B", members: [member])
            ])
        }

        let first = externalLayout(for: member)
        let conflicting = SavedLayout(location: .init(spaceID: first.location.spaceID, displayID: "internal"),
                                      visibleFrame: internalDisplay,
                                      placements: [SavedPlacement(memberID: member.id, frame: internalDisplay)])
        #expect(throws: RecoveryStateError.duplicatePlacement(memberID: member.id, spaceID: first.location.spaceID)) {
            try RecoveryState(groups: [SavedGroup(id: "A", name: "A", members: [member], layouts: [first, conflicting])])
        }

        let invalid = SavedLayout(location: first.location, visibleFrame: .zero)
        #expect(throws: RecoveryStateError.invalidFrame) {
            try RecoveryState(groups: [SavedGroup(id: "A", name: "A", members: [member], layouts: [invalid])])
        }
    }

    @Test func disconnectAndReconnectRecoverFromTheSameSavedFrame() throws {
        let member = saved()
        let layout = externalLayout(for: member)
        let unplugged = RecoveryTopology(visibleFrames: ["internal": internalDisplay, "another": external],
                                         primaryDisplayID: "internal")
        let fallback = try #require(unplugged.placements(for: layout).first)
        #expect(fallback.memberID == member.id)
        #expect(fallback.displayID == "internal")
        #expect(fallback.isFallback)
        #expect(fallback.frame == CGRect(x: 100, y: 99, width: 400, height: 300))
        #expect(internalDisplay.contains(fallback.frame))
        #expect(unplugged.placements(for: layout) == [fallback])

        let reconnected = RecoveryTopology(visibleFrames: ["internal": internalDisplay, "external": external],
                                           primaryDisplayID: "internal")
        let restored = try #require(reconnected.placements(for: layout).first)
        #expect(restored.displayID == "external")
        #expect(!restored.isFallback)
        #expect(restored.frame == original)

        let shifted = external.offsetBy(dx: 3200, dy: -128)
        let moved = RecoveryTopology(visibleFrames: ["external": shifted])
        #expect(moved.placements(for: layout).first?.frame == original.offsetBy(dx: 3200, dy: -128))
        #expect(layout.placements.first?.frame == original)
        #expect(layout.visibleFrame == external)
    }

    @Test func fitsOversizedWindowsAndHandlesUnavailableDisplayGeometry() throws {
        let member = saved()
        let layout = SavedLayout(location: .init(spaceID: "desktop-1", displayID: "external"), visibleFrame: external,
                                 placements: [SavedPlacement(memberID: member.id,
                                                             frame: external.insetBy(dx: -250, dy: -300))])
        let topology = RecoveryTopology(visibleFrames: ["invalid": .null, "z": external, "a": internalDisplay],
                                        primaryDisplayID: "invalid")
        let placement = try #require(topology.placements(for: layout).first)
        #expect(placement.displayID == "a")
        #expect(placement.frame == internalDisplay)
        #expect(RecoveryTopology(visibleFrames: [:]).placements(for: layout).isEmpty)
        #expect(RecoveryTopology(visibleFrames: ["external": .zero, "internal": internalDisplay])
            .placements(for: layout).isEmpty)
    }

    @Test func rebindsSameTitleWindowsByUniqueAppAndDocument() throws {
        let first = saved(document: "report-a")
        let second = saved(document: "report-b")
        let otherApp = saved(appID: notes, document: "report-a")
        let missing = saved(document: "closed-document")
        let state = try RecoveryState(groups: [
            SavedGroup(id: "A", name: "A", members: [first, otherApp]),
            SavedGroup(id: "B", name: "B", members: [second, missing])
        ])
        let windows = ["first": observed(first, title: "Renamed"), "second": observed(second),
                       "notes": observed(otherApp), "wrong-document": observed(saved(document: "other"))]
        var rebinder = WindowRebinder<String>()
        rebinder.reconcile(state, windows: windows)

        #expect(rebinder.bindings == [first.id: "first", second.id: "second", otherApp.id: "notes"])
        let unresolved = try #require(rebinder.unresolved.first)
        #expect(unresolved.groupID == "B")
        #expect(unresolved.member == missing)
        #expect(unresolved.reason == .noCandidate)
        #expect(unresolved.candidates.isEmpty)
        let previous = rebinder
        rebinder.reconcile(state, windows: windows)
        #expect(rebinder == previous)
    }

    @Test func requiresBothSidesOfADocumentMatchToBeUnique() throws {
        let duplicateSavedA = saved(document: "duplicate-saved")
        let duplicateSavedB = saved(document: "duplicate-saved")
        let duplicateLive = saved(document: "duplicate-live")
        let state = try RecoveryState(groups: [
            SavedGroup(id: "A", name: "A", members: [duplicateSavedA, duplicateLive]),
            SavedGroup(id: "B", name: "B", members: [duplicateSavedB])
        ])
        let windows = ["one": observed(duplicateSavedA), "two": observed(duplicateLive), "three": observed(duplicateLive)]
        var rebinder = WindowRebinder<String>()
        rebinder.reconcile(state, windows: windows)
        #expect(rebinder.bindings.isEmpty)
        #expect(rebinder.unresolved.map(\.reason) == Array(repeating: .ambiguousDocumentIdentity, count: 3))
        #expect(rebinder.unresolved.map { Set($0.candidates.keys) } == [Set(["one"]), Set(["two", "three"]), Set(["one"])])

        try rebinder.select("one", for: duplicateSavedA.id, in: state, windows: windows)
        #expect(rebinder.bindings == [duplicateSavedA.id: "one"])
        let stillUnresolved = try #require(rebinder.unresolved.first { $0.member == duplicateSavedB })
        #expect(stillUnresolved.candidates.isEmpty)

        var changed = windows
        changed["replacement"] = observed(duplicateSavedA)
        rebinder.reconcile(state, windows: changed)
        #expect(rebinder.bindings == [duplicateSavedA.id: "one"])
        let remaining = try #require(rebinder.unresolved.first { $0.member == duplicateSavedB })
        #expect(Set(remaining.candidates.keys) == ["replacement"])
        #expect(remaining.reason == .ambiguousDocumentIdentity)
    }

    @Test func missingDocumentsRequireExplicitSelectionWithFreshUnclaimedCandidates() throws {
        let first = saved()
        let second = saved()
        let known = saved(document: "expected")
        let state = try RecoveryState(groups: [
            SavedGroup(id: "A", name: "A", members: [first, known]),
            SavedGroup(id: "B", name: "B", members: [second])
        ])
        let windows = ["left": observed(first), "right": observed(second),
                       "different-doc": observed(saved(document: "other")), "other-app": observed(saved(appID: notes))]
        var rebinder = WindowRebinder<String>()
        rebinder.reconcile(state, windows: windows)
        #expect(rebinder.bindings.isEmpty)
        #expect(rebinder.unresolved.allSatisfy { $0.reason == .missingDocumentIdentity })
        let knownOptions = try #require(rebinder.unresolved.first { $0.member == known })
        #expect(Set(knownOptions.candidates.keys) == ["left", "right"])

        let initial = rebinder
        #expect(throws: RecoverySelectionError.unavailableCandidate(known.id)) {
            try rebinder.select("different-doc", for: known.id, in: state, windows: windows)
        }
        #expect(throws: RecoverySelectionError.unavailableCandidate(first.id)) {
            try rebinder.select("other-app", for: first.id, in: state, windows: windows)
        }
        #expect(throws: RecoverySelectionError.unavailableCandidate(first.id)) {
            try rebinder.select("left", for: first.id, in: state, windows: windows.filter { $0.key != "left" })
        }
        #expect(rebinder == initial)

        try rebinder.select("left", for: first.id, in: state, windows: windows)
        let selected = rebinder
        try rebinder.select("left", for: first.id, in: state, windows: windows)
        #expect(rebinder == selected)
        #expect(throws: RecoverySelectionError.unavailableCandidate(second.id)) {
            try rebinder.select("left", for: second.id, in: state, windows: windows)
        }
        #expect(throws: RecoverySelectionError.memberAlreadyBound(first.id)) {
            try rebinder.select("right", for: first.id, in: state, windows: windows)
        }
        try rebinder.select("right", for: second.id, in: state, windows: windows)
        #expect(rebinder.bindings == [first.id: "left", second.id: "right"])

        rebinder.reconcile(state, windows: ["right": observed(second)])
        #expect(rebinder.bindings == [second.id: "right"])
        #expect(rebinder.unresolved.allSatisfy { $0.candidates.isEmpty })
    }

    @Test func aSingleWindowWithoutDocumentEvidenceStillRequiresAChoice() throws {
        let member = saved(document: " \n")
        let state = try RecoveryState(groups: [SavedGroup(id: "A", name: "A", members: [member])])
        let windows = ["only": observed(saved(document: "chosen"))]
        var rebinder = WindowRebinder<String>()
        rebinder.reconcile(state, windows: windows)
        #expect(rebinder.bindings.isEmpty)
        let unresolved = try #require(rebinder.unresolved.first)
        #expect(unresolved.reason == .missingDocumentIdentity)
        #expect(unresolved.candidates == windows)
    }

    private func saved(appID: String? = nil, document: String? = nil) -> SavedMember {
        SavedMember(identity: RecoveryWindowIdentity(appID: appID ?? safari, documentID: document), title: "Start Page")
    }

    private func observed(_ member: SavedMember, title: String? = nil) -> ObservedRecoveryWindow {
        ObservedRecoveryWindow(identity: member.identity, title: title ?? member.title)
    }

    private func externalLayout(for member: SavedMember) -> SavedLayout {
        SavedLayout(location: .init(spaceID: "desktop-1", displayID: "external"), visibleFrame: external,
                    placements: [SavedPlacement(memberID: member.id, frame: original)],
                    splitTree: .split(direction: .leftRight, ratio: 0.6, first: .pane(member.id), second: .pane(nil)))
    }
}
