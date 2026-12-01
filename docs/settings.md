# Espresso Settings

Espresso keeps settings intentionally small.

## Launch at Login

When enabled, Espresso registers itself with macOS using `SMAppService.mainApp`. macOS may require approval from System Settings; Espresso shows a reminder while approval is pending. The switch stays on for a registered item awaiting approval.

Espresso checks the macOS registration status after each change and when Settings opens. If a change fails, the switch and saved setting reflect the registration that remains in macOS, and Espresso shows an error so you can retry.

## Session Persistence

Active awake sessions are not restored after quitting or relaunching Espresso. This is deliberate: a new power assertion is created only when you choose a duration from the menu.

## Power Behavior

All sessions use `kIOPMAssertionTypePreventUserIdleDisplaySleep`, which keeps the displays and the Mac awake during idle time. Timed sessions pause their countdown while the Mac sleeps.

Away runs a regular eight-hour session and sets the MacBook's built-in brightness to zero. External displays stay on. The Mac can remain unlocked even when the built-in screen looks off. Press Control-Command-Q to lock it manually.

Espresso saves and restores hardware brightness through Apple's private DisplayServices framework. If macOS cannot provide that control or the built-in panel is unavailable, Away reports an error. Other durations work normally.

Thermal protection is always on. When macOS reports serious or critical thermal pressure, Espresso releases its power assertion and blocks new sessions. Once the Mac cools down, you can choose a duration to start again.

If macOS fails to release an assertion, Espresso shows a retry message and keeps trying to release it before starting another session. You can also choose `Stop Espresso` to retry immediately.
