<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/icon/icon-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/icon/icon.png">
    <img src="assets/icon/icon.png" alt="NotificationQueue icon" width="108" height="108">
  </picture>
</p>

<h1 align="center">NotificationQueue</h1>

<p align="center">Schedule more local reminders than the system can hold at once. NotificationQueue keeps the next ones pending and saves the rest for later.</p>

<p align="center">
  <img src="https://img.shields.io/badge/iOS%20%2F%20iPadOS-16%2B-007AFF?style=flat" alt="iOS and iPadOS 16 or later">
  <img src="https://img.shields.io/badge/Mac%20Catalyst-16%2B-007AFF?style=flat" alt="Mac Catalyst 16 or later">
  <img src="https://img.shields.io/badge/macOS-13%2B-007AFF?style=flat" alt="macOS 13 or later">
  <img src="https://img.shields.io/badge/watchOS-9%2B-007AFF?style=flat" alt="watchOS 9 or later">
  <img src="https://img.shields.io/badge/tvOS-16%2B-007AFF?style=flat" alt="tvOS 16 or later">
  <img src="https://img.shields.io/badge/visionOS-1%2B-007AFF?style=flat" alt="visionOS 1 or later">
  <img src="https://img.shields.io/badge/Swift-5.10%2B-F05138?style=flat" alt="Swift 5.10 or later">
</p>

## Installation

Add NotificationQueue with Swift Package Manager and link the `NotificationQueue` product to your app target.

```swift
.package(url: "https://github.com/Aeastr/NotificationQueue.git", from: "2.0.0")
```

If you’re upgrading from 1.x, handle `.paused` in exhaustive switches over `ReminderDiagnosticReason`. Existing journals load with scheduling enabled. Link `NotificationQueueCloudKit` only if you want to share device preferences through iCloud.

### Testing with dev

To try changes from all published branches together, choose **Branch** and enter `dev` in Xcode, or use this dependency in `Package.swift`.

```swift
.package(url: "https://github.com/Aeastr/NotificationQueue.git", branch: "dev")
```

Update the package in Xcode or run `swift package update NotificationQueue` to pick up the latest [development changes](CONTRIBUTING.md#testing-with-dev).

## Usage

Keep one coordinator per namespace. Request notification permission in your app before scheduling.

```swift
import Foundation
import NotificationQueue

@MainActor
final class StudyReminders {
    let queue = NotificationCoordinator(appName: "Study", namespace: "com.example.study")

    func scheduleBreak() async throws -> ReminderReceipt {
        let reminder = LocalReminder(
            id: "study.break",
            date: Date().addingTimeInterval(3600),
            title: "Time for a break",
            body: "Stand up and stretch."
        )
        return try await queue.schedule(reminder)
    }
}
```

Call `scheduleBreak()` again to move the same reminder. Use `try await queue.refresh()` when your app becomes active or gets background time.

## How the queue fills

With 80 reminders and an empty queue, the default budget of 60 covers the next 59 reminders and one warning to reopen the app. The remaining 21 stay in the local journal. Each refresh fills available slots and updates the warning.

On [tvOS](Sources/NotificationQueue/Documentation.docc/Integration/PlatformSupport.md), supply a badge value for each reminder. Warning alerts are off by default.

Read `journal.lastOutcome` on the returned receipt to see which reminders are pending, deferred or elapsed. The coordinator verifies pending requests with the system. Delivery depends on the device’s notification settings.

Try the [demo app](demo/README.md) to inspect overflow, replace a batch and see how the queue changes after a refill.

## Documentation

- [SwiftUI setup, permissions and refresh](Sources/NotificationQueue/Documentation.docc/Integration/SwiftUIQuickStart.md)
- [Individual reminders](Sources/NotificationQueue/Documentation.docc/Scheduling/IndividualReminders.md), [batches](Sources/NotificationQueue/Documentation.docc/Scheduling/ManagingBatches.md) and [generated schedules](Sources/NotificationQueue/Documentation.docc/Scheduling/GeneratedSchedules.md)
- [Coverage warnings](Sources/NotificationQueue/Documentation.docc/Coverage/CoverageWarnings.md) and [failure recovery](Sources/NotificationQueue/Documentation.docc/Coverage/HandlingFailures.md)
- [Pausing a queue and choosing devices with iCloud](Sources/NotificationQueue/Documentation.docc/Integration/DeviceSelection.md)
- [Custom stores and testing](Sources/NotificationQueue/Documentation.docc/Customization/Customization.md)

Build the [DocC catalog](Sources/NotificationQueue/Documentation.docc/NotificationQueue.md) in Xcode for the full API reference.

## Contributing

See the [branch and release guide](CONTRIBUTING.md) for where to start a change, how to test it and where to open a pull request.

## License

[MIT](LICENSE).
