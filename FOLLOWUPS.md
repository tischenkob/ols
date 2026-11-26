# Follow-ups

Open problems that rols can fix. Each entry names where the issue is and a case that shows it. Remove an entry when its fix lands.

An entry belongs here only when a user hit it or it reproduces on a real project, such as Odin's `core`, mirage or tina. Write down what was run and what went wrong. A case that a review or an implementer found by reading fork code goes to the "Left open after review" list in `FORK.md` as one line, or is dropped. A fix needs a change outside rols, or would break a documented trade-off: it goes to "Known limitations" in `FORK.md`.

Found by the 2026-11-25 sweep with `tools/action_reach.py` and `ols query actions` (see "Rerun on 2026-11-25" in `docs/corpus-validation.md`). `.claude/plans/action-reach-fixes/` holds the fix stages; each `// gap: F<n>` assertion in `tests/rols_action_reach_test.odin` waits for its entry.

- F1, `src/server/rols_action_lint_fix.odin`: a lint quick fix is offered only inside its edit range. "Free with context.temp_allocator" inserts at the `)` of `free(p)`, so the cursor on `free` or on `p` misses it.
- F2, `src/server/rols_action_evaluate.odin`: `evaluate` dereferences the nil operand of the `?` in `[?]T{…}` and `x.?`, and the server segfaults. karl2d `platform_bindings/linux/xkbcommon/xkbcommon.odin`, odin-http `responses.odin:44:23`, ols `tools/odinfmt/tests/multiline_composite_literals/multiline_composite_literals.odin:16`.
- F3, `get_code_actions`: at the end of a line, on or after a trailing `{`, and with Helix's newline selection, the statement and declaration actions of the line are missing. `if a > 0 {` offers nothing after `{`. On karl2d the probe counts 92 lines for "Add doc comment", about 50 for each "Surround with" action and 39 for "Invert if".
- F4, `decl_at_range` in `src/server/rols_action_attr.odin`: "Add @(private)" and "Remove @(private)" miss a cursor in the value after its first character, such as `AUDIO_BACKEND :: AUDIO_BACKEND_NIL` in karl2d.
- F5, `top_decl_at` in `src/server/rols_move_decl.odin`: "Add doc comment", "Move to", procedure tags and seven other declaration actions are offered only on the declaration's name.
- F6, `get_code_actions`: the `#partial` of `#partial switch` misses "populate remaining switch cases".
- F7, `get_code_actions`: with one word selected, cursor actions such as "Lift using" and the attribute actions are missing (446 lines for "Lift using" on Skald).
- A1, `src/server/rols_action_result_handling.odin`: "Add or_return" and "Add or_else" on `return os.seek(f, offset, whence)` in karl2d `file_system_default.odin:38` leave too few return values.
- A2, `src/server/rols_action_generate_proc.odin`: "Generate procedure msgSend" is offered in karl2d `platform_bindings/mac/gamecontroller/gamecontroller.odin:142` although line 12 declares `msgSend :: intrinsics.objc_send`.
- A4, `src/server/rols_action_introduce_param.odin`: "Introduce parameter" is offered with `copy`, `slice` or `Color` selected in karl2d `karl2d.odin:2098`, and on `copy` it breaks every call of the builtin.
- A5, `src/server/rols_action_inline_variable.odin`: "Inline variable" in tina `examples/example_tcp_echo.odin:435` inlines an array literal into `types[:]`, which Odin cannot slice.
- A6, `simplify_array_broadcast` in `src/server/rols_simplify.odin`: `modernize` rewrites `LEFT :: #simd[4]u32{13, 13, 13, 13}` in core `hash/xxhash/xxhash_32.odin:152` into `LEFT: [4]u32 : 13`, which drops `#simd` and breaks `intrinsics.simd_shl` at line 159 (`tools/corpus_smoke.sh`, Odin dev-2026-11).
