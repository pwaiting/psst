# Milestone 5: final hand-test

This replaces checkpoint 3's checklist and adds the steps written in the cloud
(notifications, launch at login, Undo on a snoozed item). The cloud can't
compile the Mac app, only the PsstCore tests, so **the first build may show
compiler errors**. If it does, paste them into the thread and nothing else is
needed: they get fixed in the cloud.

## Build and relaunch

Run these in your `psst` folder, one at a time (fish).

```fish
git fetch origin
```

```fish
git checkout claude/project-thread-2bjjul
```

```fish
git pull
```

```fish
xcodegen
```

```fish
xcodebuild -project Psst.xcodeproj -scheme Psst -configuration Debug -derivedDataPath build build
```

Quit the running Psst from the bell menu (Quit Psst), then:

```fish
open build/Build/Products/Debug/Psst.app
```

Debug timings make a repeat take seconds (they stay set from before; check with
the first command):

```fish
defaults read com.pwaiting.Psst
```

```fish
defaults write com.pwaiting.Psst PsstDebugAlertInterval -float 60
```

```fish
defaults write com.pwaiting.Psst PsstDebugUrgentInterval -float 20
```

## Checkpoint 3 (pulse, snoozed list, picker)

1. **Alert pulse.** Capture an Alert. After 60 s the card (and its Up next row)
   pulses slowly in the Alert colour. Got it stops it; the next repeat brings it
   back.
2. **Escalated Urgent.** Capture an Urgent and ignore it. Nudges 1 to 3 pulse
   slowly; the 4th (about 80 s) is faster, thicker and red. Snooze… stops it; on
   return it is slow again.
3. **Reduce Motion.** System Settings > Accessibility > Display > Reduce
   Motion on: a waiting item has a steady thin border, an escalated Urgent a
   steady thick red one. Turn it back off.
4. **No early nudges.** Leave an Urgent unanswered about 2 minutes. In the log,
   consecutive `nudge:` lines for the same item are at least 20 s apart.
5. **Snoozed list.** Snooze two items (one In 1 hour, one to tomorrow via Pick a
   time…). The "2 snoozed" line is collapsed; expand it: soonest first, priority
   colours, times in words ("Today …", "Tomorrow …").
6. **Wake now** on one: it leaves the list, appears on the panel and nudges
   within about a second.
7. **Done and Snooze… from the list.** Snooze… on a row: pick a new time; its row
   shows it.
8. **Picker text.** Snooze… > Pick a time…: a line like "Sat, Dec 12, 10:28 PM"
   beside Snooze, updating as you click days.
9. **Panel clicks don't steal the keyboard.** With another app in front, click
   a button or blank space on the panel: typing still goes to the other app.
   Clicking an item's text still starts an edit.

## New in this build

10. **Undo on a snoozed item (fixed).** In the snoozed list press Done, then Undo
    within 10 s: the item goes back into the snoozed list with its original wake
    time. It does not appear on the panel or nudge.
11. **Undo on a normal Done.** Done on a nudged Alert, then Undo: it comes back
    as it was (same waiting mark), and doesn't nudge instantly.
12. **Notifications, first ask.** Capture an Alert: macOS asks once whether Psst
    may send notifications (if no prompt appears, the debug build in `build/`
    may not get one; copy `Psst.app` to `~/Applications` and test from there).
    Allow.
13. **Banners.** At each nudge a silent banner appears with the item's text.
    The next repeat replaces it (no stack). Press Done, Got it or Snooze… on the
    panel: the banner disappears from Notification Center. Click a banner: the
    panel comes forward.
14. **Denied.** System Settings > Notifications > Psst: turn Allow off. Open the
    bell menu: "Notifications are off. Psst still shows its panel." with
    **Open Notification Settings…**, which opens that page. Nudges still slide
    in and sound. Turn it back on and the line goes away the next time you open
    the menu.
15. **Launch at Login.** The bell menu has a **Launch at Login** toggle. A debug
    build doesn't turn it on by itself (the `lifecycle` log says
    `action=leaveAlone(debugBuild)`). Turn it on: macOS may show a "background
    item added" banner. System Settings > General > Login Items lists Psst. Turn
    it off in System Settings: the menu's check mark follows. Log out and in with
    it on: Psst is running and the panel shows. Leave it however you like
    afterwards (note: it points at this debug build's location).
16. **Logs** (no item text anywhere):

```fish
/usr/bin/log show --last 15m --predicate 'subsystem == "com.pwaiting.Psst" AND category == "alert"'
```

```fish
/usr/bin/log show --last 15m --predicate 'subsystem == "com.pwaiting.Psst" AND category == "lifecycle"'
```

Report what passed and anything odd in the thread, with the log output for
anything that failed.
