# NotificationQueue Demo

Queue Explorer shows which reminders are pending, which are waiting for a slot and how a refill changes the queue.

## Run the demo

1. Clone or download the repository and open [NotificationQueueDemo.xcodeproj](NotificationQueueDemo.xcodeproj) in Xcode 26 or later for Icon Composer support.
2. Choose the **NotificationQueueDemo** scheme and an iPhone, iPad or Mac Catalyst destination. Select your development team under Signing & Capabilities if needed.
3. Run the app and tap **Allow notifications**.

The demo supports iOS and iPadOS 16+ and Mac Catalyst. It uses the [local package](../Package.swift) and [shared icon](../assets/icon) from the repository root.

## Try overflow

Tap **Schedule 80 to explore overflow**. This schedules real local notifications, starting in five minutes and continuing at five-minute intervals. With an empty queue and the default budget, you’ll see 59 reminders and a coverage warning in **Pending**, with 21 more in **Waiting**.

- In **Batches**, replace the batch with its first three future reminders. Check **Pending** again to see which requests remain.
- Use **Inspect without refilling** to read the journal and system queue. **Refresh and refill** fills available slots. The demo also refreshes when it becomes active.
- In **Diagnostics**, check why a reminder was deferred or what happened when scheduling failed. The demo checks for elapsed reminders on refresh.

Tap **Cancel all demo reminders** when you finish. Notifications already in Notification Center stay there.

## Try a single reminder

Tap **Schedule a reminder** and leave the ID blank to generate one. Edit it from **Pending** or **Waiting**, or schedule another reminder with the same ID to replace it. The demo keeps the ID through retries and displays banners while the app is open.

See the [SwiftUI guide](../Sources/NotificationQueue/Documentation.docc/Integration/SwiftUIQuickStart.md) to add background refills to your own app.
