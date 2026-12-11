# Milestone 9: repeating items

Status: **done in code in a cloud session (PsstCore tests pass on Linux; the app
was syntax-checked only).** Awaiting the user's hand-test. The agreed first
tester release comes after this milestone (see `docs/release.md`).

## What it does

- **Rules:** every day, every weekday (Mon to Fri), weekly on chosen days,
  monthly on a day (the last day in shorter months), every N days (from the
  previous due date), and N days after done ("water the plants").
- **Done** keeps the occurrence in the file as done and adds the next one as a
  new item, due at the same clock time (9:00 AM if it had none). It waits out of
  sight until then. **Drop** skips this time; the next still comes. **Stop
  repeating** in the repeat menu makes Done final.
- **At most one overdue copy:** only one occurrence of a repeat is ever open, so
  missed days never pile up. Finishing early never brings it back the same day.
- **Undo** after Done takes the new copy back (marks it dropped; nothing is
  deleted) and restores the occurrence exactly.
- A promoted Alert's next occurrence is an Alert again.
- **Set a repeat:** the focus card's ↻ menu, or type it: "meds every day at
  9pm", "standup weekdays at 9:30", "gym every mon and thu at 6pm", "bins every
  other day", "review every 2 weeks", "pay rent monthly on the 1st", "water
  plants 3 days after done", "journal every evening". The capture box shows the
  rule beside the due time.
- The Undo bar says when the next one is: "Done: meds. Next: Tomorrow 9:00 PM".

## Design

PsstCore `RepeatRule.swift` (`RepeatRule`, `next(after:previousDue:doneAt:…)`,
`firstOccurrence`, `text`). `PsstItem.repeatRule` (an unknown rule from a newer
version decodes as nil; the item always opens) and `spawnedFrom`.
`ItemStore.complete` / `drop` return the next occurrence; `setRepeat`;
`undoResolve` withdraws the spawned copy. `NaturalDate` reads repeat phrases.
App: `RepeatMenu` on the focus card, rule labels on the card and in the capture
box, "Next:" in the Undo bar.
