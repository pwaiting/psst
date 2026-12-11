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
- Repo: https://github.com/pwaiting/psst (pushed 2026-12-11). Work happens on
  a branch with one pull request per milestone; never push to `main`.
- Cloud sessions run Linux: they can run the PsstCore tests (Swift 6.2 in
  Docker, as a non-root user so the read-only-folder tests work) and
  syntax-check the app with `swiftc -parse`, but can't compile the app. Each
  milestone ends with a hand-test checklist for the user's Mac
  (`docs/milestone-N-handtest.md`), and the first Mac build may surface
  compiler errors to fix.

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
- **AppleScript, `osascript`, System Events, and any UI scripting or
  accessibility automation count as synthetic input and are forbidden**, even
  for "just reading" state (for example listing login items). Use APIs, logs
  and files instead.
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
  choosing a time. Detail (approved in `docs/milestone-5.md`, which is the
  reference): capture is a silent confirmation and the first nudge is one
  interval later; a snooze nudges when it ends. An Urgent (native or promoted)
  ignored 3 times escalates (louder, pulses); Snooze resets that, and a promoted
  Alert stays Urgent. "Got it" (Alert only) quiets the current nudge but does
  NOT reset the ignore count; only Done, Snooze or a priority change do. A nudge
  more than 2 minutes late, or held while the user was away, is delivered once
  and counts as nothing. Presence, the same for Alert and Urgent: idle up to 5 min is
  delivered and counted; 5 to 30 min is delivered with sound but uncounted;
  locked or idle over 30 min is held and delivered once on return. Items due
  within 10 s of each other share one pass and one sound (loudest wins), but
  the window only applies when an item due now will be delivered: a run with
  nothing due never pulls anything in early. Focus can't be read without an
  entitlement a free build can't have, so Alerts ignore Focus.
- **Settings** (M7, `docs/milestone-7.md`): saved at once to `settings.json`;
  DEBUG overrides win over Settings intervals. Quiet hours: Alerts wait,
  Urgents come silently and uncounted. Up next default 3 rows; a waiting item
  is never hidden. Countdown off by default. Celebration on by default.
- **Due times** (M8, `docs/milestone-8.md`): a dated capture strips the
  phrase; "Keep as typed" saves verbatim. A due item waits out of sight, nudges
  once at its time, then repeats. Normal + date = Alert. Shift-Return = save and
  add another.
- **Repeats** (M9, `docs/milestone-9.md`): Done keeps the occurrence and adds
  the next as a new item; Drop skips once; only one open occurrence ever; Undo
  drops (never deletes) the spawned copy.
- **Start** (M10, `docs/milestone-10.md`): Alert/Urgent only; pauses that
  item's nudges for the block (default 25 min), then a check-in nudge: Done /
  More time / Stuck. Stuck = rethink card with Make it smaller (first step).
  One block at a time. First step shows bigger than the title.
- **From outside** (M11, `docs/milestone-11.md`): the Reminders inbox is opt-in;
  a reminder is ticked off only once its item is on disk, never imported twice
  (`sourceID`). Links and Shortcuts add directly (no confirmation), with the
  capture box's date rules; `psst://capture?text=` never replaces a kept draft.
- **Widget and calendar** (M12, `docs/milestone-12.md`): the widget only reads
  `widget.json`; the app is the only writer of items. Calendar hold is opt-in
  and read-only; busy = timed, Busy/Unavailable, not declined or cancelled;
  Alerts wait, Urgents silent and uncounted, banner/widget text hidden.
  Menu-bar bell: rings ~1 s per Alert/Urgent nudge, steady dot while unanswered
  (filled when escalated); never animates otherwise; Reduce Motion = dot only.
- **Data file.** Stays version 1. Every `PsstItem` field added after the
  first release decodes with `decodeIfPresent`, so any older file opens.
- **Unanswered nudge = pulsing border** (approved after checkpoint 2; replaces
  the 4 s flash). While a nudge is unanswered (`showsAwaitingMark`), the card
  and its "Up next" row show a slow pulsing border in the priority's colour. It
  stops on Got it, Done, Snooze or a priority change; the next nudge brings it
  back. An escalated Urgent pulses faster, thicker and red. Reduce Motion gives
  a steady border (escalated: thick and red). The rule is `NudgeCues.pulse`
  (none / waitingPulse / escalatedPulse); the view only draws it.
