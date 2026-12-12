import Foundation

/// Provides pending-request access and mutations for the coordinator.
///
/// Implement this protocol to supply another transport or a test double.
@MainActor
public protocol ReminderNotificationStore {
    /// Rejects unsupported requests before the coordinator persists batch changes.
    func validate(_ reminders: [LocalReminder]) throws
    /// Throws when system authorization does not allow scheduling. Does not prompt.
    func checkSchedulingAuthorization() async throws
    /// Returns one entry per pending request, with unique IDs and the original content.
    /// Include only requests owned by this store. Duplicate IDs invalidate the snapshot.
    func pending() async throws -> [LocalReminder]
    /// Counts system requests outside this store so they can be included in the shared budget.
    func otherPendingCount() async throws -> Int
    /// Adds or replaces a request by stable identifier; reports scheduling failures by throwing.
    func add(_ reminder: LocalReminder) async throws
    /// Removes the specified owned requests without clearing another feature’s notifications.
    func remove(_ identifiers: [String]) async throws
}

public extension ReminderNotificationStore {
    func validate(_ reminders: [LocalReminder]) throws {}
    func checkSchedulingAuthorization() async throws {}
}

/// Loads and durably saves scheduling intent before queue mutations.
@MainActor
public protocol ReminderJournalStore {
    /// Loads saved intent, or returns a fresh journal when no saved state exists.
    /// Throw for unreadable or corrupted existing state.
    func load() throws -> ReminderJournal
    /// Atomically replaces saved intent and throws if it cannot be durably stored.
    func save(_ journal: ReminderJournal) throws
}
