# Milestone 6: morning carryover, Done today, Fresh start, rethink prompt

Status: **done in code, written in a cloud session (PsstCore tests pass on
Linux; the app was syntax-checked only).** Awaiting the user's hand-test below.

## What it does

- **Morning review.** The first time Psst runs, wakes or sees a new day with
  unfinished items from before today, the panel slides in (silently) with a
  "Good morning. N things from before today." card. Each item: **Keep** (stays,
  offered again tomorrow), **Drop** (status dropped, never deleted; 10 s Undo),
  **Later…** (the Snooze menu and picker). **Keep the rest** ends the review.
  Answering the last item ends it too. Snoozed items aren't in it. "Yesterday
  you finished N things." appears only when N > 0 (never a "you did nothing").
  Normal items in the review are shown only there; Alert and Urgent items stay
  on the main list too, because they nudge.
- **Fresh start.** With more than 5 items in the review, **Fresh start…** moves
  everything except Urgent items to a time you choose, in one go. Undo (10 s)
  puts back every item still snoozed to that time and offers the review again.
- **Done today.** A "Done today: N" disclosure under the list (collapsed),
  newest first, each with **Not done** (reopens with a fresh clock). Resets at
  midnight. Dropped items don't count.
- **Keeps getting pushed back.** `PsstItem.deferrals` counts each Snooze and
  each morning carryover (Keep, Later, Keep the rest, Fresh start). At 3, the
  focus card shows a kind prompt: **Pick a real time…** (snoozes and resets the
  count), **Drop it** (10 s Undo) or **Keep going** (resets the count). "Make it
  smaller" joins it in M10 with the first-step line.

## Design

- PsstCore: `MorningReview` (pure: greeting, yesterday line, Fresh start
  offer, threshold 5), `FreshStartUndo`; `ItemStore.morningReview()`,
  `carryoverKeep/Drop/Later`, `keepRestOfCarryover`, `freshStart(until:)`,
  `undoFreshStart`, `doneToday`, `finishedYesterday`, `commit(_:until:)`,
  `keepGoing`; `PsstItem.deferrals` and `offersRethink`. `carryoverHandled` is
  in memory only: a restart mid-review offers the rest again.
- `PsstItem` now decodes every field after the original ones with
  `decodeIfPresent`, so old files always open. The file stays version 1.
- App: `Views/MorningViews.swift` (review card, rethink card, Done today);
  `PanelView` generalises the Undo bar (`PendingUndo`: Done, Dropped, Fresh
  start); `NudgeCoordinator.offerMorningReview` slides the panel in once a day.
- DEBUG: `PsstDebugClockOffset` (seconds) runs Psst's item clock ahead, so
  tomorrow morning can be tested today.

## Hand-test

In the thread as ACTION NEED (full commands there). Outline:

1. Build and relaunch the `claude/psst-m6` branch.
2. Capture 7 items today (6 Normal, 1 Urgent); finish 2 with Done.
3. Done today shows 2; expand, Not done on one brings it back.
4. Set `PsstDebugClockOffset` to 86400 and relaunch: the panel slides in with
   the morning card and "Yesterday you finished 1 thing."
5. Keep, Drop (Undo), Later… on three items. Fresh start… on the rest: Urgent
   stays; Undo brings them back. Keep the rest ends the review.
6. Snooze an item 3 times (Wake now from the snoozed list between): the rethink
   prompt appears; Keep going hides it.
7. Delete the offset and relaunch.
