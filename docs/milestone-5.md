# Milestone 5: priority tiers live

Status: **all steps done in code (0 to 10, 12, 13; 11 dropped). 273 PsstCore
tests passing (run on Linux in the cloud too). Hand-test checkpoints 1 and 2
passed. The user chose (2026-12-11) to carry on in the cloud without waiting for
checkpoint 3, so checkpoint 3 is folded into the final hand-test,
`docs/milestone-5-handtest.md`.** The repo is on GitHub (pwaiting/psst).

## Resume here

**2026-12-11, cloud session:** steps 10, 12 and 13 were written in the cloud
(Linux: PsstCore tests run there, the app itself could not be compiled). Also
done: Undo after Done restores the exact prior state (`ItemStore.undoResolve`,
a snoozed item stays snoozed), the dead `DeliveryPlan.highlight` is gone, and a
"Got it" time in the future is repaired when the clock goes back. **Next = the
user builds on the Mac and runs `docs/milestone-5-handtest.md`.** Do not claim
the UI works until they confirm. The note below is the state before that.

State at the earlier note:

- Done and committed: steps 0 to 7 (PsstCore), step 8 (app layer), the
  checkpoint 1 fixes, step 9 (panel UI) and step 9b (after checkpoint 2: the
  coalescing bug fix, the pulsing border, the snoozed list; see "Step 9b as
  built"). `git log` shows them.
- Checkpoint 2 passed (all 13 tests). Its log showed the coalescing bug, and the
  user chose the pulsing border over the 4 s flash and asked for the snoozed list
  (an item had been snoozed 6 days out by accident).
- 260 PsstCore tests, all passing. The app builds.
- Also during checkpoint 3: button and blank-area clicks made the panel key. Now
  `becomesKeyOnlyIfNeeded`; the date picker popover asks for key itself; key
  changes are logged (`panel` category). To hand-check, including that an inline
  edit still starts when another app is in front.
- Fixed during checkpoint 3: "Pick a time…" could store a different time from
  the one chosen. The picker's `in: earliest...` limit moved each time SwiftUI
  rebuilt the popover, and the picker then changed its own value (to that
  instant, or on screen only). The limit is gone; past times only disable Snooze.
  The text, button and stored time use `SnoozeChoices.pickedTime`. The exact
  clicks that triggered it in the hand-test are not known. To hand-check.
- Debug override (DEBUG builds, read at launch; see `CLAUDE.md`, "Build and
  test"): `PsstDebugAlertInterval`, `PsstDebugUrgentInterval`,
  `PsstDebugPresentThreshold`, `PsstDebugAwayThreshold`,
  `PsstDebugLateTolerance`. The plan's values: 60, 20, 20, 90, 10 seconds.
- Unconfirmed until checkpoint 3: how the pulse looks (ordinary versus
  escalated, and with Reduce Motion); the snoozed list's layout and that its
  buttons and the picker take mouse clicks on the non-activating panel.
- After checkpoint 3: step 10 `NotificationService` and its bell-menu line, step
  12 `LaunchAtLogin` and `lifecycle` logging, step 13 docs (README lines, final
  CLAUDE.md pass, checklist run).
- Rules that still apply: no synthetic input (including AppleScript and System
  Events), no item text in logs, never take keyboard focus from a nudge, don't
  push, small focused commits, tests passing at each.

### Step 9b as built (after hand-test checkpoint 2)

Three commits, in this order.

1. **Coalescing bug (`NudgeEngine.run`).** The 10 s window used to apply on every
   run, so a heartbeat or re-arm run with nothing due pulled an item in up to 10 s
   early (Urgent nudges 11 s apart in the log with the 20 s debug interval). Now a
   run does nothing unless an item is due now, and the window only applies when an
   item due now will be delivered (not held). Otherwise the pass uses lookahead 0.
   Holds are still recorded for everything due now or within the window, as before.
   With the shipped policy (Alert and Urgent share one presence treatment) a held
   priority is deferred anyway, so the "will be delivered" clause is defence in
   depth: mutating it alone isn't caught by a test, mutating the "due now" guard is.
2. **Unanswered nudge = pulsing border (replaces the 4 s flash).**
   `NudgeCues.pulse` is `none`, `waitingPulse` or `escalatedPulse`, derived from the
   item, settings and `now` (a snooze that hasn't ended never pulses). The card and
   its "Up next" row draw only that: a slow pulse in the priority's colour while a
   nudge is unanswered (it stops on Got it, Done, Snooze or a priority change, and
   the next nudge brings it back); an escalated Urgent gets a faster, thicker, red
   pulse. Reduce Motion gives a steady border (escalated: thick and red).
   `NudgeHighlights` is gone; `PanelController.nudge(nudged:)` only logs the count.
   `DeliveryPlan.highlight` still exists in PsstCore (tested) but nothing draws it.
3. **Snoozed list.** The "N snoozed" line is a disclosure, collapsed by default (it
   collapses again when the list empties). Expanded, each snoozed item shows its
   priority colour, title and wake time in words ("Today 8:33 PM", "Tomorrow 8:00
   AM", "Sat, Nov 28, 10:28 PM"), soonest first, with **Wake now**, **Done** (the
   usual 10 s Undo bar) and **Snooze…** (the same menu and picker as the cards,
   replacing the time). `ItemStore.wakeNow(_:)` sets `snoozedUntil` to now and
   saves through the normal atomic path; the item is then due, so the next engine
   run nudges it once (the coordinator re-arms on the save, so within about a
   second). It does nothing for an item that isn't snoozed. `SnoozedList` (pure)
   picks and orders the items and words the times. The "Pick a time…" popover now
   shows the chosen date and time in words beside the Snooze button. Undo after
   Done from the list brings the item back active, not snoozed (a Done clears the
   snooze, as it always did).

The old "flash" wording elsewhere in this file (the delivery plan's `highlight`,
the app-layer notes, the checklist's flash) is superseded by the pulse.

### Step 9 as built

- `NudgeCues` (PsstCore, tested): waiting mark, escalated pulse, promoted label,
  Got it offered for Alert only (while a nudge is unanswered), Snooze offered for
  Alert and Urgent. The panel only draws what it says.
- `PanelView`: Alert card Done, Got it, Snooze…; Urgent card Done and Snooze…
  only. Smaller Alert/Urgent rows have a "…" menu (Got it for Alert, Snooze…).
  Snooze… is a menu of three or four fixed times (see `SnoozeChoices`) plus "Pick a time…"; none is
  preselected. The time is worked out when the user chooses, not when the menu
  was drawn. "Pick a time…" is a popover with a graphical date and time picker
  (mouse only, so Psst never takes the keyboard) and a Snooze button disabled
  until the time is in the future.
- Flash: `NudgeHighlights` (4 s) draws a border on the nudged card. Escalated
  Urgent pulses slowly; with Reduce Motion both are a steady border instead.
- Promoted Alert: card label "URGENT  promoted from Alert", row "Urgent (promoted)".
- Urgent has no dismiss: no Got it, no Esc handling, closing the panel only hides it.
- Not done yet: notifications (step 10), launch at login (step 12).

### Step 8 as built

- Files in `Psst/Alerts/`: `SystemIdleSource`, `NudgeCoordinator`, `NudgeSound`,
  `DebugTimingOverride` (`NudgeTimings`). `PsstLog.alert`. `PanelController.nudge`.
  Wired in `AppDelegate` (the coordinator starts last in launch).
- Sounds: Alert Glass (0.7), Urgent Funk (0.9), escalated Sosumi twice (1.0).
- `PanelController.nudge(highlight:)` slides in or fronts the panel without
  activating. The highlight ids are only logged (a count) until step 9 draws them.
- Debug override: `defaults` keys `PsstDebugAlertInterval`,
  `PsstDebugUrgentInterval`, `PsstDebugAlertIdleThreshold`,
  `PsstDebugUrgentIdleThreshold` (seconds, DEBUG builds only, read at launch).
  `lateTolerance` is not overridden (120 s), so with short intervals a nudge is
  only "late" after a real gap such as sleep or quit.
- The `alert` log records the held set only when it changes, and timer/heartbeat
  runs that deliver nothing are not logged, so the 10 s presence poll isn't noisy.
- Not logged (the plan listed it): per-nudge "seconds late". `Nudge` doesn't carry
  it; the coordinator logs `wasLate`, and "timer fired Ns late" for timer lag.

## What changed in the third revision (after hand-test checkpoint 1)

Checkpoint 1 passed (12 tests, checked against the `alert` log). Then:

- **One set of presence bands for both tiers** (supersedes the two-threshold
  wording below wherever it differs): idle up to 5 minutes is delivered and
  counted; 5 to 30 minutes is delivered with sound but not counted; locked or
  idle over 30 minutes is held. An Alert used to be held at 5 minutes. Policy
  fields are now `presentThreshold` and `awayThreshold`.
- **Coalescing window (bug fix).** Items due a second apart produced two passes
  and two sounds (Alert 30 and Urgent 10 minute repeats line up every half
  hour). A pass now also takes anything due within the next 10 seconds
  (`NudgeSettings.coalescingWindow`, passed as `NudgeContext.lookahead`): one
  pass, one sound, loudest wins. Items pulled in early repeat one interval from
  then.
- **Slide-in made visible.** `FloatingPanel` no longer lets AppKit pull the
  off-screen start frame back on screen (`constrainFrameRect`), the slide takes
  about 250 ms from the nearest screen edge, and Reduce Motion (or a neighbouring
  display in the way) gives a fade. An already-visible panel just comes forward.
- **Debug override** also scales `lateTolerance` (`PsstDebugLateTolerance`) and the
  idle keys are now `PsstDebugPresentThreshold` / `PsstDebugAwayThreshold`.

## What changed in the second revision

- **Two presence thresholds.** Alert is held when locked or idle over 5 minutes.
  Urgent still delivers with sound when idle 5 to 30 minutes (but is not counted
  as ignored) and is held only when locked or idle over 30 minutes.
- **"Got it" no longer resets the ignore count.** It quiets the current nudge
  only. Done, Snooze or a priority change reset it, so repeatedly pressing Got it
  still leads to promotion.
- Preset times 18:00 / 08:00, the ignore-count reset at promotion, and no
  auto-registering the login item in DEBUG builds are confirmed.
- Item text in notifications is OK for M5; "hide notification text" joins the M7
  list.

## What changed in the first revision

- Alert to Urgent **promotion is kept** (the earlier "Alert never escalates" was
  withdrawn). README and CLAUDE.md stay as they are on promotion.
- Urgent now has a separate **escalation** (louder sound and pulse) after 3
  ignored nudges. A snooze resets it. A promoted Alert stays Urgent.
- Capture timing, the late-nudge rule and the Focus fallback are confirmed.
- New: **presence rule** (locked or idle more than 5 minutes means no sound, no
  ignore-count, shown on return) and **launch at login**.
- The decision logic moved into a testable `NudgeEngine` in `PsstCore`, so
  presence and wake sequences are unit-tested with a fake clock.

## Terms

- **Promotion:** an Alert becomes Urgent after 3 ignored nudges (existing
  behaviour, README, CLAUDE.md).
- **Escalation:** an Urgent item (native or promoted) that has been ignored 3
  times plays a louder sound and pulses.
- **Ignored:** a nudge is ignored when the next repeat finds it unanswered
  **and the user was reachable** (see presence and late nudges).
- **Answered:** Done, Snooze, or a priority change. These reset the ignore count.
  Looking at the panel, editing text, closing the panel, or pressing Got it is
  **not** an answer.
- **Got it** (Alert only): quiets the current nudge (clears its mark and pulse
  and removes its notification). It does **not** reset the ignore count, so an
  Alert that is "got it" every time is still promoted at the 4th nudge.

## Goal

Alert and Urgent items start tapping the user on the shoulder: Psst's own panel
slides in and plays a sound, repeats on a schedule, Alerts get promoted and
Urgent items get louder when ignored. macOS notifications are a secondary
channel. The scheduling logic is pure and testable in `PsstCore` with an
injected clock and idle source. Psst starts at login so the nudges are actually
running.

## Decisions (made by the user)

1. **Primary nudge is Psst's own panel slide-in plus a sound.** macOS
   notifications are secondary: request permission, degrade gracefully if
   denied.
2. **Repeats:** Alert every 30 min, Urgent every 10 min, counted from capture or
   the last snooze. Constants live in `PsstCore`; Settings comes in M7.
   **Capture is a silent confirmation** (the M4 slide-in, not a nudge); the
   first nudge is at capture + interval. **A snooze nudges when it ends**, then
   repeats from that nudge.
3. **Promotion kept; Urgent escalates.** An Alert ignored 3 times becomes
   Urgent. Any Urgent ignored 3 times escalates (louder sound, pulse). A snooze
   resets the escalation to normal volume; a promoted Alert stays Urgent.
4. **Urgent ends only via Done or Snooze-to-time** (15 min, 1 hr, this evening,
   tomorrow morning, pick a time). An Alert can also be quieted with **Got it**
   until its next repeat; that does not reset the ignore count (only Done,
   Snooze or a priority change do), so repeated Got it still leads to promotion.
5. **Focus mode:** Alert respects it, Urgent breaks through. If step 0 shows
   Focus can't be read, **Alerts ignore Focus and the README says so.** (Step 0
   showed Focus can't be read, so this is now the plan.)
6. **No quiet hours in M5.**
7. **Late-nudge rule approved** (below).
8. **Presence rule, two thresholds** (HID idle from
   `CGEventSource.secondsSinceLastEventType`, no permission needed). A nudge
   counts as ignored only if the user was reachable.
   - **Both tiers (third revision):** idle 0 to 5 minutes: delivered and counted.
     Idle 5 to 30 minutes: delivered **with sound** but **not counted** as
     ignored. Held (no sound, not counted, shown on return) only when locked or
     idle over 30 minutes.
   - Both thresholds are `PsstCore` constants; tests use an injectable idle
     source.
9. **Launch at login** via `SMAppService`, on by default, with a toggle in the
   bell menu. The registration result is logged.

## Conflicts and limits found

### A. Focus mode is mostly out of macOS's reach for this app

1. **Focus doesn't affect Psst's own channel.** A panel and an `NSSound` play
   regardless of Focus. "Alert respects Focus" only works if Psst *detects*
   Focus and holds Alerts back itself. "Urgent breaks through" is then free on
   the primary channel.
2. **Detection is not available. Confirmed by step 0.** The only public API is
   `INFocusStatusCenter` (needs a usage-description string and a permission
   prompt). With the permission granted (`authorized`), macOS logged `App is
   missing Communication Notifications entitlement.` (`DNDErrorDomain` 1004) on
   every read, and `isFocused` stayed `false`. That entitlement
   (`com.apple.developer.usernotifications.communication`) can't be had by a free
   ad-hoc-signed build. This matches the forum report (see Sources). Not observed
   with a Focus actually turned on (that optional check was skipped by decision),
   but the explicit error makes the answer unreliable either way. Reading
   Focus's private database files is rejected: it needs Full Disk Access and is
   fragile.
3. **Notifications can't break through Focus.** The `timeSensitive`
   interruption level needs a capability I believe requires a paid developer
   account (unconfirmed); critical alerts need an entitlement Apple grants by
   request. A Psst notification is held back by Focus unless the user allows
   Psst in that Focus. Urgent still breaks through because its real channel is
   the panel and sound.

**Agreed fallback (decision 5), now in effect:** Focus can't be read, so Alerts
**ignore Focus** and the README says so. No Focus code is built in M5: the
`FocusSource`, `FocusState`, `FocusMonitor`, the Focus hold, and the 60-second
Focus poll are dropped from the plan (the `NudgeContext` deferral stays, because
the presence rule uses it). If Apple ever offers a Focus read without the
entitlement, it slots back in as one more reason to hold an Alert. Practical
advice for users who want quiet: turn Psst's notifications off in their Focus,
and note that Psst's own panel and sound are not affected by Focus.

### B. Snooze presets vs "Snooze always means choosing a time"

Not a conflict if the control stays a deliberate choice: one **Snooze…** button
that opens a menu with all five options equal, none highlighted or
pre-selected, never a one-click "Snooze 15 min" button. Same picker for "Later"
in M6. No notification action buttons for snooze (they'd be one-click).

### C. Macs can't be made louder than their volume

"Louder" can only mean a more insistent sound at full `NSSound` volume (relative
to the system volume). Psst won't change the system volume or output device. If
the Mac is muted the user hears nothing, so the visual cues and the
notification carry it. Notifications are posted **without a sound** so there is
never a double sound; Psst plays its own.

### D. Things the plan can't promise

- **If Psst isn't running, nothing nudges.** Launch at login (decision 9)
  covers restarts; a quit or a crash still stops nudges until the next launch.
  M5 doesn't schedule OS notifications in advance.
- **Notification permission with ad-hoc signing** is only partly understood
  (see Step 0 results): the denied state persists across rebuilds and can't be
  re-prompted, and delivery is untested. It is verified on the real Psst at step
  10.
- **Idle Mac, user away:** held nudges wait for the user; there is no phone
  push (roadmap).

### E. Consequences of the presence rule (decision 8)

- **Input is the only signal of presence.** Someone reading or watching a video
  without touching the keyboard or mouse looks idle. For an **Alert**, 5 minutes
  of that holds the nudge until their next input. For an **Urgent**, 5 to 30
  minutes still gets the sound (just not counted), and only a lock or more than
  30 minutes holds it. That is the cost of a rule that needs no permission.
- **Urgent breaks through Focus and most idleness**, but not a locked screen or
  half an hour of no input.
- **Locked-screen detection** uses `CGSessionCopyCurrentDictionary`. **Verified
  on this Mac:** while the screen is locked the dictionary gains
  `CGSSessionScreenIsLocked` (`1`), `CGSSessionScreenLockedTime` and
  `kCGSSessionSecureInputPID`; all three disappear on unlock. The key is
  undocumented, so it is treated as a bonus: if it is absent, Psst assumes
  unlocked and relies on idle time. Without lock detection the Urgent bands
  would behave as follows: a locked screen is idle, so for the first 5 minutes
  an Urgent would be delivered **and counted** to an empty room, from minute 5
  to 30 delivered uncounted, then held; an Alert would be held after 5 minutes.
  Lock detection is what makes both hold from the moment of locking. Also read:
  the session being on the console (`kCGSSessionOnConsoleKey`, fast user
  switching); key absent counts as on console.
- **Fail open:** if presence can't be determined at all, the user is treated as
  present. A missed nudge is the worse failure for this app's audience.
- **This largely answers the "no quiet hours" overnight worry** (decision 6): a
  Mac left on, locked or idle overnight stays quiet and delivers once on return
  (Alert after 5 idle minutes, Urgent after 30 or a lock). The remaining case is
  a Mac that stays awake, unlocked and receiving input.
- Returning is noticed by a 10-second poll while something is held, plus unlock
  and wake notifications as accelerators. The poll is the source of truth, since
  the unlock notification is undocumented. **If the lock key ever stops working**
  (a future macOS), the fallback needing no permission and no synthetic input is
  to track a lock flag from the `com.apple.screenIsLocked` and
  `com.apple.screenIsUnlocked` distributed notifications
  (`DistributedNotificationCenter`) in the coordinator and feed it to the same
  `IdleSource`. They are undocumented too and only fire while Psst is running, so
  a lock that started before launch would be missed (idle time covers that case
  after 5 minutes). Not built in M5: the verified key is enough.

### F. Launch at login limits

- `SMAppService.mainApp` registers the app **at its current path**. A debug
  build run from `build/` would leave a login item pointing at a stale dev
  build, so **DEBUG builds don't auto-register** (logged); the menu toggle still
  works (confirmed).
- macOS shows its own "background items added" banner the first time. Expected.
- "On by default" means: register once on the first launch with no stored
  decision, then never change it again. If the user turns it off in the menu or
  in System Settings, Psst respects that and does not re-enable it. The menu
  reads the live `SMAppService.status`, so a change made in System Settings
  shows up.
- Status `.requiresApproval` shows a menu line pointing to System Settings >
  Login Items instead of silently failing.
- **Step 0 result:** `SMAppService.mainApp` works with an ad-hoc-signed app. Status
  went `.notFound` (3) before ever registering, `.enabled` (1) after `register()`,
  `.notRegistered` (0) after `unregister()`. So the toggle treats both 3 and 0
  as "off". A **disabled** record stays in the Background Task Management
  database after `unregister()` (see Step 0 results); that is normal.

### G. Consistency with M3/M4 (constraints to respect)

- Nudges must never take keyboard focus: use `orderFrontRegardless`, never
  `NSApp.activate`. An inline edit or the capture box in progress must not be
  disturbed by a nudge arriving. The CLAUDE.md focus rules are untouched.
- Closing the panel hides it. It never dismisses an Urgent; the next repeat
  slides it back in.
- The panel today has only Done. There is no UI to drop or lower the priority of
  an item, so Urgent has no other exit in M5. Rule for later milestones: any
  Drop or priority-lowering control on an Urgent item must not be one click.
- **Undo and priority changes must restart the repeat clock.** Today `reopen`
  and `setPriority` don't touch `lastNudgedAt`, so an item reopened after Undo,
  or an old Normal item raised to Alert, would nudge immediately (its due time
  would be `createdAt + interval`, in the past). Both will set the clock start
  to now (`lastNudgedAt = now`, without marking anything awaiting) and the field
  gets a comment saying it is also the clock start. Tests below.
- Principle #1: nudge bookkeeping is saved through the same atomic path as any
  change, and a failed save must lose nothing (test below).
- `PsstItem.escalatedAt` keeps its meaning (the time of an Alert's promotion).
  Urgent escalation is derived, not stored, so there is no file change and no
  migration.

## Design: PsstCore (pure, injected clock)

### Scheduler (`NudgeScheduler`)

- `NudgeSettings`: `alertInterval` 30 min, `urgentInterval` 10 min,
  `escalationThreshold` 3 (used for **both** promotion and escalation),
  `lateTolerance` 120 s. One place for the defaults; Settings overrides them in
  M7.
- `Nudge` gains `intensity` (`.standard` or `.escalated`) and `wasLate`, and its
  old `escalated` flag is renamed `promoted` so "promotion" and "escalation"
  can't be confused. Promotion nudges play at standard Urgent intensity.
- **Promotion** (unchanged): an Alert whose unanswered nudge is found ignored
  `threshold` times becomes Urgent at that nudge, the ignore count resets to 0,
  `escalatedAt` is set, and the cadence switches to the Urgent interval. A
  promoted Alert stays Urgent through snoozes; only an explicit priority change
  alters it.
- **Escalation** is derived: `intensity(for item, settings)` is `.escalated`
  when the item is Urgent and `ignoredNudges >= threshold`. It survives
  relaunch because `ignoredNudges` is already persisted. The panel uses the same
  function for the pulse. Any answer (Done, Snooze, priority change) clears the
  count, so a snooze returns Urgent to standard volume.
- **Got it** (Alert only) stores `gotItAt = now` and nothing else: it does not
  touch `awaitingAcknowledgement` or `ignoredNudges`, so the next repeat still
  counts the nudge as ignored. The panel shows the "awaiting" mark and pulse only
  while `gotItAt` is older than `lastNudgedAt` (derived, so a new nudge brings the
  mark back). `gotItAt` is a new **optional** field: files written before it
  decode with `nil`, so there is no migration and `ItemDocument.version` stays 1.
  `ItemStore.acknowledge` (which used to reset the count) is replaced by
  `gotIt(_:)`, and the internal reset is only reached through Done, Snooze and
  `setPriority`.
- **Timeline examples.** Native Urgent captured at 0: nudges at +10, +20, +30
  (the three ignored repeats), and the **4th, at +40, is the first loud one.**
  Alert captured at 0: nudges at +30, +60, +90, and at +120 it is promoted
  (the count reaches 3), then repeats every 10 minutes at standard Urgent
  volume; it is loud 3 intervals later, at +150. (The count restarts at
  promotion: confirmed.)
- **Backwards clock changes:** `repairClocks` sets a `lastNudgedAt` (or, for an
  item never nudged, a capture time) that lies in the future to "now", so the
  item repeats one interval after the change instead of staying silent until the
  old time comes round again. The engine calls it on every run (the app also
  runs on `NSSystemClockDidChange` and its heartbeat). A forward jump is just a
  late nudge.
- **Due time:** never nudged is `createdAt + interval`; nudged is
  `lastNudgedAt + interval`; snoozed is `snoozedUntil` (nudges on expiry, then
  repeats from that nudge). Normal items have no due time. Capture's silent
  slide-in is not a nudge and doesn't count.
- **Uncounted nudges (survives sleep, wake, quit, relaunch, absence).** A nudge
  is uncounted ("late") if `now - due > lateTolerance`, or its item id is in the
  pass's `forgiving` set (it was held earlier), or its priority is in the pass's
  `uncounting` set (Urgent in the 5 to 30 minute idle band). An uncounted nudge
  is still delivered, **once**, but does **not** increment `ignoredNudges`, and
  so can't promote or escalate anything.
  After any nudge, `lastNudgedAt = now`, so the next is a full interval later
  and a long gap can never produce a backlog or a repeat burst. This one rule
  covers sleep, a closed lid, a quit app and a crash without needing to know
  which it was.
- **Pass context:** `process` and `nextDueDate` take a `NudgeContext` with
  `deferring: Set<Priority>` (held), `uncounting: Set<Priority>` (delivered, not
  counted) and `forgiving: Set<PsstItem.ID>` (previously held). A deferred item
  is skipped untouched (no bookkeeping change, not counted as ignored) and
  excluded from the next wake date, so a held-back item can't make the timer
  fire in a loop. When the deferral ends it is overdue, so it delivers once, as
  an uncounted nudge.
- **Urgent-only `gotIt` guard:** `ItemStore.gotIt` does nothing for an Urgent
  item (or a Normal one), so a stray call can't act as a one-click dismiss.

### Presence and the engine (`NudgeEngine`, new)

`NudgeEngine` is a `@MainActor` type in `PsstCore` that owns every decision
about whether and what to deliver. It has no UI imports and takes everything
from outside:

- **Clock:** the store's injected `now`.
- **`IdleSource`** (protocol): returns a `PresenceSample` (`screenLocked`,
  `idleSeconds`). The app's real implementation uses `CGEventSource` and
  `CGSession`; tests script it. `PresencePolicy` has two `PsstCore` constants,
  `presentThreshold` (300 s) and `awayThreshold` (1800 s), and one pure function
  mapping a sample and a priority to a treatment. Alert and Urgent get the same
  one (third revision):
  - `.deliver` if not locked and idle is at most 300 s;
    `.deliverUncounted` if not locked and idle is over 300 s and at most 1800 s;
    otherwise `.hold` (locked, or idle over 1800 s).
  - Boundaries belong to the lower band: exactly 300 s and exactly 1800 s.
  - If the source can't answer, the user counts as present.

`run()`:

1. Find the due items. If there are none, do nothing. (So a hold is only ever
   recorded for an item that is actually due.)
2. Take one presence sample. For each priority present among the due items,
   apply `PresencePolicy` to get `.deliver`, `.deliverUncounted` or `.hold`.
3. Items that are held are recorded by id in the engine's `heldIDs` and
   nothing is processed or played for them. (An Alert can be held while an
   Urgent in the same pass is delivered.)
4. Build the `NudgeContext`: `deferring` = the held priorities, `uncounting` =
   priorities delivered uncounted, `forgiving` = ids in `heldIDs` that are due
   now and no longer held. Call `store.processDueNudges(context)`, which saves
   first, then build the `DeliveryPlan` (below) and return it to the app.
   Processed ids leave `heldIDs`, as do ids whose item was answered, done or
   dropped meanwhile, so a stale hold can never forgive a later nudge.

`nextWake()` tells the app when to run again: `.at(date)` for the next due item
(excluding anything held), `.poll(at:)` while anything is held for presence (the
date is 10 seconds from now, or the next item that isn't held if that is sooner),
or `.none` (the type is `NudgeWake`). An Urgent delivered in the uncounted band
needs no polling. `run()` returns a `NudgeRun` (the nudges, the `DeliveryPlan`,
the presence sample used and the held ids) so the app can log without item text.

### Delivery plan (`NudgeDelivery`, new, pure)

From one pass's nudges (plus the deferred ids) it returns:

- `sound`: at most **one** per pass: none, `.alert`, `.urgent` or
  `.urgentEscalated`; the loudest of the pass wins. This is what stops a burst
  of stale sounds after wake, relaunch or return.
- `showPanel`: true if there is any nudge (the app slides in or fronts the
  panel).
- `highlight`: item ids to flash briefly (every nudged item, most urgent first).
  The lasting pulse of an escalated Urgent is derived from the item
  (`NudgeScheduler.intensity`), not from the plan.
- `notifications`: one per item (identifier is the item id, so a repeat
  replaces the previous banner instead of stacking); if a pass has more than 3
  nudges, one summary notification (count only, no text) instead. Held items
  produce no notification either; they are delivered on return.

### Snooze choices (`SnoozeChoices`, new, pure)

`options(now:calendar:)` returns the menu: In 15 minutes, In 1 hour, This
evening (18:00), Tomorrow morning (08:00), plus a custom "Pick a time…" that the
UI handles. The 18:00 and 08:00 constants live in `PsstCore` until M7. Edge
rules, all tested (including a DST change and midnight):

- "This evening" is omitted when it is less than 30 minutes away or already
  past.
- "Tomorrow morning" is 08:00 on the next calendar day, except before 05:00,
  when it is today's 08:00 and the label reads "This morning".
- A picked time must be in the future; the store already rejects anything else
  with `SnoozeError.timeNotInFuture` and the picker disables Snooze until it is
  valid (`SnoozeChoices.isValidPickedTime`).
- The menu order is fixed (15 minutes, 1 hour, this evening, tomorrow morning),
  not chronological: around 17:30 "This evening" is sooner than "In 1 hour".

### Login item policy (`LoginItemPolicy`, new, tiny)

Decides what to do at launch from: whether a decision is stored, and whether
this is a DEBUG build. No stored decision and not DEBUG: register once and store
"on". A stored decision: do nothing, ever. DEBUG: do nothing and log it. The
real `SMAppService` calls stay in the app layer.

### Store (`ItemStore`)

`processDueNudges(_ context:)` persists before returning; the app delivers only
after the save, so a crash between can lose one delivery at most and never
double-fires (the next repeat comes within one interval). It gains
`nextNudgeDate(context:)`, plus read-only helpers for the engine (`currentDate()`,
`dueItems()`) and `repairClocks()` (saves only if something changed). `reopen`
and `setPriority` restart the clock (G).
`snooze` clears the ignore count (the internal reset), `gotIt(_:)` is new (see
the scheduler), and the old public `acknowledge` is removed so nothing outside
Done, Snooze and `setPriority` can reset the count.

## Design: app layer

New folders `Psst/Alerts/` and `Psst/Lifecycle/`. Thin: decisions are in
`PsstCore`.

- **`NudgeCoordinator`** (`@MainActor`): owns the timer and the system events,
  and calls `NudgeEngine.run()` then delivers the plan. It arms **one
  wall-clock timer** (`DispatchSource` with `.walltime`, not a monotonic
  `Timer`, which doesn't advance during sleep) from `engine.nextWake()`. It runs
  on: launch; timer fire; `NSWorkspace.didWakeNotification`;
  `NSWorkspace.screensDidWakeNotification`; the unlock notification;
  `NSSystemClockDidChange`; `NSSystemTimeZoneDidChange`; `NSCalendarDayChanged`;
  every successful save (`observeSaves`, to re-arm only, never to process, so
  there is no recursion); and a 60-second safety heartbeat. It logs how late a
  timer was whenever more than a few seconds.
- **`SystemIdleSource`**: `CGEventSource.secondsSinceLastEventType(
  .combinedSessionState, eventType: CGEventType(rawValue: ~0)!)` for idle time
  and `CGSessionCopyCurrentDictionary` for lock and console state.
- **`NudgeSound`**: system sounds via `NSSound(named:)`, no bundled assets for
  M5 (Alert: a soft one such as Tink or Glass; Urgent: firmer; escalated:
  firmer again, played twice, full volume). Names are constants; M7 makes them
  selectable. A missing sound is logged and the visual cues still happen.
- **`PanelController`**: add `nudge(...)`: slide in if hidden, otherwise front
  the panel with a short highlight on the nudged items. Never activates Psst.
  The M4 capture slide-in stays as the silent confirmation.
- **Panel UI** (`PanelView.swift`, `PriorityStyle.swift`):
  - Alert card: Done, **Got it** (quiets this nudge until the next repeat; does
    not reset the ignore count), **Snooze…**
  - Urgent card: Done and **Snooze…** only. No dismiss, no Esc, no close-box
    path.
  - Rows for Alert/Urgent items get a small "…" menu (Got it for Alert,
    Snooze…) so a nudge on a non-focus item can be answered.
  - Snooze… opens a menu of the choices above; "Pick a time…" opens a date
    picker popover.
  - Escalated Urgent pulses slowly; with Reduce Motion on it shows a steady,
    stronger highlight instead (same rule the slide-in follows). Items awaiting
    an answer carry a visible mark. A promoted Alert shows its new Urgent label.
- **`NotificationService`** (secondary): `UNUserNotificationCenter`.
  Authorization is requested once, at the first Alert or Urgent capture, never
  at launch. Delivered silently. Clicking a notification brings the panel
  forward. Done, Snooze and Got it remove that item's delivered notification.
  Denied or undetermined: log it and show a bell-menu line ("Notifications are
  off. Psst still shows its panel") with a button that opens System Settings >
  Notifications, like the hotkey-conflict line. A denial can't be re-prompted
  (step 0: the denied state is keyed by bundle id and survived a rebuild), so
  that button is the only way back. Step 0 also showed the permission request
  failing instantly, with no prompt, for an app run from `/private/tmp`, and
  showing a prompt from `~/Applications`. If Psst run from `build/` doesn't get a
  prompt, hand-test notifications from a copy in `~/Applications`. Notification
  text includes the item text because a vague banner is useless (see Open
  questions). No action buttons.
- **`LaunchAtLogin`** (`Psst/Lifecycle/`): wraps `SMAppService.mainApp`.
  Applies `LoginItemPolicy` at launch, logs the registration result (status
  before and after, or the error). The bell menu has a **Launch at Login**
  toggle reflecting the live status, plus a line when the status is
  `.requiresApproval` (with a button that opens System Settings) or when
  registering failed.
- **Debug override (DEBUG builds only):** a `defaults`-based override for the
  Alert interval, Urgent interval and both idle thresholds, so the timings can be
  hand-tested in seconds rather than minutes. Logged at launch so a forgotten
  override is obvious.

## Logging

New `alert` category: `PsstLog.alert` in `Psst/Logging.swift`. Never item text.
Logs: timer armed (seconds until due, item count), run triggers (timer, wake,
unlock, clock change, heartbeat, launch), presence samples that decide a hold
(locked or idle seconds), each nudge (item id, priority, intensity, promoted,
wasLate, seconds late), the delivery plan (sound cue, showPanel, notification
count, held and deferred counts), notification authorization and delivery
errors, and the debug override if in effect.

New `lifecycle` category for launch at login: policy decision, status, and the
register or unregister result or error. Update CLAUDE.md's category list for
both.

## Tests (PsstCore, no real waiting)

Scheduler:

- Normal never nudges. Alert and Urgent first nudge at capture + interval, then
  repeat at their interval.
- Promotion as before (the existing promotion tests, with times shifted by one
  interval for the new first-nudge timing): the 4th Alert nudge promotes, count
  resets, cadence switches to the Urgent interval.
- Escalation: Urgent nudges 1 to 3 are `.standard`, the 4th (3 ignored) is
  `.escalated` and stays so; a promoted Alert escalates 3 ignored nudges after
  promotion.
- Answers: Done, Snooze and a priority change reset the count. **Got it does
  not:** after Got it, `ignoredNudges` and `awaitingAcknowledgement` are
  unchanged and the mark is hidden until the next nudge; pressing Got it on every
  nudge still promotes the Alert at the 4th. Got it is a no-op for Urgent and
  Normal items. A snooze returns an escalated Urgent to `.standard`; a snooze
  does not revert a promoted Alert. Replaces the existing
  `acknowledgingPreventsEscalation` test, which pinned the opposite.
- `gotItAt`: an old items.json without the field decodes with `nil`; a
  round trip keeps it; the "awaiting" mark is derived from `gotItAt` vs
  `lastNudgedAt`.
- Snooze: silent until the end, one nudge on expiry, repeats from that nudge.
- Late nudge after a long gap: exactly one nudge, `wasLate`, no increment, no
  promotion or escalation, next due is `now + interval`, a second pass produces
  nothing. Replaces the current sleep test, which pinned the wrong behaviour.
- Boundary: just inside and just outside `lateTolerance`.
- Context: an item in `forgiving` is uncounted even when only 30 s late; a
  priority in `uncounting` delivers but never increments, promotes or escalates;
  a priority in `deferring` is untouched.
- Many items due at once after a gap: one nudge each, none repeated, most
  urgent first.
- Deferral: deferred items are untouched, excluded from `nextDueDate`, and
  deliver exactly once when released.
- Backwards clock change: nothing fires early or twice.
- `reopen` and `setPriority` restart the clock (no immediate nudge for an old
  item).

Engine (fake clock, fake `IdleSource`):

- **Alert bands:** idle 0 and idle exactly 300 s: delivered and counted. Idle
  301 s: held. Locked at idle 0: held.
- **Urgent bands:** idle 0 and exactly 300 s: delivered and counted. Idle 301 s
  and exactly 1800 s: delivered **with sound, not counted** (the previous nudge
  isn't added to `ignoredNudges`, so nothing is promoted or escalated by it).
  Idle 1801 s: held. Locked at idle 0 and at idle 1000 s: held.
- Same pass, idle 10 minutes: the Alert is held and the Urgent is delivered
  uncounted; one sound (the Urgent's).
- An Urgent already at 3 ignored (escalated) delivered in the uncounted band
  still plays the escalated sound and its count stays at 3.
- Held nudges: nothing processed, no sound, no ignore count; repeated runs while
  held change nothing.
- Return after several intervals: one nudge per item, uncounted, ignore count
  unchanged, one sound.
- Return after a hold shorter than the late tolerance (90 s): still not counted
  (the `forgiving` set, not lateness, does it). The reverse also holds: ordinary
  lateness with nothing held is left to the scheduler's tolerance.
- Idle, locked and wake logic is also run through mutation checks (breaking the
  forgiveness, the Urgent band or a boundary makes tests fail).
- An Alert at 2 ignored, held for hours, returns: still Alert, still 2. An
  Urgent at 2 ignored, held (locked) for hours: no escalation on return.
- A hold for an item that is then marked Done or snoozed is dropped, so it can't
  forgive a later nudge after Undo.
- Nothing due records nothing, so a later on-time nudge isn't wrongly
  forgiven.
- A failing `IdleSource` counts as present.
- `nextWake()`: `.at(date)` normally, `.poll(at:)` ten seconds ahead while
  anything is held for presence (sooner if a non-held item is due sooner), `.none`
  when nothing will ever be due, and no polling for an Urgent delivered uncounted.

Delivery plan: one sound per pass, loudest wins; more than 3 nudges makes one
summary notification; per-item notification identifiers are stable; held items
produce nothing.

Snooze choices: each option's date, "this evening" omitted near or after 18:00,
"This morning" before 05:00, DST transition days, midnight.

Login item policy: first launch registers once; a stored decision never
re-registers (including after the user turned it off); DEBUG never registers.

Store: relaunch (save, reload from storage, process: one nudge per due item,
none twice); a failing storage during `processDueNudges` keeps the in-memory
state, sets `lastSaveError`, loses no item and retries on the next change;
nudge-only saves leave titles, statuses and `lastCarryoverDay` unchanged; Undo
after Done restarts the clock; `snooze` rejects past times.

Not unit-testable (UI, timers, system events, `SMAppService`): the coordinator,
the real idle source, sound, notifications and the panel. Verified from logs and
the user's hand-test; no synthetic input.

## Step 0 results

Run on macOS 27.2.1 (build 26B131), Xcode toolchain Swift 6.4.2, with a throwaway
app (`com.pwaiting.PsstSpike`, LSUIElement, ad-hoc signed, hardened runtime off,
like Psst). It lived in the session scratchpad, not the repo, and wrote a log
there. Nothing was committed. No synthetic input.

| Question | Result |
| --- | --- |
| Idle time (`CGEventSource.secondsSinceLastEventType`) | **Works, no permission, no prompt.** Values rose to 18 s with no input and dropped to about 1 s on input (50 samples). `.combinedSessionState` and `.hidSystemState` agree. |
| Lock state (`CGSessionCopyCurrentDictionary`) | **Verified by the user's hand-test (locked about 10 s).** Unlocked: no `CGSSessionScreenIsLocked` key, `kCGSSessionOnConsoleKey` is `1`. Locked (seen on the 3-second sample): `CGSSessionScreenIsLocked` = `1`, plus `CGSSessionScreenLockedTime` and `kCGSSessionSecureInputPID`; idle kept rising while locked (0.8, 3.8, 6.8 s). After unlock all three keys were gone on the next sample. |
| Focus (`INFocusStatusCenter`) | Permission prompt reached the user and was allowed (`authorized`). `isFocused` stayed `false`, and macOS logged `App is missing Communication Notifications entitlement.` on every read. **Not usable.** Not observed with a Focus on (optional check skipped by decision). |
| Focus permission after an ad-hoc rebuild | **Reset to "not determined"** (changed code hash). TCC-style permissions don't survive ad-hoc rebuilds. Moot for Focus; Psst's remaining features need no TCC permission. |
| Notification prompt | From `/private/tmp`: the request failed **instantly with no prompt** (`UNErrorDomain` 1, "Notifications are not allowed"). From `~/Applications`: a permission prompt was presented (as a system notification). It ended in **denied**; I can't tell whether it was declined or dismissed. |
| Notification setting after an ad-hoc rebuild | **Persisted** (the denied state survived), because it is keyed by bundle id. A denial can't be re-prompted. |
| Notification delivery, silent, replace-by-id | **Not tested** (permission was denied). Deferred to step 10 on the real Psst, by decision. |
| Login item (`SMAppService.mainApp`) | **Works with ad-hoc signing.** Status 3 (`.notFound`) before, 1 (`.enabled`) after `register()`, 0 (`.notRegistered`) after `unregister()`. macOS posted its one-time "background item added" notification. |
| Login item cleanup | Unregistered in the same run. `sfltool dumpbtm` still lists a **disabled** record (`disabled, allowed, notified`) for `com.pwaiting.PsstSpike` pointing at the now-deleted app. It is inactive and should be pruned by macOS; a full reset (`sfltool resetbtm`) would wipe every app's entry, so it was not used. |
| System sounds | **All 14 exist** and load with `NSSound(named:)`: Tink, Glass, Ping, Hero, Sosumi, Submarine, Funk, Basso, Purr, Pop, Frog, Morse, Blow, Bottle (0.56 to 2.16 s). |

**Consequences for the plan**

- Focus is dropped (done above): Alerts ignore Focus; README says so.
- Presence works as designed with idle time and the verified lock key; step 4
  can rely on both.
- Notifications: build as planned, but plan for the denied state as the normal
  one to test (bell-menu line plus a button to System Settings).
- Login item: build as planned; treat status 3 and 0 as off.

**Cleanup and how to reset what was granted**

- Spike process: stopped (`pgrep -x PsstSpike` finds nothing).
- Login item: registered and **unregistered** in the spike run (status 0 after).
  A disabled record remains in macOS's login-items database; it does not run
  anything. Deleting the app (done) is what lets macOS drop it.
- Permissions: `tccutil reset All com.pwaiting.PsstSpike` ran successfully
  (clears the Focus approval). The notification setting is not TCC; it is under
  System Settings > Notifications ("PsstSpike" may still be listed until macOS
  prunes it; switch it off or ignore it).
- `~/Applications/PsstSpike.app` was removed. `~/Applications` itself already
  existed and was not changed otherwise.
- Left in the scratchpad (outside the repo): the spike sources, its log, and a
  prompt-free `SpikeSample.app` for the optional lock test below.

**Hand-tests after the spike**

1. Lock key: **done by the user, result above.**
2. Focus with a Focus on: skipped by decision.
3. Notification delivery: skipped; tested on the real Psst at step 10.

## Order of work

Each step builds, passes tests and is its own commit. Nothing is pushed.

0. **DONE. Spike (throwaway, not committed): what macOS actually allows.** On this Mac
   with the ad-hoc build: does the notification prompt appear for an LSUIElement
   app, does a banner arrive, does the permission survive a rebuild; does
   `INFocusStatusCenter` report Focus on and off (and what prompt and plist key
   it needs); does `CGEventSource` idle time behave as expected and do the lock
   and console keys in `CGSessionCopyCurrentDictionary` read correctly; does
   `SMAppService.mainApp.register()` work for the ad-hoc build and what status
   does it return; do the candidate system sound names exist. Report the
   results and stop for the user's call on Focus before building on them.
1. Scheduler rework in `PsstCore`: intensity and `promoted`, capture-plus-
   interval timing, late-nudge rule, `gotIt` (with the optional `gotItAt` field,
   not resetting the count) replacing `acknowledge`, clock restart on `reopen`
   and `setPriority`. Rewrite the affected tests.
2. `NudgeContext` (deferring, uncounting, forgiving) on the scheduler and store.
3. `NudgeDelivery` plan, with tests.
4. `IdleSource`, `PresencePolicy` (two thresholds) and `NudgeEngine`, with tests
   for each band and both boundaries.
5. `SnoozeChoices`, with tests.
6. `LoginItemPolicy`, with tests.
7. Store-level tests (relaunch, failed save, undo).
8. App: `SystemIdleSource`, `NudgeCoordinator`, `NudgeSound`, `PsstLog.alert`,
   panel `nudge(...)`, the debug override. **Hand-test checkpoint 1** (timing,
   sleep and wake, relaunch, presence).
9. Panel UI: Got it, Snooze… menu, picker, Urgent without dismiss, pulse,
   promotion label. **Hand-test checkpoint 2** (passed).
9b. After checkpoint 2: the coalescing fix, the pulsing border for an unanswered
    nudge (replaces the flash), the snoozed list with Wake now, and the picker's
    spelled-out time. **Hand-test checkpoint 3.**
10. `NotificationService` and its bell-menu line.
11. (Dropped: Focus can't be read. Only the README line remains, in step 13.)
12. `LaunchAtLogin`, the bell-menu toggle and `lifecycle` logging.
13. Docs: README (a line saying Alerts ignore Focus and why, launch at login in
    the feature list,
    the presence behaviour, the repeat timing), CLAUDE.md (approved behaviour,
    architecture, log categories, status, milestones, test count), this file's
    status, and the final checklist run.

## Hand-test checklist

For the user, after steps 8 and 9 and again at the end. Use the debug override so
a repeat takes seconds. The plan assumes Alert 60 s, Urgent 20 s, present
threshold 20 s, away threshold 90 s and late tolerance 10 s (commands in
`CLAUDE.md`, "Build and test").

1. **Alert nudge.** Capture an Alert, hide the panel. Capture itself slides the
   panel in silently. After one interval it slides in again with a soft chime.
2. **Alert repeat and Got it.** Leave it: it repeats each interval. Press Got
   it: the mark and pulse clear and it nudges again at the next repeat. Press
   Got it after **every** nudge: it is still promoted to Urgent at the 4th
   (Got it doesn't reset the count). Done or Snooze on a fresh Alert does reset
   it: it then needs 4 more nudges to be promoted.
3. **Promotion.** Capture an Alert and ignore it. At the 4th nudge (240 s) it
   becomes Urgent: the label changes, the sound is the Urgent one, and there is
   no dismiss button from then on.
4. **Urgent escalation.** Capture an Urgent and ignore it: standard sound for
   nudges 1 to 3, the 4th (80 s) is louder and the item pulses. There is no
   dismiss; Esc and closing the panel don't dismiss it (the panel comes back at
   the next repeat). A promoted Alert goes loud 3 repeats after promotion
   (300 s).
5. **Snooze… is always a choice.** Both cards show Snooze… which opens a menu
   of three or four times and "Pick a time…", with nothing pre-selected. "This
   evening" is left out when it is less than 30 minutes away or already past
   (so from about 17:30 on there are three times: 15 minutes, 1 hour, tomorrow
   morning; in the small hours "Tomorrow morning" reads "This morning"). Pick 15
   minutes: the item hides ("1 snoozed"), then nudges when the time arrives,
   then repeats from there. A time in the past in "Pick a time…" can't be
   confirmed, and the popover spells out the chosen date and time.
6. **Snooze resets escalation.** Snooze an escalated Urgent: when it returns it
   is standard volume, not loud. A promoted Alert is still Urgent after a snooze.
7. **Done and Undo.** Done on a nudged item stops its nudges; Undo within 10 s
   restores it with a fresh clock (no immediate nudge).
8. **Sleep.** Capture an Urgent and let it nudge once. Sleep the Mac (Apple menu)
   for several intervals, then wake it: **one** nudge, one sound, and it is
   not loud just because of the sleep.
9. **Locked means no sound.** Capture an Urgent and an Alert. Lock the screen
   (Control-Command-Q) and leave it for several intervals: no sound, nothing
   from Psst. Unlock: **one** nudge per item arrives within about 10 seconds and
   neither ignore count has moved (nothing is promoted or loud).
10. **The idle bands.** Keep touching the mouse or keyboard: Alert and Urgent
    nudges play normally and count. Stop for longer than the present threshold but
    shorter than the away one: **both still play their sound** but don't count
    (watch nothing promote or escalate while you sit idle in this band). Stay
    idle past the away threshold: both hold. Touch the mouse: one nudge per held
    item arrives, uncounted.
11. **Relaunch.** Quit from the bell menu, wait past a due time, relaunch: one
    nudge for the overdue item, no burst. Repeat with several Alert and Urgent
    items overdue: one sound total, all shown in the panel.
12. **Quit and relaunch before due.** The repeat clock carries on (no immediate
    nudge, no skipped one).
13. **Clock changes.** Move the system time forward and back a few minutes: no
    early or duplicate nudges.
14. **Typing isn't interrupted.** Start an inline edit, and also open the capture
    box, then let a nudge arrive: the panel moves and sounds, your typing and
    focus are unaffected.
15. **Muted Mac.** Mute the volume: the slide-in and pulse still happen, no
    crash, and (if allowed) a notification appears.
16. **Notifications.** The first Alert/Urgent capture asks for permission once.
    Allow: a silent banner per nudge, replaced (not stacked) by the next repeat,
    removed when you press Done; clicking it brings the panel forward. Deny:
    nothing breaks and the bell menu says notifications are off.
17. **Focus (documented limitation).** Turn a Focus on and let an Alert come due:
    it still slides in and chimes (Psst can't read Focus), and the README says
    so. Its notification (if you allowed them) is held back by the Focus as
    normal. Urgent behaves the same.
18. **Launch at login.** The bell menu has **Launch at Login**, on for a fresh
    install of a release build (you'll see macOS's one-time background-items
    banner). Log out and in (or restart): Psst is running and the panel shows.
    Turn it off in the menu: it stays off after a relaunch, and System Settings >
    Login Items agrees. Turn it off there instead: the menu follows.
19. **Logs.** In the `alert` and `lifecycle` categories you can follow every
    timer, nudge, hold, plan and login-item result, and no item text appears:

```sh
/usr/bin/log show --last 10m --predicate 'subsystem == "com.pwaiting.Psst" AND category == "alert"'
```

```sh
/usr/bin/log show --last 10m --predicate 'subsystem == "com.pwaiting.Psst" AND category == "lifecycle"'
```

## Out of scope for M5

Settings UI (M7), selectable sounds, quiet hours, morning carryover UI (M6),
the iPhone push fallback, snooze or priority controls on Normal items,
notification action buttons, a manual "Pause Alerts" switch.

**M7 list** (carried forward): Settings for intervals, sounds and hotkey; a
**"hide notification text"** option; user-adjustable idle thresholds and snooze
times.

## Open questions

None. Two checks are deferred by decision and have defaults the plan follows:

1. **Notification delivery** (silent, replace-by-id, permission from `build/`) is
   tested on the real Psst at step 10, denied state first.
2. **Focus with a Focus on** is not observed; the entitlement error is already
   conclusive for the plan.

Resolved: Alert promotion kept, with the ignore-count reset at promotion; capture
timing; snooze resets Urgent escalation and a promoted Alert stays Urgent; Got it
no longer resets the count; presence rule with two thresholds (Alert 5 min,
Urgent 5 to 30 min delivered uncounted, over 30 min or locked held); preset times
18:00 and 08:00; late-nudge rule; quiet hours (superseded by the presence rule);
launch at login, with DEBUG builds not auto-registering; item text in
notifications (hide option on the M7 list); Focus (unreadable, so Alerts ignore
it and the README says so).

## Sources

- [Apple Developer Forums: Reading Focus status in a macOS utility](https://developer.apple.com/forums/thread/856012) (single report; unconfirmed)
- [Apple: INFocusStatus](https://developer.apple.com/documentation/intents/infocusstatus.md)
- [Apple: UNNotificationInterruptionLevel.timeSensitive](https://developer.apple.com/tutorials/data/documentation/usernotifications/unnotificationinterruptionlevel/timesensitive.md)
