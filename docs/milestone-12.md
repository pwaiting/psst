# Milestone 12: desktop widget and calendar-aware hold

Status: **done in code in a cloud session (PsstCore tests pass on Linux; the app
and widget were syntax-checked only).** Awaiting the user's hand-test. The
widget is new ground for an ad-hoc signed build: see "Signing" below.

## What it does

- **Desktop widget** (small, medium, large). Shows how many things are waiting,
  the focus item (its first step big, when there is one) and the next few, each
  with its priority colour and a ring when a nudge is unanswered, and "Done
  today: N" when N > 0. Clicking it opens the Psst panel. It is read-only: no
  buttons that change items, so nothing can be lost or doubled by the widget.
  It hides item text whenever banners do (Settings, or during a busy event).
- **Calendar-aware hold** (Settings > Calendar, off by default). During a busy,
  timed calendar event, nudges get the quiet-hours treatment: Alerts wait and
  come once when the event ends (counted as nothing), Urgents still come but
  silently and uncounted, and banner and widget text is hidden in case the
  screen is shared. All-day, Free, Tentative, cancelled and declined events
  don't count; back-to-back meetings are one stretch. Psst only reads
  calendars and never reads or logs event titles.

- **Menu-bar bell** (ACTION NEED #17, approved). The bell rings for about a
  second when an Alert or Urgent nudge arrives (longer for an escalated
  Urgent), then shows a steady dot while any nudge on screen is unanswered
  (filled for an escalated Urgent). It never moves without a nudge. Reduce
  Motion: the dot only.

## Design

`MenuBarBell.swift` (mark, symbols, ring frames) in PsstCore; `Alerts/BellIcon.swift`
runs the frames and is the `MenuBarExtra` label; `NudgeCoordinator.onRing`.

PsstCore `CalendarHold.swift` (`BusyEvent`, `BusyTimes`: merged stretches,
`isBusy`, `busyUntil`), `WidgetSnapshot.swift` (what the widget shows, built from
the panel order; written atomically to `widget.json` beside `items.json`; no
item text when hidden), `AppSettings.calendarHold`.
App: `Bridges/CalendarHoldSource.swift` (EventKit, 12 hours ahead, refreshed on
`EKEventStoreChanged` and every 15 minutes), `engine.isQuiet` = quiet hours or
busy, `NotificationService.hideTextNow`, `Widget/WidgetSnapshotWriter.swift`
(on every save, every minute and on Settings changes; reloads the widget only
when its content changed). Widget extension `PsstWidget/` (target
`PsstWidget`, embedded in Psst.app), sandboxed, with a read-only exception for
`~/Library/Application Support/Psst/` only.

## Signing

The app is ad-hoc signed ("Sign to Run Locally"). macOS may not list a widget
from an ad-hoc signed app in the widget gallery. If Psst doesn't appear there
after the steps in the hand-test, the fix is to sign both targets with a free
Apple ID "Personal Team" in Xcode (no paid account needed). The rest of Psst
works either way.
