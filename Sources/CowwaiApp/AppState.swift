import Foundation

/// Durable app settings. Window identities and native desktop keys belong to the live session.
struct AppState: Codable {
    struct Group: Codable {
        let id: String
        var name: String
        var shortcut: Int?
    }

    var version = 1
    var experimentalSpaces = false
    var groups: [Group] = []
    // Keep stale recovery snapshots from bringing back deleted groups.
    var deletedGroupIDs: Set<String>? = nil
}

struct AppStateStore {
    private let defaults: UserDefaults
    private let key = "cowwai.AppState"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func load() -> AppState {
        guard let data = defaults.data(forKey: key),
              let state = try? JSONDecoder().decode(AppState.self, from: data), state.version == 1 else { return AppState() }
        return state
    }

    func save(_ state: AppState) {
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: key) }
    }
}
