import Foundation

/// The selected reminders, generation boundary, and optional safety warning for a scheduling pass.
public struct ReminderPlan: Codable, Sendable {
    public let reminders: [LocalReminder]
    /// Earliest omitted reminder, or the end of the period we inspected.
    public let coverageEnd: Date?
    public let warning: LocalReminder?

    static func make(candidates: [LocalReminder], horizon: Date?, now: Date,
                     otherPendingCount: Int, previous: ReminderJournal, policy: ReminderPolicy) -> Self {
        let available = ReminderPolicy.maximumPendingCount - otherPendingCount
        let capacity = max(0, min(policy.pendingBudget, available))
        let sorted = candidates.filter { $0.date > now }.sorted {
            $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date
        }
        let needsWarningSlot = policy.coverageWarningsEnabled && (horizon != nil || sorted.count > capacity)
        let selected = Array(sorted.prefix(max(0, capacity - (needsWarningSlot ? 1 : 0))))
        let omitted = sorted.dropFirst(selected.count).first?.date
        let boundary = [omitted, horizon].compactMap { $0 }.min()
        var warning: LocalReminder?
        if let boundary, capacity > 0, policy.coverageWarningsEnabled {
            let remaining = boundary.timeIntervalSince(now)
            // Do not nag again within the same low-coverage episode, even after restart.
            let alreadyWarned = [previous.warningDate, previous.warningAttempt?.date]
                .compactMap { $0 }.contains { $0 <= now }
            let recovered = remaining > policy.recoveryInterval
                && boundary > (previous.coverageEnd ?? .distantPast)
            if !alreadyWarned || recovered {
                let lead = min(policy.warningLeadTime, max(0, remaining / 2))
                var date = max(now.addingTimeInterval(1), boundary.addingTimeInterval(-lead))
                // An unchanged boundary must not slide the warning forward on each pass.
                if previous.coverageEnd == boundary, let existing = previous.warningDate, existing > now {
                    date = existing
                }
                warning = LocalReminder(id: policy.warningID, date: date,
                    title: policy.warningTitle, body: policy.warningBody)
            }
        }
        return Self(reminders: selected, coverageEnd: boundary, warning: warning)
    }
}
