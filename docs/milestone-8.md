# Milestone 8: natural-language capture, due times, rapid capture

Status: **done in code in a cloud session (PsstCore tests pass on Linux; the app
was syntax-checked only).** Awaiting the user's hand-test.

## What it does

- **Dates in the capture box.** "call the dentist tomorrow at 2pm" saves "call
  the dentist", due tomorrow at 2:00 PM. As you type, a line under the box shows
  "Due Tomorrow 2:00 PM" with **Keep as typed**, which saves the text exactly as
  typed with no date (for this capture only).
- **Due times.** A due item waits out of sight (listed with the snoozed items,
  "Due …", header "N later"), nudges once at its time by its priority, then
  repeats as usual. A Normal item with a date becomes an Alert ("as Alert"
  shows in the box), because a Normal item never nudges. Wake now works on it.
  The focus card shows "Due …". A due item isn't carried over in the morning
  until its time has come.
- **Rapid capture.** Shift-Return saves and keeps the box open, empty, for the
  next thought; the box counts "Saved 3".

## What the parser understands (`NaturalDate`, pure, tested)

- Days: today, tonight (8 PM), tomorrow/tmrw, weekdays ("friday", "on fri",
  "next monday"), "dec 24", "24th of december".
- Times: "at 2pm", "3:15 pm", "at 14:30", "at 2" (1 to 7 means PM), "noon",
  "midnight", "this morning/afternoon/evening", "tomorrow morning".
- Relative: "in 20 min", "in 2 hours", "in an hour", "in half an hour", "in 3
  days", "in a week".
- Defaults: a day with no time is 9:00 AM; a time with no day is today if still
  ahead, else tomorrow; a weekday is the next one (today if the time is ahead;
  "next" never means today); a past month/day means next year.
- Cautious on purpose: a bare number is never a time ("buy 2 tickets"); short
  weekday names need "on/next/by" and must end the phrase ("put on sun cream");
  parts of the day need "this/in the/today/tomorrow" ("morning run"); "in a
  minute" is not a time; a phrase that is the whole text is not parsed.

## Design

PsstCore: `NaturalDate.swift` (`ParsedCapture`); `PsstItem.dueAt`,
`isScheduled`, `isWaiting`, `returnsAt`; the scheduler returns an un-nudged
`dueAt` first; `ItemStore.add(title:priority:dueAt:)`, `setDue`, `wakeNow`
handles due items; `QuickCapture.parsed / effectivePriority / effectiveTitle /
readsDates / savedSinceOpen`. App: `CaptureView` date line and Saved count,
`InlineTextEditor.onShiftReturn`, `CaptureController.submit(keepOpen:)`.
