import CloudKit

@MainActor
protocol DeviceDatabase {
    func account() async throws -> String
    func fetch(_ id: CKRecord.ID) async throws -> CKRecord
    func save(_ record: CKRecord) async throws
    func subscribe(recordType: String, subscriptionID: String) async throws
}

@MainActor
struct CloudKitDeviceDatabase: DeviceDatabase {
    let container: CKContainer
    private var database: CKDatabase { container.privateCloudDatabase }

    func account() async throws -> String {
        try await container.userRecordID().recordName
    }

    func fetch(_ id: CKRecord.ID) async throws -> CKRecord {
        try await database.record(for: id)
    }

    func save(_ record: CKRecord) async throws {
        _ = try await database.save(record)
    }

    func subscribe(recordType: String, subscriptionID: String) async throws {
        do {
            _ = try await database.subscription(for: subscriptionID)
        } catch let error as CKError where error.code == .unknownItem {
            let subscription = CKQuerySubscription(recordType: recordType, predicate: NSPredicate(value: true),
                subscriptionID: subscriptionID, options: [.firesOnRecordCreation, .firesOnRecordUpdate, .firesOnRecordDeletion])
            let info = CKSubscription.NotificationInfo()
            info.shouldSendContentAvailable = true
            subscription.notificationInfo = info
            _ = try await database.save(subscription)
        }
    }
}
