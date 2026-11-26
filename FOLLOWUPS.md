# Follow-ups

Open problems that rols can fix. Each entry names where the issue is and a case that shows it. Remove an entry when its fix lands.

An entry belongs here only when a user hit it or it reproduces on a real project, such as Odin's `core`, mirage or tina. Write down what was run and what went wrong. A case that a review or an implementer found by reading fork code goes to the "Left open after review" list in `FORK.md` as one line, or is dropped. A fix needs a change outside rols, or would break a documented trade-off: it goes to "Known limitations" in `FORK.md`.

Found by the 2026-11-26 rerun of `tools/action_reach.py --apply-check` (see "Rerun on 2026-11-25" in `docs/corpus-validation.md`).

- A7, `src/server/rols_action_inline_variable.odin`: "Inline variable" on the `@(static, rodata)` local `hex_digits := [16]u8{…}` in tina `src/logging_helpers.odin:43` copies the literal into `hex_digits[…]`, and `odin check` reports "Cannot index a constant … with a variable index". Inlining a `@(static)` local also drops its single storage.
