# Milestone 10: Start, check-in and first step

Status: **done in code in a cloud session (PsstCore tests pass on Linux; the app
was syntax-checked only).** Awaiting the user's hand-test. AI task breakdown is
parked (the user's decision): the first step is typed by hand.

## What it does

- **Start** on Alert and Urgent focus cards. The item's nudges pause for a block
  (25 minutes by default; Settings > Panel, 5 to 120). The card shows "18 min
  left" and **Stop** (ends early; nudges restart from now). One block at a time:
  starting another item ends the first.
- **Check-in.** When the block ends Psst nudges once (normal sound and slide-in)
  and the card asks "Time's up. How did it go?": **Done**, **More time** (10
  more, or another full block) or **Stuck**.
- **Stuck** ends the block, restarts the repeat clock (no instant nudge) and
  shows the gentle rethink card, which now starts with **Make it smaller…**.
- **First step.** An optional line on any item ("open the tax folder"), added
  from the small icon beside the repeat menu or from Make it smaller…, in a
  popover that takes the keyboard. On the card the step is the big line and the
  item's text the smaller one. Saving a step clears the rethink prompt. A
  repeating item's next occurrence keeps its first step.
- Done, Snooze, a priority change or Drop end a block.

## Design

PsstCore: `PsstItem.firstStep`, `focusUntil`, `isFocusing`, `isCheckInDue`;
the scheduler returns an un-nudged `focusUntil` (the check-in) before anything
else but a snooze; `ItemStore.start / moreTime / stuck / stopFocus /
setFirstStep`; `NudgeCues.offersStart / focusing / checkIn`;
`AppSettings.focusMinutes`. App: `StartActions`, `FocusTimeLeft`, `CheckInRow`,
`FirstStepButton` (in `Views/MorningViews.swift`), FocusCard layout.
