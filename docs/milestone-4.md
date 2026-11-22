# Milestone 4: quick capture

Status: **approved, not started.** Approved by the user with the decisions and
additions below. Work through "Order of work" in order, in small commits, and
build and run after each.

## Goal

Press a global hotkey from any app and a small box appears. Type, press Return,
and the thought is saved. Focus goes back to the app the user was in. Normal is
the default priority; the user can optionally pick Alert or Urgent first.

## Decisions (made by the user)

1. **Default hotkey: ⌃⌥Space.** It doesn't clash with Spotlight (⌘Space) or
   Alfred (⌥Space) and is hard to hit by accident. It is stored through
   KeyboardShortcuts, so milestone 7's Settings only has to add the recorder.
   Until then it can't be changed from the UI.
2. **Esc, or clicking away, with text typed keeps the text as a draft.** The
   draft reappears the next time the box opens. It is saved on every keystroke,
   so a crash or quit doesn't lose it. It is cleared only after the item has
   actually been saved. (Principle #1: never lose a captured thought. Discarding
   would break it; auto-saving could create items the user meant to abandon.)
3. **After a capture, the main panel behaves as it does today:** Normal shows
   the panel without taking focus; Alert and Urgent slide it in. Milestone 5
   takes over the alert behaviour later.

## Additions (made by the user)

- **Hotkey conflicts are visible.** If the hotkey can't be registered (for
  example another app already owns it), log it and show that in the bell menu,
  instead of failing silently. Whether and how the library reports a failed
  registration must be checked in step 4; if it can't be detected reliably,
  say so rather than guess.
- **A draft is visible.** While a draft exists, the bell menu item reads
  **"Quick Capture (draft saved)"**.
- **Diagnostics cleanup in step 5.** Remove the temporary item-text excerpts
  from the `edit` log (`PsstLog.edit` in `Psst/Logging.swift`, and the text
  excerpt in `EditingTextView.logSnapshot`). Remove the matching "temporary
  diagnostics" note from CLAUDE.md's Status section and the TEMPORARY comment in
  `Logging.swift` once done. (The user called this the "release-gate note": no
  note by that exact name exists, so that is the one meant. Keep the
  per-mouseDown log in `FloatingPanel.sendEvent` unless the user says otherwise;
  only the item-text excerpts were asked to go.)

## Design

- **Hotkey:** `KeyboardShortcuts.onKeyDown`. It uses a Carbon hotkey, so no
  Accessibility permission is needed. Pressing it while the box is already open
  just refocuses the field.
- **Capture window:** a new floating panel, separate from the main panel.
  Centred on the screen holding the mouse, over full-screen apps and on every
  Space. Uses the same `NSTextView` editor as inline editing (`InlineTextEditor`):
  Return saves, Option-Return adds a line break, Esc dismisses (keeping a draft
  if there is text). SwiftUI's own text field was unreliable for focus.
- **Priority pick:** a Normal / Alert / Urgent control under the field, in the
  existing priority colours. Resets to Normal on every open. ⌘1, ⌘2, ⌘3 choose a
  priority without leaving the keyboard; Return saves with the current choice.
- **Focus:** the hotkey comes from another app, so Psst must become active to
  take typing. Reuse the machinery confirmed working in inline editing:
  remember the previous app (`ActivationHistory`), restore it after save or
  dismiss only if Psst was inactive when the hotkey was pressed, verify the
  restore, and resign the panel's key status (load-bearing, see CLAUDE.md). Add
  a hotkey entry point to `EditFocus`; do not refactor the code that works.
- **Save:** `store.add` saves to disk before the box closes. If the save fails,
  the box and draft stay, and the existing save-error banner shows.
- **Bell menu:**
  - Add "Quick Capture" showing the shortcut ("Quick Capture (draft saved)"
    while a draft exists), so capture works even if the hotkey conflicts or the
    menu-bar icon is hidden.
  - Show a hotkey-conflict message when registration failed (see Additions).
  - Remove the temporary "Add Test Item" menu (`PsstApp.swift`) and
    `AppDelegate.addTestItem`.
- **Out of scope:** Settings UI, sounds and notifications (milestone 5), any
  text parsing such as `!urgent`.

## Pure logic and tests (PsstCore)

- `CaptureDraft`:
  - Blank or whitespace-only text isn't a capture.
  - Priority defaults to Normal.
  - Text is stored verbatim.
- Draft-clearing rule: clear only when the item was added and no save error is
  set. Using a failing `InMemoryItemStorage`, prove a draft survives a failed
  save, and that dismissing with text keeps it.
- Reopen: a kept draft comes back with its text, and priority resets to Normal.
- "Has a draft" is true only for non-blank text (drives the menu label).
- The existing `ItemStore` tests already cover save-on-add. The window, hotkey
  and focus handoff are UI: verify with logs and the user's hand-test, never
  with synthetic input.

## Logging

New `capture` category in `Psst/Logging.swift`. Record lengths and priority
only, never the text. Log hotkey registration (success or conflict), open,
save, dismiss-with-draft, and focus restore results.

## Order of work

1. `CaptureDraft` and the draft rule, with tests.
2. Capture panel and view, opened from the bell menu item first (no hotkey yet).
3. Focus borrow and restore for capture, reusing `EditFocus`.
4. Hotkey with the ⌃⌥Space default, conflict detection and menu message, and the
   "(draft saved)" menu label.
5. Remove the test-item menu; remove the item-text excerpts and the temporary
   diagnostics notes (see Additions); update CLAUDE.md (status, milestones, test
   count); give the user a hand-test checklist.

## Hand-test checklist (to give the user after step 5)

Drafted when the work is done. It must cover: hotkey from another app; Return
saves and focus returns; each priority via mouse and ⌘1/⌘2/⌘3; Esc with text
keeps a draft and the menu says "(draft saved)"; reopening shows the draft;
blank Return saves nothing; hotkey while the box is open; hotkey with the main
panel's inline edit open; a hotkey conflict shows in the menu; the test-item
menu is gone.
