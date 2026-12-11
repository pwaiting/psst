# Milestone 11: iPhone inbox (Apple Reminders), Shortcuts and psst:// links

Status: **done in code in a cloud session (PsstCore tests pass on Linux; the app
was syntax-checked only).** Awaiting the user's hand-test. A real iPhone app
stays on the roadmap; this is the bridge until then.

## What it does

- **Reminders inbox** (Settings > From your iPhone, off by default). Psst makes
  a Reminders list called "Psst" (if there isn't one) and brings in anything
  added to it: "Hey Siri, add call the dentist to my Psst list" on an iPhone,
  Watch, CarPlay or HomePod. The item arrives with the same rules as the capture
  box (dates in the text are read; Normal + date = Alert), and the reminder is
  ticked off in Reminders only **after** the item is safely on disk. A reminder
  that was imported before is never imported twice. Reminders priority High =
  Urgent, Medium = Alert; a due date in Reminders becomes the due time (a date
  without a time means 9:00).
- **Shortcuts actions:** Add to Psst (text, optional priority), What's next in
  Psst (returns the focus item's first step or title), Show Psst. Siri phrases:
  "Add to Psst", "What's next in Psst", "Show Psst".
- **psst:// links** (Raycast, Alfred, Stream Deck, a bookmark):
  `psst://add?text=…&priority=alert` (`dates=no` keeps the text as typed),
  `psst://capture?text=…` (opens the box; text goes after any kept draft, never
  replacing it), `psst://show`. A link adds directly with no confirmation; its
  text is capped at 2000 characters.
- Logs never contain item text: only lengths, priority, whether a due date was
  read, and counts.

## Design

PsstCore `Bridges.swift`: `PsstCommand.parse(URL)`, `IncomingReminder`,
`ReminderInbox` (list name, `sourceID` "reminders:<id>", priority map,
`importReminders` returns the ids that are safe to tick off).
`PsstItem.sourceID` (decodeIfPresent); `ItemStore.capture(_:priority:dueAt:
readDates:sourceID:)` (idempotent by source; writes again if the last save
failed) and `nextItem()`. `AppSettings.remindersInbox`.
App: `Bridges/RemindersBridge.swift` (EventKit, `EKEventStoreChanged` plus a
2-minute poll), `Bridges/PsstIntents.swift` (App Intents),
`AppDelegate.application(_:open:)` and `captureFromOutside`, CFBundleURLTypes and
the Reminders usage strings in `project.yml`.
