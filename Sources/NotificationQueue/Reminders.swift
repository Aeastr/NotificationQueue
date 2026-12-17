import Foundation

/// A dated local reminder with a stable identifier and optional badge value.
///
/// Dates use whole-second precision. On tvOS, supply a nonnegative badge;
/// see <doc:PlatformSupport>.
public struct LocalReminder: Codable, Equatable, Sendable {
    public let id: String
    public let date: Date
    public let title: String
    public let body: String
    public let badge: Int?
    /// Creates a reminder with a caller-supplied ID or a new UUID when omitted or nil.
    /// The ID is available immediately, before scheduling; retain it for edits and retries.
    public init(id: String? = nil, date: Date, title: String, body: String, badge: Int? = nil) {
        self.id = id ?? UUID().uuidString
        // Apple's calendar triggers have second precision. Normalize before persisting
        // so verification compares the same instant that the OS can represent.
        self.date = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
        self.title = title
        self.body = body
        self.badge = badge
    }
}

/// A replaceable group of dated reminders.
///
/// Replacing a batch leaves other batches intact. Reminder IDs must be unique
/// across all batches. See <doc:ManagingBatches>.
public struct ReminderBatch: Codable, Sendable {
    /// Stable identifier used to replace or remove this batch as a unit.
    public let id: String
    /// Complete desired contents of this batch, including reminders that may overflow the system queue.
    public let reminders: [LocalReminder]
    /// Supply this when the batch describes only a finite window of a recurring source.
    public let evaluatedThrough: Date?
    /// Creates a batch with a supplied ID, or a new UUID when omitted or nil.
    /// Retain the batch or its ID when replacing it later.
    public init(id: String? = nil, reminders: [LocalReminder], evaluatedThrough: Date? = nil) {
        self.id = id ?? UUID().uuidString
        self.reminders = reminders
        self.evaluatedThrough = evaluatedThrough
    }
}