- **Snoozed list.** The "N snoozed" line is a disclosure, collapsed by default.
  Expanded it lists each snoozed item (soonest first) with its priority colour,
  title and wake time in words ("Today 8:33 PM", "Tomorrow 8:00 AM", "Sat, Nov
  28, 10:28 PM"), and per row: **Wake now** (`ItemStore.wakeNow`: ends the
  snooze now, exactly like it ending; the item nudges on the next engine run;
  no-op if not snoozed), **Done** (normal 10 s Undo bar) and **Snooze…** (same
  menu and picker as the cards, replacing the time). The "Pick a time…" popover
  spells out the chosen date and time beside the Snooze button. What it shows is
  what is stored: `SnoozeChoices.pickedTime` (whole minute). The picker has no
  `in:` range on purpose: a moving "now" limit changed the selection by itself.
- **Morning carryover** (M6, `docs/milestone-6.md`). Keep (re-offered each
  morning), Drop, Later (= snooze to a chosen time), Keep the rest; Fresh start
  (over 5 items: all but Urgent to Later in one go, with Undo). The panel slides
  in silently once a day when a review is waiting. No guilt wording: "Yesterday
  you finished N" only when N > 0.
- **Done today** disclosure with Not done. **Rethink prompt** after 3
  pushes back (snoozes or carryovers): Pick a real time / Drop it / Keep going.
- **Undo.** A 10-second Undo bar after Done. Undo restores the exact prior
  state (`ItemStore.undoResolve`): a snoozed item goes back to the snoozed list
  with its wake time, escalation and the waiting mark come back. One exception:
  an item that was already overdue gets a fresh repeat clock, never an instant
  nudge.
- **Notifications** (secondary channel). Permission is asked at the first
  Alert/Urgent capture (or first nudge), never at launch. Banners are silent,
  carry the item text, one per item (a repeat replaces it; over 3 at once is
  one summary) and are removed when the item is answered (Done, Snooze, Got it,
  Drop, priority change). Clicking one brings the panel forward. Denied: a
  bell-menu line with a button to System Settings.
- **Launch at login.** On by default once (release builds only; DEBUG never
  registers by itself), never re-enabled after the user turns it off. Bell-menu
  toggle follows the live status; a line appears when approval is needed or
  registering failed.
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
  NudgeScheduler.swift           Pure repeat/promotion/escalation logic,
                                 NudgeSettings, Nudge, NudgeContext (hold,
                                 uncount, forgive per pass), clock repair
  NudgeEngine.swift              @MainActor: decides whether/how to nudge from
                                 the clock, items and presence. IdleSource
                                 (protocol), PresencePolicy (two idle
                                 thresholds), NudgeRun, NudgeWake; remembers
                                 held items and forgives them on return
  NudgeDelivery.swift            Pure DeliveryPlan: one sound per pass, show
                                 panel, highlight, notification drafts
  PanelKeyAttribution.swift      Pure: why the panel's key status changed (log)
  NotificationRules.swift        Pure: when to ask permission, which banners
                                 stay, banner text (hide-text option)
  AppSettings.swift              AppSettings, QuietHours, CountdownStyle,
                                 settings.json storage, @Observable SettingsStore
  PanelRules.swift               Pure Countdown (next nudge) and UpNext (short
                                 list; a waiting item is never hidden)
  RepeatRule.swift               Repeat rules and their next occurrence (pure)
  NaturalDate.swift              Pure date phrases in captured text
                                 ("tomorrow at 2pm"), cautious by design
  MorningReview.swift            Pure morning review: greeting, yesterday line,
                                 Fresh start offer; FreshStartUndo
  NudgeCues.swift                Pure per-item card rules: waiting mark, `pulse`
                                 (none / waitingPulse / escalatedPulse), promoted
                                 label, offers Got it (Alert only) / Snooze
  SnoozeChoices.swift            Pure Snooze menu times (15 min, 1 hr, evening
                                 18:00, morning 08:00), DST-safe
  SnoozedList.swift              Pure snoozed list: which items, soonest first,
                                 and wake times in words (Today / Tomorrow /
                                 "Sat, Nov 28, 10:28 PM"); also the picker's text
  LoginItemPolicy.swift          Pure launch-at-login rules and status mapping
  InlineEditPolicy.swift         Pure rules for inline editing (caret, clicks,
                                 where a gesture began, focus restore)
  ActivationHistory.swift        Pure record of app activation order (pids)
  QuickCapture.swift             CaptureDraft, StoredDraft, DraftStorage (JSON
                                 file + in-memory), @MainActor @Observable
                                 QuickCapture: the box's text/priority, kept
                                 draft, draft-clearing rule
  HotkeyStatus.swift             Pure "will the hotkey work?" decision
  Bridges.swift                  Pure psst:// link parsing (PsstCommand) and
                                 Reminders inbox rules (ReminderInbox)
  CalendarHold.swift             Pure BusyEvent / BusyTimes (which events hold
                                 nudges; back-to-back meetings merged)
  WidgetSnapshot.swift           What the widget shows; widget.json read/write
  MenuBarBell.swift              Pure bell icon rules: dot while unanswered,
                                 ring frames on a nudge, Reduce Motion
