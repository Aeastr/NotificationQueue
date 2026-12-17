import Foundation
import XCTest
@testable import NotificationQueueCloudKit

final class DeviceSelectionTests: XCTestCase {
    func testDefaultSelectionIncludesNewDevicesAndRespectsLocalOptOut() throws {
        var choice = NotificationDeviceSelection()
        let phone = UUID(), mac = UUID()
        choice.register(id: phone, name: "iPhone")
        choice.acknowledge(id: phone, revision: choice.revision, locallyEnabled: false)
        choice.register(id: mac, name: "Mac")
        XCTAssertNil(choice.selectedIDs)
        XCTAssertTrue(choice.includes(mac))
        XCTAssertEqual(choice.status(for: choice.devices[0]), .disabledLocally)
        XCTAssertEqual(choice.status(for: choice.devices[1]), .pending)
        choice.acknowledge(id: mac, revision: choice.revision, locallyEnabled: true)
        XCTAssertEqual(choice.status(for: choice.devices[1]), .enabled)
    }

    func testOfflineDeviceRemainsPendingUntilExactRevisionIsApplied() throws {
        let phone = UUID(), mac = UUID(), tablet = UUID()
        var selection = NotificationDeviceSelection()
        selection.register(id: phone, name: "iPhone")
        selection.register(id: mac, name: "Mac")
        let previous = selection.revision
        try selection.select([phone], replacing: previous)
        selection.register(id: tablet, name: "iPad")
        XCTAssertFalse(selection.includes(tablet))
        XCTAssertFalse(selection.includes(mac))
        selection.acknowledge(id: mac, revision: previous, locallyEnabled: true)
        XCTAssertEqual(selection.status(for: selection.devices[1]), .pending)
        XCTAssertThrowsError(try selection.select(nil, replacing: previous))
        selection.acknowledge(id: mac, revision: selection.revision, locallyEnabled: true)
        XCTAssertEqual(selection.status(for: selection.devices[1]), .excluded)
        try selection.select(nil, replacing: selection.revision)
        XCTAssertTrue(selection.includes(mac))
        XCTAssertEqual(selection.status(for: selection.devices[1]), .pending)
    }

    func testRegistrationAndAcknowledgementAreIdempotentAcrossRestart() throws {
        var selection = NotificationDeviceSelection()
        let phone = UUID()
        selection.register(id: phone, name: "iPhone")
        selection.register(id: phone, name: "iPhone")
        selection.register(id: UUID(), name: "iPhone")
        XCTAssertEqual(selection.devices.map(\.name), ["iPhone", "iPhone 2"])
        selection.acknowledge(id: phone, revision: selection.revision, locallyEnabled: true)
        let snapshot = NotificationDeviceSnapshot(account: "a", localID: phone, selection: selection)
        let restored = try JSONDecoder().decode(NotificationDeviceSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertEqual(snapshot, restored)
        XCTAssertFalse(restored.needsAcknowledgement(locallyEnabled: true))
        XCTAssertTrue(restored.needsAcknowledgement(locallyEnabled: false))
        XCTAssertThrowsError(try selection.select([UUID()], replacing: selection.revision))
    }
}
