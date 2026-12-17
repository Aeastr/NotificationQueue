import Foundation

/// Persists reminder batches and keeps the nearest reminders scheduled within the queue budget.
///
/// Keep one instance per journal and namespace. Updates are serialized across
/// suspension points. Your app supplies notification permission and execution
/// opportunities; see <doc:AppIntegration> and <doc:SchedulingAndRecovery>.
@MainActor
public final class NotificationCoordinator {
    private let reconciler: ReminderReconciler
    private var tail: Task<ReminderJournal, Error>?
    private var generation = 0

    /// Observes operation outcomes on the main actor. Errors still propagate through async throws.
    /// Capture the coordinator weakly if the handler needs to refer back to it.
    public var onEvent: ((ReminderEvent) -> Void)?

    /// Creates a coordinator with custom stores and an injectable clock.
    ///
    /// Use a single writer per journal and namespace. Custom store contracts are
    /// described in <doc:Customization>.
    public init(notifications: any ReminderNotificationStore, journal: any ReminderJournalStore,
                policy: ReminderPolicy, now: @escaping () -> Date = Date.init) {
        reconciler = ReminderReconciler(notifications: notifications, journalStore: journal,
                                       policy: policy, now: now)
    }

    /// Creates an Apple-backed queue with automatic coverage warnings and persistent storage.
    ///
    /// Keep this coordinator in your app's state. NotificationQueue manages the
    /// reopen-app warning without a separate scheduling call. Your app supplies
    /// permission and invokes refresh when it gets execution time.
    ///
    /// - Parameters:
    ///   - appName: The display name used in the built-in warning text.
    ///   - namespace: A stable, nonempty ownership prefix for this queue.
    ///   - journalURL: An optional custom storage file. By default, each namespace
    ///     gets its own JSON journal in the app's Application Support directory.
    ///
    /// See <doc:SwiftUIQuickStart> for app ownership and lifecycle integration.
    public convenience init(appName: String, namespace: String, journalURL: URL? = nil) {
        let policy = ReminderPolicy(appName: appName, namespace: namespace)
        let filename = namespace.utf8.map { String(format: "%02x", $0) }.joined()
        let storage = journalURL ?? URL.applicationSupportDirectory
            .appendingPathComponent("NotificationQueue", isDirectory: true)
            .appendingPathComponent(filename + ".json")
        self.init(policy: policy, journalURL: storage)
    }

    /// Creates a coordinator using Apple notifications and an atomic JSON journal.
    ///
    /// - Parameters:
    ///   - policy: Queue capacity, namespace, and coverage-warning configuration.
    ///   - journalURL: A writable file URL in your app's protected storage.
    public convenience init(policy: ReminderPolicy, journalURL: URL) {
        self.init(notifications: AppleReminderStore(namespace: policy.namespace),
                  journal: FileReminderJournal(url: journalURL), policy: policy)
    }

    /// Saves one reminder and schedules it when capacity permits.
    /// Reusing an ID updates that reminder, preserving its existing batch membership.
    /// - Returns: The reminder ID and verified journal, including pending and deferred IDs.
    /// - Throws: Validation, authorization, persistence, scheduling, or cancellation errors.
    @discardableResult
    public func schedule(_ reminder: LocalReminder) async throws -> ReminderReceipt {
        let journal = try await perform(.schedule(reminder))
        return ReminderReceipt(reminder: reminder, journal: journal)
    }

    /// Replaces an existing reminder's date and content without changing other reminders.
    /// - Throws: `reminderNotFound` if the ID is not saved, or an operation error.
    /// - Returns: Verified scheduling state after the edit.
    @discardableResult
    public func update(_ reminder: LocalReminder) async throws -> ReminderJournal {
        try await perform(.edit(reminder))
    }

    /// Cancels one saved reminder, preserving the rest of its batch and its generation boundary.
    /// - Throws: `reminderNotFound` if the ID is not saved, or an operation error.
    /// - Returns: Verified scheduling state after cancellation.
    @discardableResult
    public func removeReminder(_ id: String) async throws -> ReminderJournal {
        try await perform(.remove(id))
    }

    /// Saves a batch, generating a UUID when its ID is omitted or nil.
    /// Reusing an ID replaces the complete batch; omitted reminders are cancelled.
    /// - Returns: The batch ID, submitted batch, and verified scheduling journal.
    /// - Throws: `BatchSchedulingError`, containing the batch ID and underlying error.
    /// Retain the receipt's ID for replacement. A generated ID remains available in an error.
    @discardableResult
    public func scheduleBatch(_ id: String? = nil, reminders: [LocalReminder],
                              evaluatedThrough: Date? = nil) async throws -> BatchReceipt {
        try await scheduleBatch(ReminderBatch(id: id, reminders: reminders, evaluatedThrough: evaluatedThrough))
    }

