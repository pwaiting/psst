# Psst

**A to-do app for people with ADHD that taps you on the shoulder.**

Most to-do apps are passive: you write a task down, then it sits in a list
you have to remember to open. If remembering to open the list were something
you could reliably do, you probably wouldn't need the list.

Psst flips that. Capture a thought in a second with a global hotkey, and Psst
takes over the remembering. Important items interrupt you, politely at first
and then less politely, until you deal with them.

> Status: early development. Version 1 is a macOS app.

## The "tap on the shoulder" idea

Every item has a priority, and the priority decides how hard Psst nudges:

| Priority | Behaviour |
| --- | --- |
| **Normal** | Subtle colour only. No sound. It waits for you. |
| **Alert** | Soft chime. The panel slides into view. Repeats every N minutes (default 30). |
| **Urgent** | Louder sound, red styling, repeats more often (default 10 min). Can't be dismissed with a single click: mark it Done, or Snooze it to a time you choose. |

An Alert you ignore three times is promoted to Urgent. Snoozing always means
picking a time, never a single tap, so "later" has to be a decision rather
than a reflex.

How the repeats work:

- **Capturing is silent.** The first nudge comes one interval after capture
  (30 minutes for an Alert, 10 for an Urgent). A snooze nudges when it ends.
- **Psst doesn't nag an empty chair.** If you've been idle for 5 to 30 minutes
  a nudge still plays but doesn't count as ignored. If the screen is locked or
  you've been away over 30 minutes, nudges wait and arrive once when you're
  back. A Mac that slept gets one nudge on waking, not a burst.
- **Focus modes.** macOS doesn't let a free, open-source app read whether a
  Focus is on, so Alerts and Urgents nudge through Focus. The optional macOS
  notification banners do follow your Focus settings.
- **Launch at login** is on by default, once. Turn it off in the bell menu or
  in System Settings and Psst leaves it off.

## Version 1 features

- Floating panel: always on top, on every Space, draggable, remembers where
  you put it. One large focus item, the rest smaller below.
- Quick capture: a global hotkey opens a small input box. Press Enter to save.
  Optionally pick Normal / Alert / Urgent first.
- Priority tiers with repeats and escalation, as above.
- Morning carryover: the first time you launch or wake the Mac on a new day,
  yesterday's unfinished items come back with Keep / Drop / Later, or a one-tap
  Fresh start for a big pile. A "Done today" list, and no streaks or points.
- Dates in plain words: "call the dentist tomorrow at 2pm" or "meds every day
  at 9pm". Due items wait out of sight and nudge at their time.
- Repeating items: daily, weekdays, weekly, monthly, every N days, or N days
  after done. Missed days never pile up.
- Simple settings: alert intervals, sounds, hotkey, quiet hours, a countdown to
  the next nudge.
- Start: a 25-minute block with a check-in at the end (Done / More time /
  Stuck), and an optional "first step" line for anything that feels too big.
- From your iPhone: anything added to the Apple Reminders list "Psst" (say
  "Hey Siri, add … to my Psst list") comes into Psst. Shortcuts actions and
  `psst://add?text=…` links for launchers.
- A desktop widget with what's next, and an optional calendar-aware hold:
  during a busy meeting, Alerts wait and Urgents come silently.

## Building

Requirements:

- macOS 14 or later
- Xcode 26 or later (full Xcode, not just the Command Line Tools)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)

```sh
brew install xcodegen
```

The Xcode project is generated from `project.yml` and is not checked in, so
generate it after cloning (and again whenever `project.yml` changes):

```sh
git clone https://github.com/pwaiting/psst.git
```

```sh
cd psst
```

```sh
xcodegen
```

```sh
open Psst.xcodeproj
```

Then pick the **Psst** scheme and press Run. The app is signed locally
("Sign to Run Locally"), so no developer account is needed.

### Tests

The model layer lives in a standalone Swift package and its tests run without
Xcode's UI:

```sh
cd Packages/PsstCore
swift test
```

## Project layout

```
project.yml            XcodeGen definition for the macOS app
Packages/PsstCore/     Model, persistence, scheduling. No UI, no AppKit.
Psst/                  macOS app: SwiftUI views, floating panel, hotkey, alerts
```

`PsstCore` is deliberately free of UI and platform-specific code so a future
iPhone app can reuse it unchanged.

## Roadmap

Beyond version 1, in no particular order:

- **iPhone input-only app** with Siri and CarPlay capture, so a thought can be
  saved hands-free while driving or walking.
- **iCloud sync** between devices.
- **Idle-Mac push fallback** for Urgent items: if the Mac is asleep or you're
  away from it, push the nudge to your phone.
- **Dyslexia-friendly reading mode** with bionic-style bolding.

## Principles

See [PRINCIPLES.md](PRINCIPLES.md). The first one: never lose a captured
thought.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
