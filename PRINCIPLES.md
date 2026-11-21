# Principles

These guide design decisions in Psst. When a change conflicts with one of
them, the principle wins unless we've deliberately rewritten it here first.

## 1. Never lose a captured thought

Capturing a thought is the one thing Psst must never get wrong. Every change
is saved to disk immediately, and every write is atomic, so a crash or power
loss can't leave a half-written file. If the data on disk can't be read, we
keep the unreadable file rather than overwrite it. Features that risk
dropping, overwriting, or silently discarding an item need a very good reason.

<!--
Room for more. Candidates to discuss:
- Interrupt on purpose, but never punish.
- Capture must take seconds, with no required fields.
- Local first.
-->
