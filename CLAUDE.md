# Psst: notes for Claude

Read this first. Keep it current: update the Status and Milestones sections at
the end of every milestone, in the same commit as the milestone's last change.

## What Psst is

A free, open-source macOS app for people with ADHD. Writing a task down feels
like doing it, but nothing reminds you, so Psst actively interrupts ("tap on
the shoulder"). Menu-bar app (LSUIElement, bell icon) with a floating panel.

- Swift + SwiftUI, macOS 14+, Xcode 26+ (KeyboardShortcuts 3.x needs it).
- XcodeGen: `project.yml` is the source of truth; `Psst.xcodeproj` is
  gitignored and generated.
- Model layer in `Packages/PsstCore`: no UI imports (no SwiftUI, AppKit,
  UserNotifications), so a future iPhone app can reuse it. Anything
  time-dependent takes an injected clock.
- The model type is `PsstItem`, not `Task` (collides with Swift concurrency).
- Global hotkey: sindresorhus/KeyboardShortcuts 3.x.
- Repo: https://github.com/pwaiting/psst. **Nothing is pushed yet. Do not push
  until the user says so.**

Also read `README.md` (feature scope), `PRINCIPLES.md` and `CONTRIBUTING.md`.

## Principle #1: never lose a captured thought

- Atomic JSON saves on every change; rolling `.bak`.
- An unreadable data file is renamed aside, never overwritten.
- Done and Drop set `status`; they never delete. `rename` rejects blank text.
- Data file: `~/Library/Application Support/Psst/items.json`.
- Anything that could drop, overwrite or silently discard an item needs a very
  good reason, and a test showing nothing is lost on failure.

## Hard rules

- **Never send synthetic keystrokes or mouse events system-wide** (no
  osascript/System Events, CGEvent, cliclick, computer-use clicking, etc.). A
  past session leaked keystrokes into the user's terminal. Verify with unit
  tests and logs only.
- The user does UI checks by hand. Give them a short checklist after a UI
  change; don't claim a UI fix works until they've confirmed it.
- The user's shell is **fish**: give shell commands fish-compatible, one per
  code block.
- Don't push to GitHub unless asked. Small focused commits; build and run
  after each fix or milestone.
- Don't commit secrets or `.claude/settings.local.json`.

## Approved behaviour

- **Priority tiers.** Normal: colour only. Alert: chime, slide-in, repeats
  (default 30 min). Urgent: louder, red, repeats (default 10 min), Done or
  Snooze-to-a-chosen-time, no one-click dismiss. An Alert ignored 3 times
  becomes Urgent; Mac sleep doesn't count as ignoring. Snooze always means
  choosing a time.
- **Morning carryover.** Keep (re-offered each morning), Drop, Later (= snooze
  to a chosen time).
- **Undo.** A 10-second Undo bar after Done.
- **Inline editing.** Single or double click on item text starts an edit.
  Return or a blank click saves; Esc cancels; blank edits are rejected. The
  edit starts on mouseDown (immediately if Psst is already active). Focus
  returns to the previous app only if the user ends the edit deliberately
  (Return, Esc, blank click) AND Psst was NOT active when the edit started. If
  Psst was already active, ending an edit never switches apps. A click within
  `NSEvent.doubleClickInterval` of the click that opened an edit is part of
  opening it, never a "blank click".
- **Appearance.** Panel follows the system appearance (dark mode confirmed).
- **Lifecycle.** Relaunching the app brings the panel to front. Closing the
  panel hides it. Quit only from the bell menu.

## Architecture

```
project.yml                      XcodeGen definition (app target "Psst")
Packages/PsstCore/               Model, persistence, scheduling (swift-testing)
  PsstItem.swift                 PsstItem, Priority, Status
  ItemStore.swift                @MainActor @Observable source of truth; every
                                 mutation persists synchronously
  Persistence.swift              ItemStorage, FileItemStorage (atomic + .bak),
                                 InMemoryItemStorage (tests)
  NudgeScheduler.swift           Pure repeat/escalation logic, NudgeSettings
  InlineEditPolicy.swift         Pure rules for inline editing (caret, clicks,
                                 where a gesture began, focus restore)
  ActivationHistory.swift        Pure record of app activation order (pids)
Psst/
  PsstApp.swift                  MenuBarExtra (bell) with temporary test menu
  AppDelegate.swift              Owns store + PanelController; startup errors
  Panel/FloatingPanel.swift      Non-activating, floating, all-Spaces NSPanel
  Panel/PanelController.swift    Show / bring to front / slide in / on-screen
  Panel/EditFocus.swift          Keyboard focus for edits: records inactive
                                 clicks at mouseDown and app activations, starts
                                 and ends edits, decides whether focus goes
                                 back to the previous app
  Views/PanelView.swift          SwiftUI panel, EditableTitle
  Views/InlineTextEditor.swift   NSTextView-based multi-line editor (owns focus,
                                 caret and height; replaced SwiftUI TextField)
  Logging.swift                  Shared Loggers (PsstLog.panel / PsstLog.edit)
  Views/PriorityStyle.swift      Colours per priority (adaptive)
```

Notes on the panel:

- The panel is `.nonactivatingPanel` so clicking it doesn't steal focus from
  the user's app. Typing needs a key window, so an inline edit activates Psst
  (`EditFocus.begin`) and remembers the previous app.
- `FirstMouseHostingView` accepts the first click even when Psst is inactive.
- The edit field is an `NSTextView` (TextKit 1) wrapped in `InlineTextEditor`,
  sized via `sizeThatFits` so every wrapped line shows. It takes first
  responder itself, puts the caret at the end, and ignores the second click of
  the double-click that opened it. Clicking the panel from another app first
  only activates Psst, and the click that opens the edit arrives afterwards
  already "active" (AppKit redelivers the activating click: a 2-click gesture
  logs four mouseDowns, `1` inactive then `2`,`1`,`2`; nothing in Psst posts
  events, so do NOT dedupe them, the redelivered `1` is what starts the edit).
  So `FloatingPanel.sendEvent` records every click that reaches the panel while
  Psst is inactive; an edit starting within the double-click interval of one
  counts as `startedActive=false`. The app to return to comes from
  `ActivationHistory` fed by `NSWorkspace.didActivateApplicationNotification`
  (`EditFocus.startTracking()` at launch), not from `frontmostApplication`,
  which lags and may already say Psst by the time the tap handler runs.
- Handing focus back uses macOS 14 cooperative activation:
  `NSApp.yieldActivation(to:)` then `target.activate(from: .current)`. A plain
  `activate()` is silently ignored. "edit ended ... restoreRequested=true" only
  means the call was made; ~250ms later `verifyRestore` logs "restore verified",
  "restore FAILED" (then retries once via `NSWorkspace.openApplication`), or
  "restore skipped: user moved on" (never retried). Judged by
  `InlineEditPolicy.restoreOutcome`.
- **`panel.resignKey()` in `verifyRestore` is load-bearing, not a safety net.**
  Confirmed in hand-testing: after the previous app is activated the panel does
  NOT lose key status by itself (the "panel was still key; resigned it" branch
  ran on every restore). Without it the panel keeps claiming the keyboard and
  typing doesn't reach the restored app. Don't remove it.
  the tap handler runs. Losing first responder ends the edit
  (synchronously), so deliberate ends (blank click) go through
  `EditFocus.endDeliberately`. `EditFocus.openEdits` keeps a hand-off between
  two items from clearing the new edit's state.
- `FloatingPanel.sendEvent` logs every left mouseDown (edit category) so a lost
  click can be told apart from a click the view ignored.
- Dragging works only from the top strip of the panel, not from inside the card
  (known, low priority).

## Build and test

Generate the project (after cloning, and whenever `project.yml` changes):

```sh
xcodegen
```

Build the app (output to the gitignored `build/` directory):

```sh
xcodebuild -project Psst.xcodeproj -scheme Psst -configuration Debug -derivedDataPath build build
```

Run the model tests (66 at the time of writing):

```sh
cd Packages/PsstCore; and swift test
```

Read the app's logs (subsystem `com.pwaiting.Psst`; categories `appearance`,
`panel`, `edit`). Log at `notice` level or above so entries are persisted
(`debug`/`info` entries are not kept). Example:

