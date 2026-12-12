import Foundation

/// The coordinator serializes entire passes, including their suspension points.
@MainActor
final class ReminderReconciler {
    let journalStore: any ReminderJournalStore
    private let notifications: any ReminderNotificationStore
    private let policy: ReminderPolicy
    private let now: () -> Date

    init(notifications: any ReminderNotificationStore, journalStore: any ReminderJournalStore,
         policy: ReminderPolicy, now: @escaping () -> Date) {
        self.notifications = notifications
        self.journalStore = journalStore
        self.now = now
        self.policy = policy
    }

    func reconcile(_ update: ReminderUpdate) async throws -> ReminderJournal {
        try policy.validate()
        let intent = try update.persist(in: journalStore, notifications: notifications, policy: policy, at: now())
        var journal = intent.journal
        let candidates = journal.batches.values.flatMap(\.reminders)
        let horizon = journal.batches.values.compactMap(\.evaluatedThrough).min()
        if journal.isPaused {
            // Cancellation needs neither free slots nor permission to add new requests.
            try Task.checkCancellation()
            let owned = try await notifications.pending()
            let ids = try indexed(owned).keys
            try Task.checkCancellation()
            if !ids.isEmpty { try await notifications.remove(Array(ids)) }
            let verifiedAt = try await verify([], allowExtra: false)
            let empty = ReminderPlan(reminders: [], coverageEnd: nil, warning: nil)
            journal.planned = empty
            journal.recordOutcome(for: empty, candidates: candidates, horizon: horizon,
                                  elapsedIDs: intent.elapsedIDs, warningsEnabled: false, verifiedAt: verifiedAt)
            journal.needsReconciliation = false
            try journalStore.save(journal)
            return journal
        }
        let otherCount = try await notifications.otherPendingCount()
        try Task.checkCancellation()
        guard otherCount >= 0 else { throw ReminderSchedulingError.invalidStoreSnapshot }
        if otherCount >= ReminderPolicy.maximumPendingCount && (!candidates.isEmpty || horizon != nil) {
            for reminder in candidates {
                journal.recordUnselected(reminder, at: now())
            }
            try journalStore.save(journal)
            throw ReminderSchedulingError.noCapacity
        }

        let plan = ReminderPlan.make(candidates: candidates, horizon: horizon, now: now(),
                                     otherPendingCount: otherCount, previous: journal, policy: policy)
        if !plan.reminders.isEmpty || plan.warning != nil {
            try await notifications.checkSchedulingAuthorization()
        }
        journal.planned = plan
        let selectedIDs = Set(plan.reminders.map(\.id))
        for reminder in candidates where !selectedIDs.contains(reminder.id) && reminder.date > now() {
            journal.recordUnselected(reminder, at: now())
        }
        try journalStore.save(journal)

        try Task.checkCancellation()
        let snapshot = try await notifications.pending()
        try Task.checkCancellation()
        let pending = try indexed(snapshot)
        let obsolete = snapshot.compactMap { reminder in
            reminder.id == policy.warningID || selectedIDs.contains(reminder.id) ? nil : reminder.id
        }
        try await notifications.remove(obsolete)
        for reminder in plan.reminders {
            try Task.checkCancellation()
            if reminder.date > now(), pending[reminder.id] != reminder {
                try await submit(reminder, journal: &journal)
            }
        }

        // Keep the old warning in place until ordinary reminders have been verified.
        let ordinaryVerifiedAt = try await verify(plan.reminders, allowExtra: true)
        for reminder in plan.reminders where reminder.date > ordinaryVerifiedAt {
            journal.record(reminder, at: ordinaryVerifiedAt, state: .scheduled)
        }
        try journalStore.save(journal)
        try await updateWarning(plan.warning, pending: pending[policy.warningID], journal: &journal)

        try Task.checkCancellation()
        let expected = plan.reminders + (plan.warning.map { [$0] } ?? [])
        let verifiedAt = try await verify(expected, allowExtra: false)
        if expected.contains(where: { $0.date > verifiedAt }) {
            try await notifications.checkSchedulingAuthorization()
        }
        try Task.checkCancellation()
        journal.recordOutcome(for: plan, candidates: candidates, horizon: horizon,
                              elapsedIDs: intent.elapsedIDs, warningsEnabled: policy.coverageWarningsEnabled,
                              verifiedAt: verifiedAt)
        journal.needsReconciliation = false
        journal.lastSuccessfulRefill = now()
        try journalStore.save(journal)
        return journal
    }

    private func submit(_ reminder: LocalReminder, journal: inout ReminderJournal) async throws {
        // Persist uncertainty before handing the request to the system.
        journal.record(reminder, at: now(), state: .awaitingScheduling, reason: .schedulingUnconfirmed)
        try journalStore.save(journal)
        do {
            try await notifications.add(reminder)
        } catch {
            journal.record(reminder, at: now(), state: .awaitingScheduling,
                           reason: error is CancellationError ? .schedulingUnconfirmed : .submissionFailed,
                           detail: error.localizedDescription)
            do {
                try journalStore.save(journal)
            } catch let persistenceError {
                throw ReminderSchedulingError.diagnosticPersistenceFailed(
                    operation: error, persistence: persistenceError)
            }
            throw error
        }
    }

    private func updateWarning(_ warning: LocalReminder?, pending: LocalReminder?,
                               journal: inout ReminderJournal) async throws {
        guard let warning else {
            try await notifications.remove([policy.warningID])
            return
        }
        if pending != warning {
            journal.warningAttempt = warning
            try journalStore.save(journal)
            try Task.checkCancellation()
            try await notifications.add(warning)
        }
        _ = try await verify([warning], allowExtra: true)
    }

    private func indexed(_ reminders: [LocalReminder]) throws -> [String: LocalReminder] {
        try Dictionary(reminders.map { ($0.id, $0) }, uniquingKeysWith: { _, _ in
            throw ReminderSchedulingError.invalidStoreSnapshot
        })
    }

    private func verify(_ expected: [LocalReminder], allowExtra: Bool) async throws -> Date {
        let actual = try await notifications.pending()
        try Task.checkCancellation()
        let instant = now()
        let desired = try indexed(expected.filter { $0.date > instant })
        let observed = try indexed(actual.filter { $0.date > instant })
        let missing = desired.keys.filter { observed[$0] == nil }.sorted()
        let unexpected = allowExtra ? [] : observed.keys.filter { desired[$0] == nil }.sorted()
        let changed = desired.keys.filter { observed[$0] != nil && observed[$0] != desired[$0] }.sorted()
        if !missing.isEmpty || !unexpected.isEmpty || !changed.isEmpty {
            throw ReminderSchedulingError.verificationMismatch(missing: missing, unexpected: unexpected, changed: changed)
        }
        return instant
    }
}
