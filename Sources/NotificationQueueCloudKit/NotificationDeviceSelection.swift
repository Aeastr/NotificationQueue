import Foundation

/// The shared choice and the last confirmed local state of each installation.
/// The record contains no scheduled reminder IDs, dates or content.
public struct NotificationDeviceSelection: Codable, Equatable, Sendable {
    public struct Device: Identifiable, Codable, Equatable, Sendable {
        public let id: UUID
        public let name: String
        fileprivate var appliedRevision: UUID?
        fileprivate var locallyEnabled: Bool?
    }

    public enum Status: Sendable {
        case pending, enabled, disabledLocally, excluded
    }

    public private(set) var devices: [Device] = []
    /// Nil includes future installations. An explicit set includes only those installations.
    public private(set) var selectedIDs: Set<UUID>?
    public private(set) var revision = UUID()
    // Records created before the shared switch have no value yet.
    private var enabled: Bool?
    public var notificationsEnabled: Bool { enabled ?? true }

    mutating func initializeEnabled(_ value: Bool) {
        guard enabled == nil else { return }
        enabled = value
        if !value { revision = UUID() }
    }

    mutating func setEnabled(_ value: Bool, replacing previous: UUID) throws {
        guard value != notificationsEnabled else { return }
        guard previous == revision else { throw NotificationDeviceSyncError.selectionChanged }
        enabled = value
        revision = UUID()
    }

    public func includes(_ id: UUID) -> Bool {
        selectedIDs?.contains(id) ?? true
    }

    public func status(for device: Device) -> Status {
        guard let current = devices.first(where: { $0.id == device.id }),
              current.appliedRevision == revision else { return .pending }
        guard notificationsEnabled, includes(current.id) else { return .excluded }
        return current.locallyEnabled == true ? .enabled : .disabledLocally
    }

    mutating func register(id: UUID, name: String) {
        guard !devices.contains(where: { $0.id == id }) else { return }
        let names = Set(devices.map(\.name))
        var label = name
        var suffix = 2
        while names.contains(label) {
            label = "\(name) \(suffix)"
            suffix += 1
        }
        devices.append(Device(id: id, name: label))
    }

    mutating func select(_ ids: Set<UUID>?, replacing previous: UUID) throws {
        guard previous == revision, ids?.isSubset(of: Set(devices.map(\.id))) != false else {
            throw NotificationDeviceSyncError.selectionChanged
        }
        guard ids != selectedIDs else { return }
        selectedIDs = ids
        revision = UUID()
    }

    mutating func acknowledge(id: UUID, revision applied: UUID, locallyEnabled: Bool) {
        guard applied == revision, let index = devices.firstIndex(where: { $0.id == id }) else { return }
        devices[index].appliedRevision = applied
        devices[index].locallyEnabled = locallyEnabled
    }
}

/// A snapshot is tied to both the signed-in account and this installation.
public struct NotificationDeviceSnapshot: Codable, Equatable, Sendable {
    let account: String
    public let localID: UUID
    public let selection: NotificationDeviceSelection

    /// A local switch edit survives relaunch until the next successful refresh.
    public internal(set) var pendingEnabled: Bool?
    public var notificationsEnabled: Bool { pendingEnabled ?? selection.notificationsEnabled }
    public var isSelected: Bool { selection.includes(localID) }
    public var shouldSchedule: Bool { notificationsEnabled && isSelected }

    /// Call only after the coordinator verifies the local queue for this snapshot.
    public func needsAcknowledgement(locallyEnabled: Bool) -> Bool {
        guard pendingEnabled == nil else { return false }
        var updated = selection
        updated.acknowledge(id: localID, revision: selection.revision, locallyEnabled: locallyEnabled)
        return updated != selection
    }
}

public enum NotificationDeviceSyncError: Error {
    case selectionChanged, accountChanged, invalidRecord, busy
}
