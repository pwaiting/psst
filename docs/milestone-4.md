# Milestone 4: quick capture

Status: **built, awaiting the user's hand-test.** Steps 1 to 5 are done, plus the
draft-hardening change below (104 unit tests pass, the app builds). The UI has not been hand-tested; see "Hand-test
checklist" below. Implementation notes are in CLAUDE.md ("Notes on quick
capture").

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
   *Refined after review, see decisions 4 to 6.*
3. **After a capture, the main panel behaves as it does today:** Normal shows
   the panel without taking focus; Alert and Urgent slide it in. Milestone 5
   takes over the alert behaviour later.
4. **A restored draft restores its priority.** Priority resets to Normal only
   when there is no draft (no text, or only whitespace). This replaces the
   earlier "resets to Normal on every open".
5. **A draft is cleared by any successful save of its item, not only by
   Return.** If a save fails, the item stays in memory and the draft keeps a
   link to it (`pendingItemID`). `ItemStore.observeSaves` reports every
   successful save. On each one, and at launch: if the linked item is on disk
   AND the draft text equals that item's title, the draft and link are cleared.
   If the text differs (the user kept typing), the draft is kept and the link
   dropped, so newer words are never lost. At launch, a link to an item that
   is not on disk is dropped (it only lived in a session that ended) and the
   draft stays as the only copy. This prevents a stale draft from creating a
   duplicate after, say, Done on the item succeeded. Once the linked item is
   on disk the link is always dropped, whatever the box holds (different text,
   blank, whitespace), so a later unrelated capture can never overwrite a saved
   item. Rewriting on Return applies only to an item that was never saved.
6. **The draft file is JSON** (`capture-draft.json`: text, priority,
   pendingItemID), written with the same atomic `Data.write(.atomic)` as
   items.json, but without a rolling `.bak`. A legacy plain-text
   `capture-draft.txt` is read as text with Normal priority and removed once a
   JSON draft replaces it. An unreadable draft file is never overwritten or
   deleted: it is renamed aside (`capture-draft.unreadable-<time>.json`, same
   pattern as items.json), logged (path only, no text), and the box starts
   empty. If it can't be renamed, saving is refused rather than overwriting.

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
  existing priority colours. Starts at Normal unless a draft is restored (decision
  4). ⌘1, ⌘2, ⌘3 choose a
  priority without leaving the keyboard; Return saves with the current choice.
- **Focus:** the hotkey comes from another app, so Psst must become active to
  take typing. Reuse the machinery confirmed working in inline editing:
  remember the previous app (`ActivationHistory`), restore it after save or
  dismiss only if Psst was inactive when the hotkey was pressed, verify the
  restore, and resign the panel's key status (load-bearing, see CLAUDE.md). Add
  a hotkey entry point to `EditFocus`; do not refactor the code that works.
- **Save:** `store.add` saves to disk before the box closes. If the save fails,
  the box and draft stay, and the existing save-error banner shows. Pressing
  Return again reuses the already-added item (no duplicate) and retries the
  write.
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
- Reopen: a kept draft comes back with its text and priority, including after a
  relaunch. Priority resets to Normal only when there is no draft.
- Save signal: observers run on every successful save, never on a failed one,
  and again on the retry.
- A failed capture, text cleared, a later successful save, then new text and
  Return: adds a NEW item and leaves the saved one unchanged. A never-saved item
  is still rewritten, not duplicated.
- Draft clearing by later saves: a failed capture followed by any successful
  save (for example Done) clears the draft; changed text keeps the draft and
  drops the link; a still-failing save keeps everything. The same rules at
  launch, including a link to an item that is not on disk.
- Draft file: JSON round trip; legacy plain text migrates (Normal, no link) and
  is retired by the first save; clearing removes it; an unreadable file (bad
  bytes, unknown priority, bad legacy text) is renamed aside with its bytes
  intact, and a save over it, with or without a load first, never destroys it.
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

## Hand-test checklist

Build and run first. Tick each one; report anything that doesn't match.

1. **Hotkey from another app.** In some other app (say a text editor), press
   Ctrl-Option-Space. The box appears centred, the text field has the caret,
   typing works at once.
2. **Return saves and focus returns.** Type a thought, press Return. The box
   closes, the item appears in the main panel, and the keyboard is back in the
   other app (type a character: it lands there).
3. **Priorities by mouse.** Open, click Alert, type, Return: the item is Alert
   (panel slides in if hidden). Repeat for Urgent. Normal shows the panel
   without taking focus. Clicking a priority button must not close the box or
   stop typing.
4. **Priorities by keyboard.** Cmd-1, Cmd-2, Cmd-3 switch Normal / Alert /
   Urgent while the caret stays in the field. With no draft, priority starts at
   Normal: pick Urgent, type nothing, press Esc, reopen: Normal. With a draft,
   the priority comes back with it: pick Urgent, type something, press Esc,
   reopen: your text is there and Urgent is still selected. After a save, the
   next open starts at Normal.
5. **Esc keeps a draft.** Type something, press Esc. The box closes, focus
   returns to the other app, and the bell menu reads "Quick Capture (draft
   saved)".
6. **Reopen shows the draft.** Open again (hotkey or menu): your text is there.
   Return saves it, and afterwards the menu goes back to plain "Quick Capture".
7. **Clicking away keeps the draft too.** Type, then click another app or the
   desktop. The box closes and the menu says "(draft saved)". Focus stays where
   you clicked.
8. **Quit keeps the draft.** Type, Esc, quit Psst from the bell menu, relaunch:
   the menu still says "(draft saved)" and the text is back, with the priority
   you had picked.
9. **Blank Return saves nothing.** Open, press Return with nothing (or only
   spaces) typed: no item is added and the box stays open.
10. **Option-Return** adds a line break instead of saving.
11. **Hotkey while the box is open.** Press Ctrl-Option-Space again: the box
    stays, comes to the front and keeps the caret and your text.
12. **Hotkey during an inline edit.** Start editing an item in the main panel,
    then press the hotkey. The edit is saved, the box opens. After Return or
    Esc, focus stays in Psst (it was already active when you pressed the
    hotkey), not thrown to another app.
13. **From the menu.** Bell > Quick Capture opens the box the same way, and the
    shortcut shows beside the item.
14. **Over a full-screen app and on another Space**, the box appears over it.
15. **Hotkey conflict.** Quit Psst. In another app that registers global
    hotkeys, set it to Ctrl-Option-Space, then launch Psst. The bell menu shows
    a line saying the shortcut is in use and to use the menu item (check the
    log: `capture` category, "hotkey ...: registrationFailed"). Also try with
    macOS's "Select next source in Input menu" (System Settings > Keyboard >
    Keyboard Shortcuts > Input Sources) turned on: the menu should say it's a
    macOS shortcut. A conflict caused by an app that grabs keys differently
    can't be detected, which is why the menu item always exists.
16. **Add Test Item is gone** from the bell menu.
17. **Dark mode.** The box follows the system appearance.
18. **Save failure** (optional, needs a read-only data folder): the banner in
    the box says it couldn't save, the box and text stay, and Return after
    fixing the folder saves exactly one item. Variant: after the failure, fix
    the folder and press Done on that item in the main panel instead: the draft
    clears by itself and the menu goes back to plain "Quick Capture", so a
    later Return can't create a duplicate.

If something misbehaves, the log says what happened:

```sh
/usr/bin/log show --last 10m --predicate 'subsystem == "com.pwaiting.Psst" AND category == "capture"'
```
