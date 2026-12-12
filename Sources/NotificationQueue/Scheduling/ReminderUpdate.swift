import Foundation

/// One serialized change to saved reminders. A refresh is an empty batch update.
enum ReminderUpdate {
    case batches([ReminderBatch], removing: [String], paused: Bool? = nil)
    case schedule(LocalReminder)
    case edit(LocalReminder)
    case remove(String)

    private static let individualBatchID = "__notificationqueue.individual"

    @MainActor
    func persist(
        in store: any ReminderJournalStore,
        notifications: any ReminderNotificationStore,
        policy: ReminderPolicy,
        at date: Date
    ) throws -> (journal: ReminderJournal, elapsedIDs: [String]) {
        let submitted = try validatedInput(at: date)
        var journal = try store.load()
        if case let .batches(_, _, paused?) = self { journal.schedulingPaused = paused }

        // Record elapsed occurrences before an edit can reuse their IDs.
        var elapsedIDs: [String] = []
        for batch in journal.batches.values {
            for reminder in batch.reminders where reminder.date <= date {
                journal.recordElapsed(reminder, at: date)
                elapsedIDs.append(reminder.id)
            }
        }

        try apply(to: &journal.batches, warningID: policy.warningID)
        let retainedIDs = try validate(journal.batches, warningID: policy.warningID)
        try notifications.validate(journal.batches.values.flatMap(\.reminders))

        for reminder in submitted {
            journal.record(reminder, at: date, state: .awaitingScheduling)
        }
        journal.reminderDiagnostics = journal.reminderDiagnostics?.filter {
            $0.value.state == .elapsed || retainedIDs.contains($0.key)
        }
        if !elapsedIDs.isEmpty {
            journal.batches = journal.batches.mapValues { batch in
                ReminderBatch(id: batch.id, reminders: batch.reminders.filter { $0.date > date },
                              evaluatedThrough: batch.evaluatedThrough)
            }
        }
        journal.needsReconciliation = true
        try store.save(journal)
        return (journal, elapsedIDs)
    }

    // Validate the merged queue so a replacement can reuse IDs removed in the same update.
    private func validate(_ batches: [String: ReminderBatch], warningID: String) throws -> Set<String> {
        var ids = Set<String>()
        for batch in batches.values {
            guard !batch.id.isEmpty, batch.evaluatedThrough?.timeIntervalSince1970.isFinite != false else {
                throw ReminderSchedulingError.invalidBatch
            }
            for reminder in batch.reminders {
                guard !reminder.id.isEmpty, reminder.id != warningID, ids.insert(reminder.id).inserted,
                      reminder.date.timeIntervalSince1970.isFinite, (reminder.badge ?? 0) >= 0 else {
                    throw ReminderSchedulingError.invalidBatch
                }
            }
        }
        return ids
    }

    private func validatedInput(at date: Date) throws -> [LocalReminder] {
        let submitted: [LocalReminder]
        switch self {
        case let .batches(batches, removing, _):
            guard Set(batches.map(\.id)).count == batches.count,
                  removing.allSatisfy({ !$0.isEmpty && $0 != Self.individualBatchID }),
                  batches.allSatisfy({ $0.id != Self.individualBatchID }) else {
                throw ReminderSchedulingError.invalidBatch
            }
            submitted = batches.flatMap(\.reminders)
        case .schedule(let reminder), .edit(let reminder):
            submitted = [reminder]
        case .remove:
            return []
        }
        let expired = submitted.compactMap { $0.date <= date ? $0.id : nil }
        guard expired.isEmpty else {
            throw ReminderSchedulingError.expiredReminders(identifiers: expired.sorted())
        }
        return submitted
    }

    private func apply(to batches: inout [String: ReminderBatch], warningID: String) throws {
        let id: String
        let replacement: LocalReminder?
        switch self {
        case let .batches(replacements, removing, _):
            for id in removing { batches.removeValue(forKey: id) }
            for batch in replacements { batches[batch.id] = batch }
            return
        case .schedule(let reminder), .edit(let reminder):
            id = reminder.id
            replacement = reminder
        case .remove(let identifier):
            id = identifier
            replacement = nil
        }
        guard !id.isEmpty, id != warningID else { throw ReminderSchedulingError.invalidBatch }
        let matches = batches.values.filter { $0.reminders.contains { $0.id == id } }
        guard matches.count <= 1 else { throw ReminderSchedulingError.invalidBatch }

        let batch: ReminderBatch
        if let existing = matches.first {
            batch = existing
        } else if case .schedule = self {
            batch = batches[Self.individualBatchID] ?? ReminderBatch(id: Self.individualBatchID, reminders: [])
        } else {
            throw ReminderSchedulingError.reminderNotFound(identifier: id)
        }
        var contents = batch.reminders.filter { $0.id != id }
        if let replacement { contents.append(replacement) }
        batches[batch.id] = ReminderBatch(id: batch.id, reminders: contents, evaluatedThrough: batch.evaluatedThrough)
    }
}
