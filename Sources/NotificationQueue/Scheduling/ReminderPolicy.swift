import Foundation

/// Configures pending capacity and the warning shown when coverage is running low.
///
/// See <doc:CoverageWarnings> for timing and <doc:PlatformSupport> for tvOS defaults.
public struct ReminderPolicy: Sendable {
    // Leave one slot free while verifying reminders before replacing an existing warning.
    static let maximumPendingCount = 63

    /// Nonempty ownership prefix used by the Apple notification store.
    public let namespace: String
    /// Maximum owned pending requests, including a warning when enabled; must be between 2 and 63.
    public let pendingBudget: Int
    /// Title displayed by a coverage warning on platforms that support alerts.
    public let warningTitle: String
    /// Message asking the user to reopen the app before coverage runs out.
    public let warningBody: String
    /// Maximum warning lead time; shorter coverage uses half the remaining interval.
    public let warningLeadTime: TimeInterval
    /// Remaining coverage required, alongside an extended boundary, to rearm an elapsed warning.
    public let recoveryInterval: TimeInterval
    /// Whether the coordinator reserves space for and schedules coverage warning alerts.
    public let coverageWarningsEnabled: Bool
    /// False on tvOS, where notification alerts are unavailable; true on other supported platforms.
    public static var defaultCoverageWarningsEnabled: Bool {
        #if os(tvOS)
        false
        #else
        true
        #endif
    }
    /// Reserved reminder identifier; do not use this identifier in submitted batches.
    public var warningID: String { "__coverage" }
    /// Uses built-in reopen-app warning text and the default queue policy.
    ///
    /// Warnings are scheduled automatically when reminder coverage is finite, moved
    /// after successful refills, and suppressed when every known reminder fits.
    /// tvOS retains its default of badge-only scheduling without warning alerts.
    /// - Parameters:
    ///   - appName: The user-facing app name included in the warning title.
    ///   - namespace: A nonempty ownership prefix unique to this queue.
    public init(appName: String, namespace: String) {
        self.init(namespace: namespace,
                  warningTitle: "Open \(appName) to keep reminders going",
                  warningBody: "Your scheduled reminders are running low. Open the app to refresh upcoming reminders.")
    }

    public init(namespace: String, pendingBudget: Int = 60, warningTitle: String, warningBody: String,
                warningLeadTime: TimeInterval = 24 * 3600, recoveryInterval: TimeInterval = 48 * 3600,
                coverageWarningsEnabled: Bool = ReminderPolicy.defaultCoverageWarningsEnabled) {
        self.namespace = namespace
        self.pendingBudget = pendingBudget
        self.warningTitle = warningTitle
        self.warningBody = warningBody
        self.warningLeadTime = warningLeadTime
        self.recoveryInterval = recoveryInterval
        self.coverageWarningsEnabled = coverageWarningsEnabled
    }

    /// Validates configuration without silently clamping it or terminating the process.
    /// Scheduling operations call this before changing saved state.
    public func validate() throws {
        guard !namespace.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ReminderSchedulingError.invalidPolicy(reason: "A namespace is required.")
        }
        guard (2...Self.maximumPendingCount).contains(pendingBudget) else {
            throw ReminderSchedulingError.invalidPolicy(
                reason: "The pending budget must be between 2 and \(Self.maximumPendingCount)."
            )
        }
        guard warningLeadTime.isFinite, warningLeadTime >= 0,
              recoveryInterval.isFinite, recoveryInterval >= 0 else {
            throw ReminderSchedulingError.invalidPolicy(reason: "Warning intervals must be finite and nonnegative.")
        }
    }
}
