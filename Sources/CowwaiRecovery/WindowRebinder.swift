import Foundation

/// Metadata for one observed top-level window. Titles are display labels for the picker.
public struct ObservedRecoveryWindow: Equatable, Sendable {
    public let identity: RecoveryWindowIdentity
    public let title: String?

    public init(identity: RecoveryWindowIdentity, title: String? = nil) {
        self.identity = identity
        self.title = title
    }
}

public struct UnresolvedMember<LiveID: Hashable & Sendable>: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        case noCandidate
        case missingDocumentIdentity
        case ambiguousDocumentIdentity
    }

    public let groupID: String
    public let member: SavedMember
    public let candidates: [LiveID: ObservedRecoveryWindow]
    public let reason: Reason
}

public enum RecoverySelectionError: Error, Equatable {
    case unknownMember(UUID)
    case memberAlreadyBound(UUID)
    case unavailableCandidate(UUID)
}

/// Keep one rebinder per coordinator session. Live IDs must identify a window for its lifetime.
public struct WindowRebinder<LiveID: Hashable & Sendable>: Equatable, Sendable {
    public private(set) var bindings: [UUID: LiveID] = [:]
    public private(set) var unresolved: [UnresolvedMember<LiveID>] = []

    public init() {}

    public mutating func forgetMembers(_ memberIDs: Set<UUID>) {
        for id in memberIDs { bindings.removeValue(forKey: id) }
        unresolved.removeAll { memberIDs.contains($0.member.id) }
    }

    /// Reconcile against the complete live window census, including windows on other desktops.
    public mutating func reconcile(_ state: RecoveryState, windows: [LiveID: ObservedRecoveryWindow],
                                   incompleteAppIDs: Set<String> = [], settledAppOnly: Set<LiveID> = [],
                                   excludedAutomaticWindows: Set<LiveID> = []) {
        let members = state.groups.flatMap { group in group.members.map { (groupID: group.id, member: $0) } }
        let identities = Dictionary(uniqueKeysWithValues: members.map { ($0.member.id, $0.member.identity) })
        bindings = bindings.filter { memberID, windowID in
            guard let identity = identities[memberID] else { return false }
            if let live = windows[windowID] { return identity.appID == live.identity.appID }
            return incompleteAppIDs.contains(identity.appID)
        }

        // Count both sides before reserving windows so elimination cannot make a shared identity unique.
        let savedByIdentity = Dictionary(grouping: members, by: { $0.member.identity })
        let liveByIdentity = Dictionary(grouping: windows, by: { $0.value.identity })
        let savedByApp = Dictionary(grouping: members, by: { $0.member.identity.appID })
        let liveByApp = Dictionary(grouping: windows, by: { $0.value.identity.appID })
        var claimed = Set(bindings.values)
        for (_, member) in members where bindings[member.id] == nil {
            let identity = member.identity
            guard identity.hasAppID, !incompleteAppIDs.contains(identity.appID) else { continue }
            let match: (key: LiveID, value: ObservedRecoveryWindow)
            if identity.knownDocumentID != nil {
                guard savedByIdentity[identity]?.count == 1,
                      let matches = liveByIdentity[identity], matches.count == 1,
                      let unique = matches.first else { continue }
                match = unique
            } else {
                // The caller opts in only after observing a settled, complete application census.
                guard savedByApp[identity.appID]?.count == 1,
                      let matches = liveByApp[identity.appID], matches.count == 1,
                      let unique = matches.first, unique.value.identity.knownDocumentID == nil,
                      settledAppOnly.contains(unique.key) else { continue }
                match = unique
            }
            guard !excludedAutomaticWindows.contains(match.key), claimed.insert(match.key).inserted else { continue }
            bindings[member.id] = match.key
        }

        let available = windows.filter { !claimed.contains($0.key) }
        unresolved = members.compactMap { groupID, member in
            guard bindings[member.id] == nil else { return nil }
            let identity = member.identity
            let candidates = available.filter { identity.allowsSelection(of: $0.value.identity) }
            let reason: UnresolvedMember<LiveID>.Reason
            if candidates.isEmpty {
                reason = .noCandidate
            } else if identity.knownDocumentID == nil || !candidates.values.contains(where: { $0.identity == identity }) {
                reason = .missingDocumentIdentity
            } else {
                reason = .ambiguousDocumentIdentity
            }
            return UnresolvedMember(groupID: groupID, member: member, candidates: candidates, reason: reason)
        }
    }

    /// Validate a menu choice against a fresh census. Repeating a current choice is idempotent.
    public mutating func select(_ windowID: LiveID, for memberID: UUID, in state: RecoveryState,
                                windows: [LiveID: ObservedRecoveryWindow],
                                incompleteAppIDs: Set<String> = [], excludedAutomaticWindows: Set<LiveID> = []) throws {
        var next = self
        next.reconcile(state, windows: windows, incompleteAppIDs: incompleteAppIDs,
                       excludedAutomaticWindows: excludedAutomaticWindows)
        if let current = next.bindings[memberID] {
            guard current == windowID else { throw RecoverySelectionError.memberAlreadyBound(memberID) }
        } else {
            guard let member = next.unresolved.first(where: { $0.member.id == memberID }) else {
                throw RecoverySelectionError.unknownMember(memberID)
            }
            guard member.candidates[windowID] != nil else {
                throw RecoverySelectionError.unavailableCandidate(memberID)
            }
            next.bindings[memberID] = windowID
            next.reconcile(state, windows: windows, incompleteAppIDs: incompleteAppIDs,
                           excludedAutomaticWindows: excludedAutomaticWindows)
        }
        self = next
    }
}

private extension RecoveryWindowIdentity {
    var hasAppID: Bool { !appID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var knownDocumentID: String? {
        guard let documentID, !documentID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return documentID
    }

    func allowsSelection(of live: RecoveryWindowIdentity) -> Bool {
        guard hasAppID, appID == live.appID else { return false }
        guard let savedDocument = knownDocumentID, let liveDocument = live.knownDocumentID else { return true }
        return savedDocument == liveDocument
    }
}