    /// Schedules a prepared batch whose ID is already available before the operation starts.
    /// - Returns: The submitted batch and verified journal; overflow may remain deferred.
    /// - Throws: `BatchSchedulingError`, preserving the submitted ID for retry or recovery.
    @discardableResult
    public func scheduleBatch(_ batch: ReminderBatch) async throws -> BatchReceipt {
        do {
            let journal = try await update(batches: [batch])
            return BatchReceipt(batch: batch, journal: journal)
        } catch {
            throw BatchSchedulingError(batchID: batch.id, underlyingError: error)
        }
    }

    /// Schedules the complete desired contents of one named batch.
    ///
    /// A new batch identifier creates a batch. Reusing it replaces its previous reminders; other batches
    /// are preserved. An empty array cancels this batch's reminders.
    /// - Parameters:
    ///   - id: The stable identifier of the batch to replace.
    ///   - reminders: All reminders that should belong to this batch after the update.
    ///   - evaluatedThrough: The earliest possible ungenerated reminder time, when
    ///     this batch covers only a finite window of a recurring source.
    /// - Returns: Verified scheduling state, including remaining coverage.
    /// - Throws: The same persistence, validation and scheduling errors as a batch update.
    @discardableResult
    public func replaceBatch(_ id: String, with reminders: [LocalReminder],
                             evaluatedThrough: Date? = nil) async throws -> ReminderJournal {
        try await update(batches: [ReminderBatch(id: id, reminders: reminders,
                                                evaluatedThrough: evaluatedThrough)])
    }

    /// Cancels and forgets one batch while preserving all other batches.
    /// - Parameter id: The stable identifier of the batch to remove.
    /// - Returns: Verified scheduling state after the removal.
    /// - Throws: Persistence, scheduling, verification or cancellation errors.
    @discardableResult
    public func removeBatch(_ id: String) async throws -> ReminderJournal {
        try await update(removing: [id])
    }

    /// Persists complete batches, including overflow, before touching pending notifications.
    /// Reusing a batch ID replaces that batch; pass an empty batch or remove its ID to cancel it.
    ///
    /// - Parameters:
    ///   - batches: Complete replacements for the supplied batch identifiers.
    ///   - removing: Batch identifiers to remove before applying replacements.
    /// - Returns: The journal after verifying the operating system's pending queue.
    /// - Throws: Validation, persistence, scheduling, verification, or cancellation errors.
    ///
    /// Once intent has been saved, a failure leaves that intent available for a later
    /// retry. See <doc:SchedulingAndRecovery>.
    @discardableResult
    public func update(batches: [ReminderBatch] = [], removing: [String] = []) async throws -> ReminderJournal {
        try await perform(.batches(batches, removing: removing))
    }

    /// Pauses scheduling across launches or resumes it with the latest saved reminders.
    ///
    /// Pausing removes and verifies all owned pending requests, including the coverage
    /// warning. Edits and refreshes continue to update the journal while paused.
    /// Supply fresh batches on resume to replace outdated generated schedules in the
    /// same serialized operation. Omitted batches retain their future reminders.
    @discardableResult
    public func setPaused(_ paused: Bool, replacing batches: [ReminderBatch] = []) async throws -> ReminderJournal {
        try await perform(.batches(batches, removing: [], paused: paused))
    }

    private func perform(_ update: ReminderUpdate) async throws -> ReminderJournal {
        let predecessor = tail
        generation += 1
        let token = generation
        let job = Task { @MainActor [reconciler] in
            // A failed operation leaves retryable intent. Only wait for it to finish.
            _ = await predecessor?.result
            try Task.checkCancellation()
            return try await reconciler.reconcile(update)
        }
        tail = job
        defer { if generation == token { tail = nil } }
        do {
            let result = try await withTaskCancellationHandler {
                try await job.value
            } onCancel: {
                job.cancel()
            }
            onEvent?(.completed(result))
            return result
        } catch {
            onEvent?(.failed(error))
            throw error
        }
    }

    /// Reads retained per-reminder evidence without scheduling or prompting for permission.
    /// Call `refresh()` first to detect deadlines that passed while the app was not running.
    /// Results retain elapsed occurrences until that reminder ID is scheduled again.
    /// - Throws: Journal read or decoding errors.
    public func diagnostics() throws -> [ReminderDiagnostic] {
        let journal = try reconciler.journalStore.load()
        return (journal.reminderDiagnostics ?? [:]).values.sorted { $0.reminderID < $1.reminderID }
    }

    /// Replays persisted intent after interruption; never treats a background request as success.
    @discardableResult
    public func refresh() async throws -> ReminderJournal { try await update() }
}
