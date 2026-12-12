import Foundation

public enum ReminderSchedulingError: LocalizedError {
    case diagnosticPersistenceFailed(operation: any Error, persistence: any Error)
    case verificationFailed
    case dataUnavailable
    case reminderNotFound(identifier: String)
    case invalidBatch
    case invalidPolicy(reason: String)
    case expiredReminders(identifiers: [String])
    case noCapacity
    case invalidStoreSnapshot
    case verificationMismatch(missing: [String], unexpected: [String], changed: [String])
    public var errorDescription: String? {
        switch self {
        case .diagnosticPersistenceFailed(let operation, let persistence):
            "Scheduling failed: \(operation.localizedDescription) Diagnostic persistence also failed: \(persistence.localizedDescription)"
        case .verificationFailed: "Some reminders could not be scheduled. Please try again."
        case .dataUnavailable: "Reminder data is not ready yet. Please try again."
        case .reminderNotFound(let id): "No saved reminder has the identifier: \(id)."
        case .invalidBatch: "Reminder batches must contain unique, nonempty identifiers, valid dates, and nonnegative badges."
        case .invalidPolicy(let reason): "Invalid notification policy: \(reason)"
        case .expiredReminders(let identifiers): "These reminders are no longer in the future: \(identifiers.joined(separator: ", "))."
        case .noCapacity: "No notification slots are available. Saved reminders still need scheduling."
        case .invalidStoreSnapshot: "The notification store returned an invalid pending-request snapshot."
        case .verificationMismatch(let missing, let unexpected, let changed):
            "Queue verification failed. Missing: \(missing.joined(separator: ", ")); unexpected: \(unexpected.joined(separator: ", ")); changed: \(changed.joined(separator: ", "))."
        }
    }
}