Psst/
  PsstApp.swift                  MenuBarExtra (bell): Show Psst, Quick Capture
                                 (+ hotkey-conflict line), Quit
  AppDelegate.swift              Owns store + PanelController; startup errors
  Panel/FloatingPanel.swift      Non-activating, floating, all-Spaces NSPanel
  Panel/PanelController.swift    Show / bring to front / slide in / on-screen
  Panel/EditFocus.swift          Keyboard focus for edits and quick capture:
                                 records inactive clicks at mouseDown and app
                                 activations, starts and ends edits/captures,
                                 decides whether focus goes back to the
                                 previous app
  Capture/CapturePanel.swift     Floating, non-activating capture window;
                                 handles Cmd-1/2/3 itself (performKeyEquivalent)
  Capture/CaptureView.swift      Text box (InlineTextEditor) + priority choice
  Capture/CaptureController.swift Opens/saves/dismisses the box, refocuses the
                                 field, calls EditFocus for focus borrow/restore
  Capture/CaptureHotkey.swift    KeyboardShortcuts name (default Ctrl-Option-
                                 Space), registration + conflict detection
  Views/PanelView.swift          SwiftUI panel, EditableTitle, PendingUndo
  Views/MorningViews.swift       Morning review card, rethink card, Done today,
                                 repeat menu, Start/check-in/first-step views
  Views/CountdownIndicator.swift Bar / ring / dots / minutes countdown
  Settings/SettingsView.swift    Settings window (NSWindow + SwiftUI Form)
  Views/InlineTextEditor.swift   NSTextView-based multi-line editor (owns focus,
                                 caret and height; replaced SwiftUI TextField)
  Alerts/SystemIdleSource.swift  IdleSource over CGEventSource idle time and the
                                 CGSession lock key (fails open)
  Alerts/NudgeCoordinator.swift  Wall-clock timer armed from engine.nextWake(),
                                 60 s heartbeat, wake/unlock/clock/zone/day
                                 triggers; runs the engine, carries out the plan
  Alerts/NotificationService.swift  UNUserNotificationCenter: ask once, post,
                                 remove answered banners, click -> panel
  Bridges/RemindersBridge.swift  EventKit Reminders inbox (opt-in), ticks off
                                 imported reminders
  Bridges/PsstIntents.swift      App Intents: Add to Psst, What's next, Show
  Bridges/CalendarHoldSource.swift  EventKit busy check (opt-in, read only)
  Widget/WidgetSnapshotWriter.swift  Writes widget.json, reloads the widget
  Alerts/BellIcon.swift          Menu-bar bell symbol (rings, dot)
PsstWidget/                      WidgetKit extension (sandboxed, read-only
                                 exception for the Psst folder); never writes
  Lifecycle/LaunchAtLogin.swift  SMAppService.mainApp + LoginItemPolicy, menu
                                 toggle, `lifecycle` log
  Alerts/NudgeSound.swift        System sounds per SoundCue (Glass, Funk, Sosumi x2)
  Alerts/DebugTimingOverride.swift  NudgeTimings: shipped values, or the DEBUG-only
                                 defaults override (see Build and test)
  Logging.swift                  Shared Loggers (PsstLog.panel / .edit / .capture /
                                 .alert / .lifecycle)
  Views/PriorityStyle.swift      Colours per priority (adaptive)
