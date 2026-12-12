# Choosing devices

Choose where an app schedules reminders while keeping each device’s queue local.

## Pause a queue

Call `try await queue.setPaused(true)` to cancel the queue’s pending reminders and coverage warning. The coordinator keeps the saved batches, including overflow and generation boundaries. It accepts edits and stays paused through refreshes and restarts. A failed removal leaves `needsReconciliation` set until a retry verifies the queue.

To resume, call `try await queue.setPaused(false)`. For generated schedules, replace outdated batches in the same call with `setPaused(false, replacing: batches)`. Requests that expired during the pause are skipped.

## Share a choice with iCloud

Link the optional `NotificationQueueCloudKit` product alongside `NotificationQueue`. Create a `NotificationDeviceSync` with the same iCloud container and namespace across platforms. Supply a generic device label and a dedicated cache URL in Application Support on each installation. Use one client per namespace and serialize its operations.

```swift
import NotificationQueue
import NotificationQueueCloudKit

@MainActor
func applyChoice(_ sync: NotificationDeviceSync, to queue: NotificationCoordinator,
                 locallyEnabled: Bool, batches: [ReminderBatch]) async throws {
    try await sync.refresh()
    guard let state = sync.snapshot else { return }
    let pause = !state.shouldSchedule || !locallyEnabled
    let journal = try await queue.setPaused(pause, replacing: batches)
    if state.needsAcknowledgement(locallyEnabled: locallyEnabled) {
        try await sync.acknowledge(state, journal: journal, locallyEnabled: locallyEnabled)
    }
}
```

Use `setNotificationsEnabled(_:from:)` to pause or resume all installations without changing the device list. Read `snapshot.notificationsEnabled` for the switch. A failed network write stays in the cache until refresh retries it. Use `refresh(initiallyEnabled:)` to seed the first shared value from an existing preference.

Use `snapshot.selection.devices` to populate a picker. Pass a set of installation IDs to `select(_:from:)` with the displayed snapshot. Pass `nil` to include all devices, including future installations. Local permissions and app preferences still apply. A device stays pending until it verifies the new queue. If a newer revision arrives during acknowledgement, apply the new snapshot again. Refresh after a conflicting edit before asking the user to retry.

## Connect the host

- Call `refresh()` on activation and during background opportunities. Keep the last cached choice if offline and retry failed confirmations. On a CloudKit account change, call `invalidateAccount()` before refreshing.
- Enable CloudKit and push notifications, including background remote notifications on iOS. Register for remote notifications, call `subscribe()` after the first successful refresh and refresh when a CloudKit notification matches `subscriptionID`. Background updates can arrive late.
- Each namespace uses one private record of type `NQDeviceSelection` with a Bytes field named `payload` in the default zone. Deploy the schema before distribution. The payload contains installation IDs, generic labels, the selection and confirmation state. Reminder text and times stay on the device.
