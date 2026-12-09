# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

`rols`: a fork of the Odin language server [DanielGavin/ols](https://github.com/DanielGavin/ols). Branch `master`, remote `upstream`. Sync with the `rebase` skill in `.claude/skills/rebase`, never a bare `git rebase upstream/master`. Keep it drop-in compatible with OLS: clients that must keep working are Zed, Helix and the Claude Code LSP plugin.

Fork rules:
- Fork-only `.odin` files carry the `rols_` prefix.
- Touch upstream files only at hook points, and start every fork region with a `// rols: …` comment line, one per region, never trailing.
- Every new config key, LSP request, script and README section goes into `FORK.md` in the same commit.
- One `enable_*` config key per feature, default true, documented in README.md.
- Tests use the OLS harness in `src/testing`, never a separate runner.

## Commands

Needs `odin` on PATH (repo tracks Odin master).

```bash
./build.sh                      # build ./ols (release)
./build.sh debug                # build with -debug
./build.sh test                 # all tests in tests/
./build.sh single_test NAME     # one test; NAME is the proc name, package prefix optional, comma-separated for several
./odinfmt.sh                    # build ./odinfmt
./odinlint.sh                   # build ./odinlint
./odinlint check [DIR...]       # odin check errors plus lints; odinlint lint FILE|DIR... and odinlint fix [PATH...] too
tools/odinfmt/tests.sh          # formatter snapshot tests (separate suite)
./install.sh                    # install ~/.local/bin/ols (wrapper sets OLS_BUILTIN_FOLDER, execs ols-bin), ~/.local/bin/odinfmt and ~/.local/bin/odinlint
```

Smoke scripts after a build: `tools/cli_smoke.sh` (every `ols query` subcommand), `OLS=./ols tools/invert_if_smoke.sh` (invert-if round trips through `odin check`), `python3 tools/save_imports_smoke.py` (organize-imports on save over real stdio), `ODINLINT=./odinlint tools/odinlint_smoke.sh` (every `odinlint` command and exit code).

The binary needs the `builtin/` folder next to it or `OLS_BUILTIN_FOLDER` set. Tests use `tests/builtin/`.

Format Odin code with `odinfmt` (config in `odinfmt.json`: tabs, width 120).

## Architecture

Entry `src/main.odin`: `ols version`, `ols query …` (runs `src/cli/rols_cli.odin`), otherwise stdio LSP. `src/session` is an empty stub.

Threads (`src/server/requests.odin`): a reader thread parses JSON-RPC frames into a queue; the main thread runs every handler serially from `call_map`; a checker thread runs `odin check` subprocesses (`check.odin`). The indexer and build cache are thread-local to the main thread. After each request the index cache is cleared and `context.temp_allocator` is freed, so anything that outlives a request must not live in temp memory.

Data flow for a request:
1. `documents.odin`: `Document` holds text, the parsed `ast.File` and a per-document arena. Any change reparses the whole file (no incremental parsing), then runs parser diagnostics and lints. Unused-import checks run on open and save, and on change only with `enable_unused_imports_on_change`.
2. `position_context.odin`: `get_document_position_context` walks the AST to the cursor and records every enclosing node that matters. The `hint` argument changes what counts as "at" the cursor.
3. `analysis.odin`: `AstContext` is the resolution environment (locals, globals, imports, current package). `resolve_type_expression` turns an expression into a `Symbol`, looking up locals, then globals, then the indexer. Poly params are solved in `generics.odin`.
4. `file_resolve.odin`: `resolve_entire_file` resolves every node of an open document once into a map keyed by node pointer, cached on the document. Semantic tokens, inlay hints, lints and references read that map instead of resolving per node.

Indexing (`build.odin`, `indexer.odin`, `collector.odin`, `symbol.odin`): a `Symbol` is a name, range, package and a `SymbolValue` union holding unresolved AST. Only `builtin` and `runtime` are indexed at startup; other packages index lazily when first referenced. `index_file` reindexes one file on save.

Diagnostics (`diagnostics.odin`): one global map per producer type (syntax, lint, unused, check). `publishDiagnostics` sends the union per URI, so a slow `odin check` never wipes fast results. Shadowing warnings come from `-vet-shadowing` passed to the checker; other lints are in-server tables in `rols_lint.odin`, `rols_lint_naming.odin`, `rols_lint_unused.odin`, each gated by its own `enable_lint_*` flag.

Config: `common.Config` (`src/common/config.odin`) holds plain values. `OlsConfig` in `src/server/types.odin` mirrors it with `Maybe(bool)` so unset is distinguishable. `apply_default_config` in `requests.odin` sets defaults, then `<exe_dir>/ols.json`, `initializationOptions` and `<workspace>/ols.json` merge in that order, last wins.

Formatter: `src/odin/printer` builds a Wadler-style document tree; `src/odin/format` wraps it. The server's `textDocument/formatting` and `tools/odinfmt` both call it. Snapshot tests in `tools/odinfmt/tests` are its test suite.

## Adding a feature

Config flag, all seven files: bool in `src/common/config.odin`, `Maybe(bool)` in `src/server/types.odin`, default plus merge line in `src/server/requests.odin`, entry in `misc/ols.schema.json`, option in README.md, key in the `FORK.md` list, early return in the feature file. See the `enable_code_action_move_decl` commit for the shape.

Code action: a new `src/server/rols_action_<name>.odin` with `#+private file`, one `@(private = "package") add_<name>_action :: proc(ctx: ^ActionContext)` that returns early on its flag, then appended to `action_procs` in `action.odin`. `ActionContext` and the shared edit helpers (`range_of`, `node_text`, `reindent`, `fresh_name`, `append_replace_range`, …) live in `src/server/rols_edit.odin`. Cross-file refactorings that the CLI also calls keep their engine in a plain file (`rols_change_signature.odin`, `rols_move_decl.odin`) and a thin `rols_action_*.odin` wrapper.

Test: `tests/rols_<feature>_test.odin` using `src/testing`. A `Source` has `main` with a `{*}` cursor or `{[ … ]}` selection, optional extra `files` and `packages`, and `config` to enable the flag. Assert with the matching `expect_*` proc (`expect_action_applied`, `expect_hover`, `expect_lint_diagnostics`, …). To assert where an action is offered, mark the span with `{<` … `>}` and call `expect_action_reach`, which tries every cursor in it. `./build.sh test -define:ROLS_REACH_SWEEP=true` also probes the whole token under the cursor of every action test and prints each miss as a `REACH` line. Over real files, `python3 tools/action_reach.py DIR` probes cursors, word selections and line ends. Multi-package tests set `collections = {"core" = "test"}` and inline a `BUILTINS` string because the harness has no runtime package.

CLI: `src/cli/rols_cli.odin` builds the workspace in-process and calls the same `server.get_*` procs as the LSP handlers. Refactor commands pass their `WorkspaceEdit` to `run_edit` in `src/cli/rols_apply.odin`, which prints a diff on a dry run and, with `--apply`, checks, writes, re-checks and rolls back on new errors. README "Command line queries" holds the contract and exit codes. `odinlint` (`tools/odinlint/main.odin`) calls `odinlint_main` in `src/cli/rols_odinlint.odin`, which runs `check` and `lint` through `collect_check` and `collect_lint` in `rols_cli.odin` and `fix` through `modernize` in `rols_modernize.odin`; README "odinlint" holds its contract and exit codes.