```

Notes on quick capture (milestone 4):

- Hotkey: Ctrl-Option-Space, a Carbon hotkey via KeyboardShortcuts (no
  Accessibility permission). It is stored under the name `quickCapture`, so
  milestone 7's Settings only needs to add the recorder. The same action is in
  the bell menu, so capture works even if the hotkey is taken or the icon is
  hidden.
- The capture box is its own `CapturePanel`, rebuilt with a fresh view on every
  open (so the `NSTextView` claims the keyboard anew). Return saves,
  Option-Return adds a line, Esc keeps the text as a draft, clicking away keeps
  it too. Blank Return does nothing and the box stays open.
- Draft: `capture-draft.json` beside `items.json` holds `{text, priority,
  pendingItemID}`, written (atomically) on every text or priority change; no
  file when the text is blank. A restored draft restores its priority; priority
  resets to Normal only when there is no draft. A legacy `capture-draft.txt` is
  read as text (Normal) and retired by the first JSON save.
- Clearing: the draft is cleared when its item has reached disk. If the write
  fails, the box and draft stay and the draft links to the in-memory item
  (`pendingItemID`); Return again reuses that item (no duplicate) via
  `ItemStore.retrySave()`. `ItemStore.observeSaves` reports every successful
  save; on each, and at launch, a linked item that is on disk with a title equal
  to the draft text clears the draft. Different text keeps the draft and drops
  the link (newer words are never lost); the link also goes if the box is blank,
  so a later capture never overwrites a saved item (rewrite-on-Return is only for
  an item that was never saved). At launch a link to an item not on disk is
  dropped.
- An unreadable draft file is renamed aside (`capture-draft.unreadable-<time>.
  json`), logged by path only, and never overwritten or deleted; if it can't be
  moved aside, saving is refused. Unlike items.json the draft has no `.bak`.
- Focus: `EditFocus.noteCaptureStart()` (before Psst activates) records whether
  Psst was active and which app was in front; `awaitCaptureKey` activates and
  waits until the panel is key and stable; `endCapture` hands focus back via the
  same `requestRestore`/`verifyRestore` as edits (so `resignKey` still applies)
  but only after Return/Esc, and only if Psst was inactive at the start. Those
  helpers take a `log:` parameter; capture's restore results are in the
  `capture` category, edits' stay in `edit`.
- Hotkey conflicts: KeyboardShortcuts has no failure callback, but
  `isEnabled(for:)` is false when handlers exist, a shortcut is set and
  registration failed, and `Shortcut.isTakenBySystem` reads the macOS shortcuts
  from System Settings. `HotkeyStatus` combines them; the menu shows a message
  when either fires, refreshed at launch and whenever a menu starts tracking.
  Not detectable: another app grabbing the keys by an event tap (fails
  silently).
- Cmd-1/2/3 are handled in `CapturePanel.performKeyEquivalent`, not by SwiftUI
  button shortcuts, so they work whatever has the keyboard.
- Clicking a priority button can take first responder from the text field;
  `CaptureController.fieldLostFocus` puts it back while the panel is still key,
  and closes the box (draft kept) if it can't.

Notes on the panel:

- The panel is `.nonactivatingPanel` with `becomesKeyOnlyIfNeeded`, so clicking
  its buttons or blank space shouldn't make it key (**awaiting hand-test**;
  before this, logs showed a click made it key and Psst active). The notes below
  about click redelivery were observed before this change. The date picker
  popover asks for key itself (`KeyboardClaim` in `PanelView`). Every panel key
  change is logged in the `panel` category as `panel key gained/lost:
  trigger=click|Esc|nudge|other` (`PanelKeyAttribution`, a timing-based guess for
  the log only). Typing needs a key window, so an inline edit activates Psst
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

Run the model tests (387 at the time of writing):

```sh
cd Packages/PsstCore; and swift test
```

Read the app's logs (subsystem `com.pwaiting.Psst`; categories `appearance`,
`panel`, `edit`, `capture`, `alert`, `lifecycle`). Log at `notice` level or above so entries are persisted
(`debug`/`info` entries are not kept). Example:

```sh
/usr/bin/log show --last 10m --predicate 'subsystem == "com.pwaiting.Psst" AND category == "edit"'
```

DEBUG builds only: shorten the nudge timings for hand-testing (read at launch,
so quit and relaunch Psst after changing them; each key is seconds, all
optional):

```sh
defaults write com.pwaiting.Psst PsstDebugAlertInterval -float 60
```

Other keys: `PsstDebugUrgentInterval`, `PsstDebugPresentThreshold` (idle counted up
to this), `PsstDebugAwayThreshold` (delivered uncounted up to this, held over
it) and `PsstDebugLateTolerance`, plus `PsstDebugClockOffset` (runs the item clock
ahead, e.g. 86400 to test tomorrow's morning review). Clear one with `defaults delete
com.pwaiting.Psst <key>`. Launch logs one `alert` line saying whether an override is in effect.

Logs must not contain item text (or draft text): log lengths and priorities
only. The temporary item-text excerpts in the `edit` log were removed in
milestone 4.

## Status

Milestones 1 to 4 are done in code. Inline editing is complete and confirmed by
hand-testing. Quick capture (milestone 4) is built and unit-tested; its UI
hand-test (`docs/milestone-4.md`) is still owed.

**Milestone 5 is done and hand-tested** (plan `docs/milestone-5.md`). The user
ran all 16 steps of `docs/milestone-5-handtest.md` (checkpoint 3 included) on
2026-12-11: all passed, and the alert and lifecycle logs held no item text.

**Milestones 6 to 12 are done in code** (`docs/milestone-6.md` to `-12.md`),
awaiting hand-test. Tester build steps: `docs/release.md`.

Next: the user's hand-tests (M5 to M12) and fixing whatever the first Mac
build reports. Then the roadmap in the README. Each milestone is on its own
branch (`claude/psst-m6` … `-m12`, stacked) for one pull request each.

Known minor issues:

- Dragging the panel works only from its top strip, not from inside the card
  (low priority).
- The per-mouseDown log in `FloatingPanel.sendEvent` is still a diagnostic; the
  user hasn't said to remove it.

## Milestones

1. Scaffold. Done.
2. Model + persistence (39 tests). Done.
3. Floating panel (menu-bar shell, inline edit, undo, dark mode). Done,
   including the inline-edit reliability work (commits 4bfbe01 to d73f0e4).
4. Quick capture: global hotkey (Ctrl-Option-Space) opens a small input box,
   Return saves, optional priority pick (default Normal), Esc keeps a draft.
   Hotkey-conflict message and "(draft saved)" in the bell menu; temporary
   "Add Test Item" menu and item-text log excerpts removed. Code done, 104
   tests; awaiting the user's hand-test. Plan and checklist:
   `docs/milestone-4.md`.
5. Priority tiers live: notifications, sounds, repeats, escalation, Urgent
   Done/Snooze flow, presence rule, launch at login. Done (273 tests); hand-test
   `docs/milestone-5-handtest.md` passed 2026-12-11.
6. Morning carryover (Keep / Drop / Later), Done today list, Fresh start,
   "keeps getting snoozed" prompt. Done in code (291 tests); awaiting hand-test.
7. Settings: alert intervals, sounds, hotkey, quiet hours, hide notification
   text, countdown indicator, short Up next list, completion celebration. Done
   in code (310 tests); awaiting hand-test.
8. Natural-language capture ("tomorrow at 2pm") and due times; rapid capture
   (Shift-Return). Done in code (332 tests); awaiting hand-test.
9. Repeating items (daily, weekdays, weekly, monthly, every N days, N days
   after Done; at most one overdue copy). First tester release after this.
   Done in code (352 tests); awaiting hand-test.
10. Start button (25-minute block, then Done / More time / Stuck) and an
    optional typed "first step" line. No AI breakdown (parked by the user).
    Done in code (362 tests); awaiting hand-test.
11. Apple Reminders "Psst" list as an inbox (Siri capture), Shortcuts actions
    and psst:// links. Done in code (375 tests); awaiting hand-test.
12. Desktop widget (read-only, opens the panel) and calendar-aware hold
    (busy event = quiet-hours treatment plus hidden text). Plus the menu-bar bell
    (rings on a nudge, dot while unanswered). Done in code (387 tests);
    awaiting hand-test. The widget may need a Personal Team signature.

No points, levels or streaks, ever (decided): only an optional completion
sound/animation and a Done today count.

Roadmap (README only, not v1): iPhone input-only app with Siri/CarPlay
capture, iCloud sync, idle-Mac push fallback for Urgent items,
dyslexia-friendly reading mode, archive of old Done/Dropped items (never
silent deletes).
