# Desktop notifications

The app currently shows no desktop notifications. The power and fan features
already read the settings that a notification could report. Only tests pass
those readings to the change detector or call the notification sender.

## Detecting a change

`PowerAndFanChangeDetector` compares each setting with its last known value.
It reads the power mode from `PowerState.currentMode` and fan boost from
`FansState.maximumFanSpeedEnabled`. For example, the first reading of Quiet
establishes the power mode. A later reading of Performance produces a
`PowerModeChanged` event. Repeated readings of Performance produce no event.

The detector skips loading, applying, and error states. If a completed reading
has an unknown value, the next known value establishes a new starting point for
that setting. Keyboard brightness and automation have display text but no change
detector.

## Sending a notification

`DesktopNotifications.show` takes an event, the notification preference, and
whether the user can already see the result. It skips delivery by default. To
send, the caller must pass `enabled: true`, `resultVisible: false`, and an event
with a display value.

The sender queues events and connects to the session bus on the first send.
A second notification of the same kind replaces the first. If the desktop's
notification server restarts, the sender starts with fresh notification IDs.
The sender requests four seconds on screen. The desktop controls the duration.

A failed send returns `unavailable`. The next send can try again. Calling
`close()` releases the connection and finishes queued calls even if the
notification server never replies.

Tests use a fake D-Bus client. Delivery and appearance on a real desktop still
need testing when the app connects these pieces.
