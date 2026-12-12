import CloudKit
import XCTest
@testable import NotificationQueue
@testable import NotificationQueueCloudKit

@MainActor
final class NotificationDeviceSyncTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let store = MemoryDevices()

    private func client(_ name: String) -> NotificationDeviceSync {
        NotificationDeviceSync(database: store, namespace: "test", deviceName: name,
                               cacheURL: folder.appendingPathComponent(name))
    }

    func testSharedSwitchPreservesSelectionAndOverridesLocalDefaults() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone = client("iPhone"), mac = client("Mac")
        try await phone.refresh()
        try await mac.refresh(initiallyEnabled: false)
        XCTAssertTrue(try XCTUnwrap(mac.snapshot).notificationsEnabled)
        let first = try XCTUnwrap(phone.snapshot)
        try await phone.select([first.localID], from: first)
        try await phone.setNotificationsEnabled(false, from: XCTUnwrap(phone.snapshot))
        try await mac.refresh()
        let disabled = try XCTUnwrap(mac.snapshot)
        XCTAssertFalse(disabled.notificationsEnabled)
        XCTAssertFalse(try XCTUnwrap(phone.snapshot).shouldSchedule)
        XCTAssertEqual(disabled.selection.selectedIDs, [first.localID])
        try await mac.setNotificationsEnabled(true, from: disabled)
        try await phone.refresh()
        XCTAssertTrue(try XCTUnwrap(phone.snapshot).shouldSchedule)
        XCTAssertFalse(try XCTUnwrap(mac.snapshot).shouldSchedule)
    }

    func testOfflineSwitchRetriesOnRefreshWithoutConfirmingOldRevision() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone = client("iPhone")
        try await phone.refresh()
        let first = try XCTUnwrap(phone.snapshot)
        store.offline = true
        do {
            try await phone.setNotificationsEnabled(false, from: first)
            XCTFail("Expected an offline save")
        } catch let error as CKError { XCTAssertEqual(error.code, .networkUnavailable) }
        let restarted = client("iPhone")
        let pending = try XCTUnwrap(restarted.snapshot)
        XCTAssertFalse(pending.shouldSchedule)
        XCTAssertFalse(pending.needsAcknowledgement(locallyEnabled: true))
        store.offline = false
        try await restarted.refresh()
        let shared = try XCTUnwrap(restarted.snapshot)
        XCTAssertNil(shared.pendingEnabled)
        XCTAssertNotEqual(first.selection.revision, shared.selection.revision)
        let mac = client("Mac")
        try await mac.refresh()
        XCTAssertFalse(try XCTUnwrap(mac.snapshot).shouldSchedule)
        XCTAssertNil(mac.snapshot?.selection.selectedIDs)
    }

    func testMigratesPreviousSwitchOnceAndRejectsConflictingOfflineEdit() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        store.data = try JSONEncoder().encode(NotificationDeviceSelection())
        let phone = client("iPhone"), mac = client("Mac")
        try await phone.refresh(initiallyEnabled: false)
        try await mac.refresh()
        XCTAssertFalse(try XCTUnwrap(mac.snapshot).notificationsEnabled)
        let old = try XCTUnwrap(phone.snapshot)
        try await mac.select([old.localID], from: XCTUnwrap(mac.snapshot))
        do {
            try await phone.setNotificationsEnabled(true, from: old)
            XCTFail("Accepted a stale revision")
        } catch NotificationDeviceSyncError.selectionChanged {}
        XCTAssertEqual(phone.snapshot?.selection, mac.snapshot?.selection)
        XCTAssertNil(phone.snapshot?.pendingEnabled)
    }

    func testOfflineMacRestoresChoiceAndAcknowledgesOnlyVerifiedQueue() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone = client("iPhone")
        let mac = client("Mac")
        try await phone.refresh()
        try await mac.refresh()
        try await phone.refresh()
        let displayed = try XCTUnwrap(phone.snapshot)
        try await phone.select([displayed.localID], from: displayed)
        try await mac.refresh()
        let muted = try XCTUnwrap(mac.snapshot)
        XCTAssertFalse(muted.isSelected)
        let restarted = client("Mac")
        store.offline = true
        do {
            try await restarted.refresh()
            XCTFail("Expected a network failure")
        } catch let e as CKError { XCTAssertEqual(e.code, .networkUnavailable) }
        XCTAssertEqual(restarted.snapshot, muted)
        store.offline = false
        var journal = ReminderJournal()
        journal.schedulingPaused = true
        do {
            try await restarted.acknowledge(muted, journal: journal, locallyEnabled: true)
            XCTFail("Removal was never verified")
        } catch NotificationDeviceSyncError.selectionChanged {}
        journal.needsReconciliation = false
        try await restarted.acknowledge(muted, journal: journal, locallyEnabled: true)
        try await phone.refresh()
        let choice = try XCTUnwrap(phone.snapshot?.selection)
        XCTAssertEqual(choice.status(for: choice.devices[1]), .excluded)
        let writes = store.writeCount
        try await restarted.refresh()
        XCTAssertEqual(store.writeCount, writes)
    }

    func testConflictMergesRegistrationAndRejectsStaleSelection() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let phone = client("iPhone")
        try await phone.refresh()
        let state = try XCTUnwrap(phone.snapshot)
        let mac = client("Mac")
        store.conflictOnSave = true
        try await mac.refresh()
        try await phone.select([state.localID], from: state)
        XCTAssertEqual(phone.snapshot?.selection.devices.count, 2)
        do {
            try await mac.select([], from: XCTUnwrap(mac.snapshot))
            XCTFail("A stale edit replaced a newer selection")
        } catch NotificationDeviceSyncError.selectionChanged {}
        XCTAssertEqual(phone.snapshot?.selection, mac.snapshot?.selection)
    }

    func testInterruptedRegistrationAndAccountChange() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = client("iPad")
        store.dropResponse = true
        do {
            try await first.refresh()
            XCTFail("Expected a lost response")
        } catch is CancellationError {}
        let restored = client("iPad")
        try await restored.refresh()
        let old = try XCTUnwrap(restored.snapshot)
        XCTAssertEqual(old.selection.devices.count, 1)
        store.user = "different"
        store.data = nil
        do {
            try await restored.refresh()
            XCTFail("The old account was retained")
        } catch NotificationDeviceSyncError.accountChanged {}
        XCTAssertNil(restored.snapshot)
        try await restored.refresh()
        let current = try XCTUnwrap(restored.snapshot)
        XCTAssertNotEqual(current.localID, old.localID)
        XCTAssertEqual(current.selection.devices.count, 1)
    }
}

@MainActor
private final class MemoryDevices: DeviceDatabase {
    var user = "user"
    var data: Data?
    var offline = false
    var conflictOnSave = false
    var dropResponse = false
    var writeCount = 0
    func account() async throws -> String { user }
    func subscribe(recordType: String, subscriptionID: String) async throws {}
    func fetch(_ id: CKRecord.ID) async throws -> CKRecord {
        if offline { throw CKError(.networkUnavailable) }
        guard let data else { throw CKError(.unknownItem) }
        let record = CKRecord(recordType: "NQDeviceSelection", recordID: id)
        record["payload"] = data as NSData
        return record
    }
    func save(_ record: CKRecord) async throws {
        if conflictOnSave {
            conflictOnSave = false
            throw CKError(.serverRecordChanged)
        }
        writeCount += 1
        data = record["payload"] as? Data
        if dropResponse {
            dropResponse = false
            throw CancellationError()
        }
    }
}
