import CloudKit
import Foundation
import NotificationQueue

/// Coordinates a small list of installations in one user's private database.
/// Use a single instance per namespace. The host supplies execution opportunities,
/// reacts to account changes, and decides when it is safe to request permission.
@MainActor
public final class NotificationDeviceSync {
    private static let recordType = "NQDeviceSelection"
    private let database: any DeviceDatabase
    private let recordID: CKRecord.ID
    private let cacheURL: URL
    private let deviceName: String
    private var busy = false
    private var epoch = 0
    private var subscribed = false

    public let subscriptionID: CKSubscription.ID
    public private(set) var snapshot: NotificationDeviceSnapshot?

    /// Use a stable namespace shared by all participating targets and a generic
    /// platform label, such as "iPad". Duplicate labels are numbered automatically.
    public convenience init(container: CKContainer, namespace: String, deviceName: String, cacheURL: URL) {
        self.init(database: CloudKitDeviceDatabase(container: container), namespace: namespace,
                  deviceName: deviceName, cacheURL: cacheURL)
    }

    init(database: any DeviceDatabase, namespace: String, deviceName: String, cacheURL: URL) {
        self.database = database
        self.deviceName = deviceName
        self.cacheURL = cacheURL
        recordID = CKRecord.ID(recordName: "NQDevices." + namespace)
        subscriptionID = "NQChanges." + namespace
        snapshot = try? JSONDecoder().decode(NotificationDeviceSnapshot.self, from: Data(contentsOf: cacheURL))
    }

    /// Discard the previous user's local selection before refreshing a changed account.
    public func invalidateAccount() {
        epoch += 1
        subscribed = false
        snapshot = nil
        try? FileManager.default.removeItem(at: cacheURL)
    }

    /// Seed an older record from the first installation's previous setting.
    /// Subsequent refreshes use the shared value, including any queued local edit.
    public func refresh(initiallyEnabled: Bool = true) async throws {
        let previous = snapshot
        try await synchronize { selection, localID in
            selection.initializeEnabled(initiallyEnabled)
            if let previous, let pending = previous.pendingEnabled {
                guard localID == previous.localID else { throw NotificationDeviceSyncError.accountChanged }
                try selection.setEnabled(pending, replacing: previous.selection.revision)
            }
        }
    }

    /// Save the switch before contacting iCloud. A later refresh retries an offline edit.
    /// The list of selected installations stays intact while notifications are off.
    public func setNotificationsEnabled(_ enabled: Bool, from displayed: NotificationDeviceSnapshot) async throws {
        guard !busy else { throw NotificationDeviceSyncError.busy }
        guard var current = snapshot, current.localID == displayed.localID,
              current.selection.revision == displayed.selection.revision else {
            throw NotificationDeviceSyncError.selectionChanged
        }
        current.pendingEnabled = enabled
        try store(current, at: cacheURL)
        snapshot = current
        try await refresh()
    }

    /// Replace the choice shown in the UI. A concurrent edit requires a fresh choice.
    public func select(_ ids: Set<UUID>?, from displayed: NotificationDeviceSnapshot) async throws {
        guard snapshot?.pendingEnabled == nil else { throw NotificationDeviceSyncError.busy }
        try await synchronize { selection, localID in
            guard localID == displayed.localID else { throw NotificationDeviceSyncError.accountChanged }
            try selection.select(ids, replacing: displayed.selection.revision)
        }
    }

    /// Only confirm an exact revision after verifying the pending queue.
    /// A late acknowledgement returns the newer choice without confirming it.
    public func acknowledge(_ applied: NotificationDeviceSnapshot, journal: ReminderJournal,
                            locallyEnabled: Bool) async throws {
        guard snapshot?.pendingEnabled == nil, applied.pendingEnabled == nil,
              !journal.needsReconciliation, journal.isPaused == (!applied.shouldSchedule || !locallyEnabled) else {
            throw NotificationDeviceSyncError.selectionChanged
        }
        try await synchronize { selection, localID in
            guard localID == applied.localID else { throw NotificationDeviceSyncError.accountChanged }
            selection.acknowledge(id: localID, revision: applied.selection.revision, locallyEnabled: locallyEnabled)
        }
    }

    /// Call after the first successful refresh. Forward matching silent pushes to refresh().
    public func subscribe() async throws {
        guard !subscribed, snapshot != nil else { return }
        let start = epoch
        try await database.subscribe(recordType: Self.recordType, subscriptionID: subscriptionID)
        if start == epoch { subscribed = true }
    }

    private func synchronize(_ edit: (inout NotificationDeviceSelection, UUID) throws -> Void) async throws {
        guard !busy else { throw NotificationDeviceSyncError.busy }
        busy = true
        defer { busy = false }
        let start = epoch
        let account = try await database.account()
        try checkAccount(start)
        if let snapshot, snapshot.account != account {
            invalidateAccount()
            throw NotificationDeviceSyncError.accountChanged
        }
        let localID = try installationID(for: account)
        // Save against the fetched change tag. Retry registration and acknowledgements
        // on the latest record without overwriting another installation's update.
        for attempt in 0...2 {
            var record: CKRecord
            var selection: NotificationDeviceSelection
            do {
                record = try await database.fetch(recordID)
                guard let data = record["payload"] as? Data else { throw NotificationDeviceSyncError.invalidRecord }
                selection = try JSONDecoder().decode(NotificationDeviceSelection.self, from: data)
            } catch let error as CKError where error.code == .unknownItem {
                record = CKRecord(recordType: Self.recordType, recordID: recordID)
                selection = NotificationDeviceSelection()
            }
            try checkAccount(start)
            let original = selection
            selection.register(id: localID, name: deviceName)
            do {
                try edit(&selection, localID)
            } catch {
                if original.devices.contains(where: { $0.id == localID }) {
                    try cache(original, account: account, id: localID)
                }
                throw error
            }
            if original != selection {
                record["payload"] = try JSONEncoder().encode(selection) as NSData
                do {
                    try await database.save(record)
                } catch let error as CKError where error.code == .serverRecordChanged && attempt < 2 {
                    continue
                }
                try checkAccount(start)
            }
            try cache(selection, account: account, id: localID)
            return
        }
    }

    private func checkAccount(_ start: Int) throws {
        try Task.checkCancellation()
        guard start == epoch else { throw NotificationDeviceSyncError.accountChanged }
    }

    private func cache(_ selection: NotificationDeviceSelection, account: String, id: UUID) throws {
        let current = NotificationDeviceSnapshot(account: account, localID: id, selection: selection)
        guard current != snapshot else { return }
        try store(current, at: cacheURL)
        snapshot = current
    }

    private struct Identity: Codable {
        let account: String
        let id: UUID
    }

    // Persist the ID before the first save so a lost response cannot register
    // the same installation twice.
    private func installationID(for account: String) throws -> UUID {
        if let snapshot { return snapshot.localID }
        let url = cacheURL.appendingPathExtension("identity")
        if let data = try? Data(contentsOf: url),
           let known = try? JSONDecoder().decode(Identity.self, from: data), known.account == account {
            return known.id
        }
        let identity = Identity(account: account, id: UUID())
        try store(identity, at: url)
        return identity.id
    }

    private func store(_ value: some Encodable, at url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var file = url
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
        try file.setResourceValues(values)
    }
}
