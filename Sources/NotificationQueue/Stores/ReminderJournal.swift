import Foundation

/// Persisted batches and reconciliation state, including the last verified refill.
public struct ReminderJournal: Codable, Sendable {
    public init() {}
    // Older journals omit this field and continue to schedule normally.
    var schedulingPaused: Bool?
    /// The saved choice. Check needsReconciliation to see if removal is still pending.
    public var isPaused: Bool { schedulingPaused == true }

    public var batches: [String: ReminderBatch] = [:]
    /// Whether saved intent still requires a verified scheduling pass.
    public var needsReconciliation = true
    public var planned: ReminderPlan?
    /// Time of the last verified queue update, not a background-task request or delivery receipt.
    public var lastSuccessfulRefill: Date?
    /// Earliest omitted reminder or generation boundary from the last successful pass.
    public var coverageEnd: Date?
    /// Outcome of the last completed pass; absent before the first successful pass.
    public var lastOutcome: ReminderOutcome?
    /// Latest evidence per reminder ID, including elapsed occurrences across refreshes.
    /// Absent in older journals. Rescheduling an ID starts a new occurrence's evidence.
    public var reminderDiagnostics: [String: ReminderDiagnostic]?
    public var warningDate: Date?
    /// Persisted before handing a warning to the OS. If interrupted afterward,
    /// conservatively avoid repeating a warning that may already have fired.
    public var warningAttempt: LocalReminder?
}

extension ReminderJournal {
    mutating func record(_ reminder: LocalReminder, at date: Date, state: ReminderSchedulingState,
                         reason: ReminderDiagnosticReason? = nil, detail: String? = nil) {
        if reminderDiagnostics == nil { reminderDiagnostics = [:] }
        reminderDiagnostics?[reminder.id] = ReminderDiagnostic(reminderID: reminder.id,
            requestedDate: reminder.date, observedAt: date, state: state, reason: reason, detail: detail)
    }

    mutating func recordUnselected(_ reminder: LocalReminder, at date: Date) {
        let previous = reminderDiagnostics?[reminder.id]
        // Until removals are verified, an older request may still be pending.
        guard previous?.state != .scheduled,
              previous?.reason != .schedulingUnconfirmed,
              previous?.reason != .submissionFailed else { return }
        record(reminder, at: date, state: .deferred, reason: .capacity)
    }

    mutating func recordElapsed(_ reminder: LocalReminder, at date: Date) {
        let previous = reminderDiagnostics?[reminder.id]
        guard previous?.state != .elapsed else { return }
        let reason: ReminderDiagnosticReason
        switch previous?.state {
        case .scheduled: reason = .deliveryUnknown
        case .deferred: reason = previous?.reason == .paused ? .paused : .noVerifiedRefillBeforeDeadline
        default: reason = previous?.reason == .submissionFailed ? .submissionFailed : .schedulingUnconfirmed
        }
        record(reminder, at: date, state: .elapsed, reason: reason, detail: previous?.detail)
    }

    mutating func recordOutcome(
        for plan: ReminderPlan, candidates: [LocalReminder], horizon: Date?,
        elapsedIDs: [String], warningsEnabled: Bool, verifiedAt: Date
    ) {
        let scheduled = plan.reminders.filter { $0.date > verifiedAt }.map(\.id).sorted()
        let scheduledSet = Set(scheduled)
        var deferred: [String] = []
        var elapsed = Set(elapsedIDs)
        for reminder in candidates {
            if reminder.date <= verifiedAt {
                elapsed.insert(reminder.id)
                recordElapsed(reminder, at: verifiedAt)
            } else if !scheduledSet.contains(reminder.id) {
                deferred.append(reminder.id)
                record(reminder, at: verifiedAt, state: .deferred, reason: isPaused ? .paused : .capacity)
            }
        }

        let warningStatus: ReminderWarningStatus
        if let warning = plan.warning {
            warningStatus = warning.date > verifiedAt ? .scheduled : .elapsed
            warningDate = warning.date
            warningAttempt = nil
        } else if plan.coverageEnd == nil {
            warningStatus = .notNeeded
            warningDate = nil
            warningAttempt = nil
        } else {
            warningStatus = warningsEnabled ? .alreadyAttempted : .disabled
        }
        coverageEnd = plan.coverageEnd
        lastOutcome = ReminderOutcome(
            scheduledReminderIDs: scheduled,
            deferredReminderIDs: deferred.sorted(),
            elapsedReminderIDs: elapsed.sorted(),
            warningStatus: warningStatus,
            coverageEnd: plan.coverageEnd,
            generationBoundaryReached: horizon.map { $0 <= verifiedAt } ?? false
        )
    }
}
