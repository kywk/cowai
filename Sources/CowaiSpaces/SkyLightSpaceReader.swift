import CoreFoundation
import Darwin
import Foundation

/// Runtime-loaded, read-only SPI. Keep the library loaded while using its symbols.
final class SkyLightSpaceReader {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopyManagedSpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

    private let library: UnsafeMutableRawPointer
    private let mainConnection: MainConnection
    private let copyManagedSpaces: CopyManagedSpaces

    init?() {
        let path = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
        guard let library = dlopen(path, RTLD_NOW | RTLD_LOCAL) else { return nil }
        guard let mainConnection = dlsym(library, "SLSMainConnectionID"),
              let copyManagedSpaces = dlsym(library, "SLSCopyManagedDisplaySpaces") else {
            dlclose(library)
            return nil
        }

        self.library = library
        self.mainConnection = unsafeBitCast(mainConnection, to: MainConnection.self)
        self.copyManagedSpaces = unsafeBitCast(copyManagedSpaces, to: CopyManagedSpaces.self)
    }

    deinit { dlclose(library) }

    func read() -> NSArray? {
        let connection = mainConnection()
        guard connection > 0,
              let result = copyManagedSpaces(connection)?.takeRetainedValue() else { return nil }
        return result as NSArray
    }
}

struct ManagedDisplaySpaces {
    let identifier: String
    let currentSpace: SpaceSnapshot.Space
    let orderedSpaces: [SpaceSnapshot.Space]

    static func decode(_ payload: NSArray, observerID: UUID) -> [Self]? {
        guard let dictionaries = payload as? [[String: Any]], !dictionaries.isEmpty else { return nil }
        let records = dictionaries.compactMap { Self($0, observerID: observerID) }
        let ids = records.flatMap { $0.orderedSpaces.map(\.id.managedID) }
        guard records.count == dictionaries.count, Set(ids).count == ids.count else { return nil }
        return records
    }

    private init?(_ dictionary: [String: Any], observerID: UUID) {
        guard let identifier = dictionary["Display Identifier"] as? String, !identifier.isEmpty,
              let current = dictionary["Current Space"] as? [String: Any],
              let currentID = Self.unsignedInteger(current["ManagedSpaceID"]),
              let spaces = dictionary["Spaces"] as? [[String: Any]] else { return nil }

        let orderedSpaces = spaces.compactMap { Self.decodeSpace($0, observerID: observerID) }
        guard orderedSpaces.count == spaces.count,
              let currentSpace = orderedSpaces.first(where: { $0.id.managedID == currentID }) else { return nil }

        if let currentType = current["type"] {
            guard let type = Self.unsignedInteger(currentType),
                  SpaceSnapshot.Space.Kind(rawType: type) == currentSpace.kind else { return nil }
        }
        if let currentUUID = current["uuid"] {
            let expected = currentSpace.id.reportedUUID?.uuidString ?? ""
            guard let value = currentUUID as? String,
                  value.caseInsensitiveCompare(expected) == .orderedSame else { return nil }
        }

        self.identifier = identifier
        self.currentSpace = currentSpace
        self.orderedSpaces = orderedSpaces
    }

    private static func decodeSpace(_ dictionary: [String: Any], observerID: UUID) -> SpaceSnapshot.Space? {
        guard let id = unsignedInteger(dictionary["ManagedSpaceID"]), id > 0,
              let type = unsignedInteger(dictionary["type"]),
              let uuidString = (dictionary["uuid"] ?? "") as? String else { return nil }
        let uuid = UUID(uuidString: uuidString)
        guard uuidString.isEmpty || uuid != nil else { return nil }

        let spaceID = NativeSpaceID(managedID: id, reportedUUID: uuid, observerID: observerID)
        return SpaceSnapshot.Space(id: spaceID, kind: .init(rawType: type))
    }

    private static func unsignedInteger(_ value: Any?) -> UInt64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return UInt64(number.stringValue)
    }

    static func match(
        _ records: [Self], to displays: [SpaceSnapshot.Display], separateSpaces: Bool
    ) -> [SpaceSnapshot.Display]? {
        let displayIDs = displays.compactMap(\.id)
        let displayUUIDs = displays.compactMap(\.uuid)
        guard !displays.isEmpty,
              Set(displayIDs).count == displays.count,
              Set(displayUUIDs).count == displays.count else { return nil }

        if !separateSpaces || displays.count == 1 {
            guard records.count == 1, let record = records.first,
                  record.identifier == "Main" ||
                    (displays.count == 1 && UUID(uuidString: record.identifier) == displayUUIDs[0]) else { return nil }

            return displays.map { record.attaching(to: $0) }
        }

        guard records.count == displays.count else { return nil }
        var recordsByUUID: [UUID: Self] = [:]
        for record in records {
            guard let uuid = UUID(uuidString: record.identifier),
                  recordsByUUID.updateValue(record, forKey: uuid) == nil else { return nil }
        }

        var matched: [SpaceSnapshot.Display] = []
        for (uuid, display) in zip(displayUUIDs, displays) {
            guard let record = recordsByUUID[uuid] else { return nil }
            matched.append(record.attaching(to: display))
        }
        return matched
    }

    private func attaching(to display: SpaceSnapshot.Display) -> SpaceSnapshot.Display {
        var result = display
        result.currentSpace = currentSpace
        result.orderedSpaces = orderedSpaces
        return result
    }
}
