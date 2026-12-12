# Testing

Exercise scheduling behaviour with replaceable notification and journal stores.

## Overview

Run `swift test` from the package root on macOS. The tests use a controllable clock and in-memory notification store, so they can simulate a missed refill or an interrupted update without waiting for a notification.

When testing a custom store, return each pending request once with its original ID, date and content. The coordinator checks for duplicate IDs before changing pending requests. If the snapshot is invalid, correct the store and call `refresh()` to retry the saved update.
