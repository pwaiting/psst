# Milestone 7: Settings

Status: **done in code in a cloud session (PsstCore tests pass on Linux; the app
was syntax-checked only).** Awaiting the user's hand-test.

## What it does

Bell menu > **Settings…** (Cmd-,) opens a window. Every change saves at once to
`settings.json` beside `items.json` and applies immediately.

- **Nudges:** Alert repeat 1 to 240 min (default 30), Urgent 1 to 120 min
  (default 10). A DEBUG `defaults` override still wins over Settings.
- **Sounds:** a macOS system sound for Alert, Urgent and escalated Urgent, with
  a play button.
- **Quiet hours** (off by default, 22:00 to 07:00 when turned on, may cross
  midnight): Alerts wait and arrive once when it ends (uncounted, like being
  away); Urgent items still slide in but with no sound and uncounted
  (`QuietRule`). Presence holds still win.
- **Panel:** Up next shows 3 / 5 / 10 / all rows (default 3) with "N more"; an
  item with an unanswered nudge is always shown (`UpNext.split`). Countdown to
  the next nudge: off (default), bar, ring, dots or minutes (`Countdown`). Small
  celebration on Done (soft "Pop" and a check mark; on by default; Reduce Motion
  keeps only the sound).
- **Notifications:** hide item text in banners.
- **Quick Capture:** hotkey recorder (KeyboardShortcuts).

## Design

- PsstCore `AppSettings.swift`: `AppSettings` (every field decodes optionally
  and is clamped by `normalized()`), `QuietHours`, `CountdownStyle`,
  `SettingsStorage` / `FileSettingsStorage` (atomic; an unreadable file is
  renamed aside, defaults used) / `InMemorySettingsStorage`, `SettingsStore`
  (`@Observable`, `update`, `observe`). `PanelRules.swift`: `Countdown`,
  `UpNext`. `NudgeEngine.isQuiet` and `QuietRule`; `NudgeRun.quiet`.
- App: `Settings/SettingsView.swift` (window controller + form),
  `Views/CountdownIndicator.swift`, `NudgeSound` reads names from Settings and
  has `preview` and `celebrate`, `AppDelegate.apply(_:)` pushes changes to the
  store, notifications and coordinator (`settingsChanged`).