```sh
/usr/bin/log show --last 10m --predicate 'subsystem == "com.pwaiting.Psst" AND category == "edit"'
```

Logs must not contain item text, with one temporary exception: the `edit`
category logs a short excerpt of the text (`PsstLog.edit`) while the multi-line
edit bug is chased. Remove those excerpts once editing is confirmed reliable.

## Status

Milestones 1 to 3 are done, and inline editing is complete and confirmed by
hand-testing end to end: single and double click, wrapped multi-line items (5-7
lines), from another app and with Psst already active, Esc/Return/blank click,
one edit at a time, and focus returning to the previous app when (and only
when) Psst wasn't active at the start. Nothing is pushed.

Next: milestone 4 (quick capture). The plan is **approved** and written down in
`docs/milestone-4.md` (decisions: hotkey ⌃⌥Space, dismissed text kept as a
draft, panel behaviour after capture unchanged; plus hotkey-conflict message,
"Quick Capture (draft saved)" menu label, and diagnostics cleanup). Not yet
started: follow that document's "Order of work".

Known minor issue: dragging the panel works only from its top strip, not from
inside the card (low priority).

Temporary diagnostics to remove once the user says editing is settled: the item
text excerpt in `edit` log lines (see Logging.swift), and the per-mouseDown log
in `FloatingPanel.sendEvent`.

## Milestones

1. Scaffold. Done.
2. Model + persistence (39 tests). Done.
3. Floating panel (menu-bar shell, inline edit, undo, dark mode). Done,
   including the inline-edit reliability work (commits 4bfbe01 to d73f0e4).
4. Quick capture: global hotkey opens a small input box, Enter saves, optional
   priority pick (default Normal). Then remove the temporary "Add Test Item"
   menu (PsstApp.swift, AppDelegate.addTestItem). Approved plan:
   `docs/milestone-4.md`.
5. Priority tiers live: notifications, sounds, repeats, escalation, Urgent
   Done/Snooze flow.
6. Morning carryover UI.
7. Settings: alert intervals, sounds, hotkey.

Roadmap (README only, not v1): iPhone input-only app with Siri/CarPlay
capture, iCloud sync, idle-Mac push fallback for Urgent items,
dyslexia-friendly reading mode, archive of old Done/Dropped items (never
silent deletes).
