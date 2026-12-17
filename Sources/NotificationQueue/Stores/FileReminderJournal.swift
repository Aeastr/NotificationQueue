import Foundation

/// Persists scheduling intent with atomic JSON file replacement.
///
/// Store the journal in protected app storage. Unreadable or corrupt data produces
/// an error rather than resetting the queue; see <doc:SchedulingAndRecovery>.
@MainActor
public final class FileReminderJournal: ReminderJournalStore {
    private let url: URL

    public init(url: URL) { self.url = url }

    public func load() throws -> ReminderJournal {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return ReminderJournal()
        }
        // Permission errors and corrupt state propagate instead of appearing to be an empty queue.
        return try JSONDecoder().decode(ReminderJournal.self, from: data)
    }

    public func save(_ journal: ReminderJournal) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                               withIntermediateDirectories: true)
        try JSONEncoder().encode(journal).write(to: url, options: .atomic)
    }
}
