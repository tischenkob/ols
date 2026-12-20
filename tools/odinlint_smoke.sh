#!/usr/bin/env bash
# Smoke test for odinlint: runs every command and flag against temp packages. ODINLINT names the binary;
# without it the script builds ./odinlint.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${ODINLINT:-}" ]]; then
	./odinlint.sh >/dev/null
	ODINLINT=./odinlint
fi
ODINLINT="$(cd "$(dirname "$ODINLINT")" && pwd)/$(basename "$ODINLINT")"
export OLS_BUILTIN_FOLDER="$PWD/builtin"

dir="$(mktemp -d)"
trap 'rm -rf "$dir" "$dir.bare"' EXIT
echo '{}' > "$dir/ols.json"
mkdir "$dir/lint" "$dir/clean" "$dir/bad" "$dir/ignore" "$dir/mod" "$dir/none"
cat > "$dir/lint/a.odin" <<'ODIN'
package lint

main :: proc() {
	BadName()
}

BadName :: proc() {
	x := 1
	x = x
	m: map[int]map[string][dynamic]int
	for v in m[1]["k"] {
		_ = v
	}
}
ODIN
cat > "$dir/clean/c.odin" <<'ODIN'
package clean

main :: proc() {
	_ = add(1, 2)
}

add :: proc(a, b: int) -> int {
	return a + b
}
ODIN
cat > "$dir/bad/bad.odin" <<'ODIN'
package bad

x: int = "not an int"

main :: proc() {
	y := 1
	y = y
}
ODIN
cat > "$dir/ignore/i.odin" <<'ODIN'
package ignore

main :: proc() {
	a := 1
	a = a // ols:ignore self-assignment the smoke test keeps it
	// ols:ignore self-assignment
	a = a
	b := 2 // ols:ignore self-assignment
	b = b
}
ODIN
cat > "$dir/mod/m.odin" <<'ODIN'
package mod

import "core:fmt"

has :: proc(s: []int, x: int) -> bool {
	for e in s {
		if e == x {
			return true
		}
	}
	return false
}

main :: proc() {
	xs := []int{1, 2}
	for i := 0; i < len(xs); i += 1 {
		fmt.println(xs[i], has(xs, 1))
	}
}
ODIN
cp "$dir/mod/m.odin" "$dir/mod.orig"
# A comma in the directory name tests the escaping of the file property of the GitHub output.
mkdir "$dir/c,i"
cat > "$dir/c,i/ci.odin" <<'ODIN'
package ci

import "core:fmt"

main :: proc() {
	y := 1
	y = y
	fmt.printf("%d, %d\n", 1)
	fmt.printn("a")
}
ODIN

# The command must exit with want, and its stdout and stderr together must match pattern.
expect() {
	local want="$1" name="$2" pattern="$3" out got=0
	shift 3
	out="$("$@" 2>&1)" || got=$?
	if [[ $got -ne $want ]] || ! grep -q -- "$pattern" <<<"$out"; then
		echo "FAIL $name: exit $got, expected $want and $pattern in:" >&2
		echo "$out" >&2
		exit 1
	fi
	echo "ok $name"
}

# The command must exit with want, and its output must not match pattern.
expect_not() {
	local want="$1" name="$2" pattern="$3" out got=0
	shift 3
	out="$("$@" 2>&1)" || got=$?
	if [[ $got -ne $want ]] || grep -q -- "$pattern" <<<"$out"; then
		echo "FAIL $name: exit $got, expected $want and no $pattern in:" >&2
		echo "$out" >&2
		exit 1
	fi
	echo "ok $name"
}

# The command must exit with want, and its stdout must parse as JSON.
expect_json() {
	local want="$1" name="$2" got=0
	shift 2
	"$@" > "$dir/out.json" || got=$?
	if [[ $got -ne $want ]] || ! python3 -c 'import json,sys; json.load(sys.stdin)' < "$dir/out.json"; then
		echo "FAIL $name: exit $got, expected $want and JSON in:" >&2
		cat "$dir/out.json" >&2
		exit 1
	fi
	echo "ok $name"
}

expect 0 version "^odinlint version " "$ODINLINT" version
expect 0 help "^usage: odinlint" "$ODINLINT" --help
expect 0 help-short "^usage: odinlint" "$ODINLINT" lint -h
expect 2 no-command "^usage: odinlint" "$ODINLINT"
expect 2 unknown-command "^usage: odinlint" "$ODINLINT" frobnicate
expect 2 unknown-flag "^usage: odinlint" "$ODINLINT" lint "$dir/lint" --frobnicate
expect 2 missing-value "^usage: odinlint" "$ODINLINT" lint "$dir/lint" --select
expect 2 lint-without-path "^usage: odinlint" "$ODINLINT" lint
expect 2 unknown-format "^usage: odinlint" "$ODINLINT" lint "$dir/lint" --format xml
expect 2 fix-flag-on-lint "^usage: odinlint" "$ODINLINT" lint "$dir/lint" --diff

expect 0 list-rules "^range-map-lookup  *loops  *warning  *-  *A .for. loop" "$ODINLINT" --list-rules
expect 0 list-rules-fixable "^allocator-mismatch  *allocator  *warning  *fixable " "$ODINLINT" --list-rules
expect_json 0 list-rules-json "$ODINLINT" --list-rules --format json
expect 0 explain "^config:   enable_lint_loops in ols.json" "$ODINLINT" --explain range-map-lookup
expect 0 explain-example "for x in table" "$ODINLINT" --explain range-map-lookup
expect 2 explain-unknown "^error: unknown rule nope$" "$ODINLINT" --explain nope

expect 1 lint "a.odin:9:2: warning: .*\[self-assignment\]" "$ODINLINT" lint "$dir/lint"
expect 1 lint-naming "a.odin:7:1: .*\[naming\]" "$ODINLINT" lint "$dir/lint"
expect 1 lint-file "\[range-map-lookup\]" "$ODINLINT" lint "$dir/lint/a.odin"
expect_json 1 lint-json "$ODINLINT" lint "$dir/lint" --format json
expect 0 lint-clean "^$" "$ODINLINT" lint "$dir/clean"
expect 2 lint-no-package "^error: no package in .*none$" "$ODINLINT" lint "$dir/none"
expect 2 unknown-rule "^error: unknown rule bogus$" "$ODINLINT" lint "$dir/lint" --ignore naming,bogus

expect 1 select "\[self-assignment\]" "$ODINLINT" lint "$dir/lint" --select self-assignment
expect_not 1 select-drops-others "\[naming\]\|\[range-map-lookup\]" "$ODINLINT" lint "$dir/lint" --select self-assignment
expect_not 1 select-family "\[naming\]\|\[self-assignment\]" "$ODINLINT" lint "$dir/lint" --select loops
expect 1 select-family-keeps "\[range-map-lookup\]" "$ODINLINT" lint "$dir/lint" --select loops
expect_not 1 ignore "\[naming\]" "$ODINLINT" lint "$dir/lint" --ignore naming
expect_not 0 ignore-all "." "$ODINLINT" lint "$dir/lint" --ignore all
expect 0 exit-zero "\[self-assignment\]" "$ODINLINT" lint "$dir/lint" --exit-zero
expect 1 exit-zero-error "a.odin:9:2: error: .*\[self-assignment\]" "$ODINLINT" lint "$dir/lint" --exit-zero --error self-assignment
expect 1 error-without-exit-zero "a.odin:9:2: error: " "$ODINLINT" lint "$dir/lint" --error self-assignment
expect 0 exit-zero-error-filtered "\[naming\]" "$ODINLINT" lint "$dir/lint" --exit-zero --error self-assignment --ignore self-assignment

expect 1 ols-ignore "i.odin:9:2: .*\[self-assignment\]" "$ODINLINT" lint "$dir/ignore"
expect_not 1 ols-ignore-silences "i.odin:[57]:" "$ODINLINT" lint "$dir/ignore"
expect 0 ols-ignore-unused "i.odin:8:23: hint: .*\[unused-suppression\]" "$ODINLINT" lint "$dir/ignore" --select unused-suppression --exit-zero
expect_not 0 ols-ignore-unused-keeps-real-suppressions "i.odin:[579]:" "$ODINLINT" lint "$dir/ignore" --select unused-suppression --ignore self-assignment --exit-zero

expect 1 check "bad.odin:3:10: error:" "$ODINLINT" check "$dir/bad"
expect 1 check-lints "bad.odin:7:2: .*\[self-assignment\]" "$ODINLINT" check "$dir/bad"
# Compiler diagnostics have no lint code, so --select and --ignore keep them.
expect 1 check-select-keeps-compiler "bad.odin:3:10: error:" "$ODINLINT" check "$dir/bad" --select naming
expect_not 1 check-ignore-drops-lint "\[self-assignment\]" "$ODINLINT" check "$dir/bad" --ignore all
expect 1 check-exit-zero-compiler-error "bad.odin:3:10: error:" "$ODINLINT" check "$dir/bad" --exit-zero --ignore all
expect_json 1 check-json "$ODINLINT" check "$dir/bad" --format json
expect 0 check-clean "^$" "$ODINLINT" check "$dir/clean"
expect 0 check-cwd "^$" sh -c "cd \"$dir/clean\" && \"$ODINLINT\" check"
expect 2 check-no-package "^error: no package in .*none$" "$ODINLINT" check "$dir/none"
# odin is not on this PATH, so check cannot run.
expect 2 check-without-odin "^error: \`odin check\` could not start" env PATH=/nonexistent "$ODINLINT" check "$dir/clean"
# An imported package outside the root reports its errors but not its warnings.
mkdir -p "$dir/scope/proj" "$dir/scope/dep"
echo '{}' > "$dir/scope/proj/ols.json"
printf 'package proj\n\nimport "../dep"\n\nmain :: proc() {\n\t_ = dep.f()\n}\n' > "$dir/scope/proj/p.odin"
printf 'package dep\n\nf :: proc() -> int {\n\tx := 1\n\tif true {\n\t\tx := 2\n\t\t_ = x\n\t}\n\treturn x\n}\n' > "$dir/scope/dep/d.odin"
expect_not 0 check-outside-root-drops-warnings "dep/d.odin" "$ODINLINT" check "$dir/scope/proj"
printf 'package dep\n\nf :: proc() -> int {\n\treturn "s"\n}\n' > "$dir/scope/dep/d.odin"
expect 1 check-outside-root-keeps-errors "dep/d.odin:4:9: error:" "$ODINLINT" check "$dir/scope/proj"
rm -rf "$dir/scope"

# SARIF: one warning, one --error-promoted lint and compiler errors, whose rule ids the driver lists, at relative paths.
got=0
"$ODINLINT" check "$dir/c,i" --format sarif --error self-assignment > "$dir/out.sarif" || got=$?
python3 - "$dir/out.sarif" <<'PY' && [[ $got -eq 1 ]] || { echo "FAIL sarif: exit $got" >&2; cat "$dir/out.sarif" >&2; exit 1; }
import json, sys
d = json.load(open(sys.argv[1]))
assert d["version"] == "2.1.0" and d["$schema"].endswith("sarif-2.1.0.json")
run = d["runs"][0]
driver = run["tool"]["driver"]
assert driver["name"] == "odinlint" and driver["version"] and driver["informationUri"]
ids = {rule["id"] for rule in driver["rules"]}
for rule in driver["rules"]:
    assert rule["shortDescription"]["text"] and rule["fullDescription"]["text"] and rule["help"]["text"]
    assert rule["defaultConfiguration"]["level"] in ("error", "warning", "note") and rule["properties"]["family"]
root = run["originalUriBaseIds"]["SRCROOT"]["uri"]
assert root.startswith("file:///") and root.endswith("/")
found = set()
for result in run["results"]:
    assert result["ruleId"] in ids and result["message"]["text"]
    location = result["locations"][0]["physicalLocation"]
    assert location["artifactLocation"] == {"uri": "c,i/ci.odin", "uriBaseId": "SRCROOT"}
    region = location["region"]
    assert all(region[k] >= 1 for k in ("startLine", "startColumn", "endLine", "endColumn"))
    found.add((result["ruleId"], result["level"], region["startLine"], region["startColumn"]))
assert {("self-assignment", "error", 7, 2), ("printf-arity", "warning", 8, 13), ("odin-check", "error", 9, 2)} <= found, found
PY
echo "ok sarif"
# lint frees temp memory after each package, so the root must outlive several of them.
"$ODINLINT" lint "$dir/lint" "$dir/clean" "$dir/ignore" --format sarif > "$dir/out.sarif" || true
python3 - "$dir/out.sarif" "$dir" <<'PY' || { echo "FAIL sarif-root" >&2; cat "$dir/out.sarif" >&2; exit 1; }
import json, os, sys
run = json.load(open(sys.argv[1]))["runs"][0]
assert run["originalUriBaseIds"]["SRCROOT"]["uri"] == "file://" + os.path.realpath(sys.argv[2]) + "/"
uris = {r["locations"][0]["physicalLocation"]["artifactLocation"]["uri"] for r in run["results"]}
assert uris == {"lint/a.odin", "ignore/i.odin"}, uris
PY
echo "ok sarif-root"
expect_json 1 lint-sarif "$ODINLINT" lint "$dir/lint" --format sarif
expect 1 github-warning "^::warning file=c%2Ci/ci.odin,line=8,col=13,endLine=8,endColumn=23,title=printf-arity::format needs 2 arguments, call has 1$" "$ODINLINT" check "$dir/c,i" --format github --error self-assignment
expect 1 github-error "^::error file=c%2Ci/ci.odin,line=7,col=2,endLine=7,endColumn=7,title=self-assignment::y is assigned to itself$" "$ODINLINT" check "$dir/c,i" --format github --error self-assignment
expect 1 github-newline "^::error file=c%2Ci/ci.odin,line=9,.*title=odin-check::'printn' is not declared by 'fmt'%0A	Suggestion" "$ODINLINT" check "$dir/c,i" --format github
# The escaped newline keeps every annotation on one line.
expect_not 1 github-one-line-each "^[^:]" "$ODINLINT" check "$dir/c,i" --format github
expect 2 list-rules-sarif "^usage: odinlint" "$ODINLINT" --list-rules --format sarif
expect 2 explain-github "^usage: odinlint" "$ODINLINT" --explain range-map-lookup --format github
expect 2 fix-sarif "^usage: odinlint" "$ODINLINT" fix "$dir/mod" --format sarif

expect 0 fix-list "^use-stdlib/contains	idiom	default" "$ODINLINT" fix --list
expect 0 fix-dry-run "m.odin:6:2: \[use-stdlib/contains\] Replace with slice.contains" "$ODINLINT" fix "$dir/mod" --dry-run
expect 0 fix-diff "^+++ b/mod/m.odin" "$ODINLINT" fix "$dir/mod" --diff
expect 2 fix-unknown-rule "no-such-rule" "$ODINLINT" fix "$dir/mod" --rule no-such-rule
expect 2 fix-diff-and-dry-run "^usage: odinlint" "$ODINLINT" fix "$dir/mod" --diff --dry-run
expect 2 fix-selection-flag "^usage: odinlint" "$ODINLINT" fix "$dir/mod" --select naming
grep -q "for e in s" "$dir/mod/m.odin" || { echo "FAIL fix-preview-wrote"; exit 1; }
expect 0 fix "^modernize: .* written" "$ODINLINT" fix "$dir/mod"
grep -q "return slice.contains(s, x)" "$dir/mod/m.odin" && grep -q '^import "core:slice"' "$dir/mod/m.odin" ||
	{ echo "FAIL fix-applied"; cat "$dir/mod/m.odin"; exit 1; }
echo "ok fix-applied"
expect 3 fix-nothing-left "" "$ODINLINT" fix "$dir/mod"

# The check, lint and modernize scenarios that cli_smoke.sh ran through ols query, in a workspace of their own.
q="$dir/q"
mkdir "$q"
echo '{}' > "$q/ols.json"
if command -v git >/dev/null; then git -C "$q" init -q; fi
mkdir "$q/bad"
printf 'package bad\n\nx: int = "not an int"\n' > "$q/bad/bad.odin"
expect 1 q-check "not an int\|Cannot assign\|cannot" "$ODINLINT" check "$q/bad"
expect 1 q-check-text 'bad.odin:3:10: error:' "$ODINLINT" check "$q/bad"
expect 1 q-check-json '"diagnostic"' "$ODINLINT" check "$q/bad" --format json
mkdir "$q/lint"
cat > "$q/lint/a.odin" <<'ODIN'
package lint

import "core:os"

@(private)
never_called :: proc() {}

BadName :: proc() -> bool {
	x := 1
	x = x
	arr: [2]int = {1, 1}
	_ = arr
	m: map[int]map[string][dynamic]int
	for v in m[1]["k"] {
		_ = v
	}
	return x > 0
}

main :: proc() {
	BadName()
}
ODIN
printf 'package lint\n\nhelper :: proc() {}\n' > "$q/lint/b.odin"
for code in unused-declaration self-assignment naming Unused array-broadcast range-map-lookup; do
	expect 1 "q-lint-$code" "\[$code\]" "$ODINLINT" lint "$q/lint"
done
# The compiler rejects this call too, so it stays out of the lint package that check must pass.
mkdir "$q/lintres"
printf 'package lintres\n\n@(require_results)\nf :: proc() -> bool { return true }\n\ng :: proc() {\n\tf()\n}\n' > "$q/lintres/a.odin"
expect 1 q-lint-ignored-result "\[ignored-result\]" "$ODINLINT" lint "$q/lintres"
expect 1 q-lint-file self-assignment "$ODINLINT" lint "$q/lint/a.odin"
# --exit-zero --error C exits 1 when C is reported, and 0 when it is not.
expect 1 q-lint-error-code "\[range-map-lookup\]" "$ODINLINT" lint "$q/lint" --exit-zero --error range-map-lookup
expect 0 q-lint-error-code-clean "\[range-map-lookup\]" "$ODINLINT" lint "$q/lint" --exit-zero --error printf-arity
# Several paths: each is linted, in the order given, a shared file once, and --error covers all of them.
mkdir "$q/lint2" && printf 'package lint2\n\nlower_const :: 1\n' > "$q/lint2/c.odin"
out="$("$ODINLINT" lint "$q/lint2" "$q/lint" "$q/lint/a.odin" || true)"
[[ "$(head -1 <<<"$out")" == *lint2/c.odin* ]] || { echo "FAIL q-lint-multi-order:"; echo "$out"; exit 1; }
[[ "$(grep -c '\[self-assignment\]' <<<"$out")" -eq 1 ]] || { echo "FAIL q-lint-multi-dedupe:"; echo "$out"; exit 1; }
echo "ok q-lint-multi"
expect 1 q-lint-multi-error-code "\[range-map-lookup\]" "$ODINLINT" lint "$q/lint2" "$q/lint" --exit-zero --error range-map-lookup
expect 1 q-lint-multi-json 'lint2/c.odin"' "$ODINLINT" lint "$q/lint" "$q/lint2" --format json
# A directory covers the packages below it, like fix; one without a package is an error.
mkdir -p "$q/lintdeep/sub" "$q/lintnone/empty"
printf 'package sub\n\nlower_sub :: 1\n' > "$q/lintdeep/sub/s.odin"
expect 1 q-lint-recursive "lintdeep/sub/s.odin:3:1: .*\[naming\]" "$ODINLINT" lint "$q/lintdeep"
# The walk skips what check skips: hidden directories such as .claude/worktrees copies.
mkdir -p "$q/lintdeep/.hidden/copy"
printf 'package copy\n\nlower_copy :: 1\n' > "$q/lintdeep/.hidden/copy/c.odin"
expect_not 1 q-lint-skips-hidden "lower_copy" "$ODINLINT" lint "$q/lintdeep"
# check DIR DIR reports each lint once.
out="$("$ODINLINT" check "$q/lint" "$q/lint" || true)"
[[ "$(grep -c '\[self-assignment\]' <<<"$out")" -eq 1 ]] || { echo "FAIL q-check-twice-once: $out"; exit 1; }
echo "ok q-check-twice-once"
expect 2 q-lint-no-package "^error: no package in .*lintnone$" "$ODINLINT" lint "$q/lintnone"
# lint and check filter the files of a kept directory too; a file named on the command line is linted.
if command -v git >/dev/null; then
	mkdir -p "$q/lintgi/sub"
	printf 'package sub\n\nlower_kept :: 1\n' > "$q/lintgi/sub/kept.odin"
	printf 'package sub\n\nlower_ignored :: 1\n' > "$q/lintgi/sub/ignored.odin"
	echo 'lintgi/sub/ignored.odin' >> "$q/.gitignore"
	out="$("$ODINLINT" lint "$q/lintgi" || true)"
	[[ "$out" == *lower_kept* && "$out" != *lower_ignored* ]] || { echo "FAIL q-lint-gitignored-file: $out"; exit 1; }
	echo "ok q-lint-gitignored-file"
	out="$("$ODINLINT" check "$q/lintgi/sub" || true)"
	[[ "$out" == *lower_kept* && "$out" != *lower_ignored* ]] || { echo "FAIL q-check-gitignored-file: $out"; exit 1; }
	echo "ok q-check-gitignored-file"
	expect 1 q-lint-named-gitignored-file "lower_ignored" "$ODINLINT" lint "$q/lintgi/sub/ignored.odin"
	sed -i.bak '/lintgi/d' "$q/.gitignore" && rm -f "$q/.gitignore.bak"
	rm -rf "$q/lintgi"
fi
# lint notes a file that does not parse on stderr, still reports its lints, as the server does, and keeps its exit code.
mkdir "$q/lintbroken"
printf 'package lintbroken\n\nlower_ok :: 1\n' > "$q/lintbroken/ok.odin"
printf 'package lintbroken\n\nlower_broken :: 1\n\nf :: proc( {\n' > "$q/lintbroken/broken.odin"
expect 1 q-lint-unparsed-note "broken.odin: the file does not parse, its lints may be incomplete$" "$ODINLINT" lint "$q/lintbroken"
expect 1 q-lint-unparsed-lints "broken.odin:3:1: .*lower_broken \\[naming\\]" "$ODINLINT" lint "$q/lintbroken"
expect 0 q-lint-unparsed-exit "lower_broken" "$ODINLINT" lint "$q/lintbroken" --exit-zero
expect 1 q-lint-unparsed-error-code "lower_broken" "$ODINLINT" lint "$q/lintbroken/broken.odin" --exit-zero --error naming
rm -rf "$q/lintbroken"
# The indexer's log lines, such as a file of an imported package that does not parse, stay off stderr.
mkdir -p "$q/logq/z" "$q/logq/use"
printf 'x := 1\n' > "$q/logq/z/bad.odin"
printf 'package use\n\nimport "../z"\n\nmain :: proc() {\n\t_ = z.x\n}\n' > "$q/logq/use/u.odin"
err="$("$ODINLINT" lint "$q/logq/use" 2>&1 >/dev/null || true)"
if grep -q '\[ERROR\]' <<<"$err"; then echo "FAIL q-no-index-log: $err"; exit 1; fi
echo "ok q-no-index-log"
expect 1 q-check-multi "\[naming\]" "$ODINLINT" check "$q/lint" "$q/lint2"
expect 1 q-check-lints "\[self-assignment\]" "$ODINLINT" check "$q/lint"

mdir="$q/mod"
mkdir "$mdir"
echo '{}' > "$mdir/ols.json"
cp "$dir/mod.orig" "$mdir/m.odin"
if command -v git >/dev/null; then
	git -C "$mdir" init -q
	echo 'gen/' > "$mdir/.gitignore"
	mkdir "$mdir/gen"
	sed 's/^package mod/package gen/; /^main ::/,$d' "$mdir/m.odin" > "$mdir/gen/gen.odin"
fi
# A hidden directory, such as a snapshot fixture folder, is skipped as lint skips it.
mkdir "$mdir/.snap"
sed 's/^package mod/package snap/; /^main ::/,$d' "$mdir/m.odin" > "$mdir/.snap/snap.odin"
rc=0
"$ODINLINT" fix "$mdir" --dry-run > "$dir/modernize.out" || rc=$?
[[ $rc == 0 ]] || { echo "FAIL q-fix-dry-run: exit $rc"; exit 1; }
grep -q "m.odin:6:2: \[use-stdlib/contains\] Replace with slice.contains" "$dir/modernize.out" || { echo "FAIL q-fix-dry-run:"; cat "$dir/modernize.out"; exit 1; }
echo "ok q-fix-dry-run"
expect 0 q-fix-diff "^+++ b/m.odin" "$ODINLINT" fix "$mdir" --diff
# The summary counts the fixes the list prints, not the one whole-file edit per file.
fixes=$(grep -c "^/.*: \[" "$dir/modernize.out")
[[ $fixes -gt 1 ]] || { echo "FAIL q-fix-diff-count: $fixes fixes"; exit 1; }
expect 0 q-fix-diff-count "^modernize: $fixes edits in 1 file$" "$ODINLINT" fix "$mdir" --diff
expect 0 q-fix-apply "^modernize: .* written" "$ODINLINT" --root "$mdir" fix
grep -q "return slice.contains(s, x)" "$mdir/m.odin" && grep -q '^import "core:slice"' "$mdir/m.odin" && grep -q "for i in 0 ..< len(xs)" "$mdir/m.odin" || { echo "FAIL q-fix-apply"; exit 1; }
odin check "$mdir" -no-entry-point
echo "ok q-fix-apply check"
if [[ -d "$mdir/gen" ]]; then
	grep -q "for e in s" "$mdir/gen/gen.odin" && ! grep -q "gen.odin" "$dir/modernize.out" || { echo "FAIL q-fix touched a gitignored file"; exit 1; }
	echo "ok q-fix-gitignored"
fi
grep -q "for e in s" "$mdir/.snap/snap.odin" && ! grep -q "snap.odin" "$dir/modernize.out" || { echo "FAIL q-fix touched a hidden directory"; exit 1; }
echo "ok q-fix-hidden"
expect 3 q-fix-clean "" "$ODINLINT" --root "$mdir" fix --dry-run
mkdir "$q/mig"
cat > "$q/mig/m.odin" <<'ODIN'
package mig

import "core:runtime"

main :: proc() {
	_ = runtime.Allocator{}
	#partial switch info in type_info_of(int).variant {
	case runtime.Type_Info_Integer:
		_ = info.signed
	}
}
ODIN
expect 0 q-fix-migration "^modernize: .* written" "$ODINLINT" --root "$q/mig" fix --rule migration
grep -q '^import "base:runtime"' "$q/mig/m.odin" || { echo "FAIL q-fix-migration"; cat "$q/mig/m.odin"; exit 1; }
grep -q 'case ^runtime.Type_Info_Integer:' "$q/mig/m.odin" || { echo "FAIL q-fix-type-info"; cat "$q/mig/m.odin"; exit 1; }
odin check "$q/mig"
echo "ok q-fix-migration check"
mkdir "$q/rec"
cat > "$q/rec/ols.json" <<'JSON'
{"modernize_recipes": [
	{"name": "is-empty", "match": "len($s) == 0", "replace": "slice.is_empty($s)", "imports": ["core:slice"], "where": [{"var": "s", "kind": "slice"}]},
	{"name": "broken", "match": "f($x)", "replace": "g($y)"}
]}
JSON
cat > "$q/rec/m.odin" <<'ODIN'
package rec

import "core:fmt"

main :: proc() {
	xs := []int{1}
	d: [dynamic]int
	fmt.println(len(xs) == 0, len(d) == 0)
}
ODIN
expect 0 q-fix-recipe-list "^recipe/is-empty	recipe	default" "$ODINLINT" --root "$q/rec" fix --list
"$ODINLINT" --root "$q/rec" fix --rule recipe > "$dir/recipe.out" 2> "$dir/recipe.err" || { echo "FAIL q-fix-recipe"; cat "$dir/recipe.out" "$dir/recipe.err"; exit 1; }
grep -q "recipe broken: replace uses \$y, which match does not bind; skipped" "$dir/recipe.err" || { echo "FAIL q-fix-recipe error:"; cat "$dir/recipe.err"; exit 1; }
grep -q "fmt.println(slice.is_empty(xs), len(d) == 0)" "$q/rec/m.odin" && grep -q '^import "core:slice"' "$q/rec/m.odin" || { echo "FAIL q-fix-recipe"; cat "$q/rec/m.odin"; exit 1; }
odin check "$q/rec"
echo "ok q-fix-recipe check"
# --help with any command prints the usage on stdout and exits 0, instead of reading --help as a path.
expect 0 q-fix-help "^usage: odinlint" "$ODINLINT" fix --help

# The checker command line. A repeated flag in checker_args no longer blanks the diagnostics, and a check
# that cannot run exits 2.
mkdir "$q/dupe"
printf 'package dupe\n\nf :: proc() {\n\tx: int = "s"\n\t_ = x\n}\n' > "$q/dupe/d.odin"
echo '{"checker_args": "-no-entry-point"}' > "$q/ols.json"
expect 1 q-dupe-flag-reports-the-error "d.odin:4:11: error: Cannot convert" "$ODINLINT" check "$q/dupe"
# The skip list also holds each path with symlinks resolved, since the CLI resolves its paths (/var on macOS).
echo '{"checker_skip_packages": ["'"$q/dupe"'"]}' > "$q/ols.json"
expect 0 q-check-skipped-package "" "$ODINLINT" check "$q/dupe"
echo '{"odin_command": "/nonexistent/odin"}' > "$q/ols.json"
expect 2 q-check-without-odin "^error: \`odin check\` could not start" "$ODINLINT" check "$q/dupe"
echo '{}' > "$q/ols.json"
rm -rf "$q/dupe"
# The gate of fix asks odin for every error, so the set does not change between runs.
mkdir "$q/many"
{
	printf 'package many\n\nf :: proc(x: int) {\n\tif (x > 0) {}\n}\n'
	for i in $(seq 1 60); do printf 'g_%d :: proc() { missing_%d() }\n' "$i" "$i"; done
} > "$q/many/many.odin"
cp "$q/many/many.odin" "$q/many.orig"
for run in 1 2 3 4 5; do
	cp "$q/many.orig" "$q/many/many.odin"
	expect 0 "q-gate-stable-over-the-error-limit-$run" "" "$ODINLINT" fix "$q/many"
done
rm -rf "$q/many" "$q/many.orig"
# A missing trailing comma is a Syntax Error under -vet-style and hides every type error of the package,
# so the check reruns without the style flags and keeps the comma as a warning.
mkdir "$q/sty"
printf 'package sty\n\nS :: struct {\n\ta: int,\n}\n\nf :: proc() {\n\ts := S{\n\t\ta = 1\n\t}\n\tx: int = "s"\n\t_, _ = s, x\n}\n' > "$q/sty/s.odin"
expect 1 q-style-syntax-error-is-a-warning "s.odin:9:8: warning: Syntax Error: Expected a comma" "$ODINLINT" check "$q/sty"
expect 1 q-style-rerun-reports-the-type-error "s.odin:11:11: error: Cannot convert" "$ODINLINT" check "$q/sty"
# The rerun without the style flags crashes once and runs again.
printf '#!/usr/bin/env bash\nif [[ "$1" == check && " $* " != *" -vet-style "* && ! -e "%s" ]]; then touch "%s"; kill -SEGV $$; fi\nexec odin "$@"\n' "$q/sty.crashed" "$q/sty.crashed" > "$q/sty-odin"
chmod +x "$q/sty-odin"
echo '{"odin_command": "'"$q/sty-odin"'"}' > "$q/ols.json"
expect 1 q-style-rerun-restarts-after-a-crash "s.odin:11:11: error: Cannot convert" "$ODINLINT" check "$q/sty"
[[ -e "$q/sty.crashed" ]] || { echo "FAIL q-style-rerun-restarts-after-a-crash never crashed"; exit 1; }
echo '{}' > "$q/ols.json"
rm -rf "$q/sty" "$q/sty-odin" "$q/sty.crashed"
# The second check after the write covers every package. fix edits packages a and c, which do not
# import each other. c already reports `Undeclared name: one`, and the fake odin reports the same message in a
# once its edit is written: always, or with `once` only on the first check that sees the edit.
mkdir -p "$q/mp/a" "$q/mp/c"
for p in a c; do
	printf 'package %s\n\nf :: proc(x: int) {\n\tif (x > 0) {}\n}\n' "$p" > "$q/mp/$p/$p.odin"
	cp "$q/mp/$p/$p.odin" "$q/mp.$p.orig"
done
mp_odin() {
	cat > "$q/mp-odin" <<SH
#!/usr/bin/env bash
[[ "\$1" == check ]] || exec odin "\$@"
case "\$2" in
*/a)
	grep -q 'if (x' "\$2/a.odin" && exit 0
	if [[ "$1" == once ]]; then [[ -e "$q/mp.seen" ]] && exit 0; touch "$q/mp.seen"; fi;;
*/c) ;;
*) exit 0;;
esac
printf '{"error_count":1,"errors":[{"type":"error","pos":{"file":"%s/%s.odin","offset":0,"line":4,"column":2,"end_column":3},"msgs":["Undeclared name: one"]}]}' "\$2" "\$(basename "\$2")"
exit 1
SH
	chmod +x "$q/mp-odin"
	rm -f "$q/mp.seen"
}
echo '{"odin_command": "'"$q/mp-odin"'"}' > "$q/ols.json"
mp_odin always
expect 4 q-gate-second-run-sees-a-new-copy-of-an-existing-error "" "$ODINLINT" fix "$q/mp"
cmp -s "$q/mp/a/a.odin" "$q/mp.a.orig" && cmp -s "$q/mp/c/c.odin" "$q/mp.c.orig" || { echo "FAIL q-gate-second-run-sees-a-new-copy-of-an-existing-error is not rolled back byte for byte"; exit 1; }
mp_odin once
expect 0 q-gate-second-run-drops-a-one-off-copy "" "$ODINLINT" fix "$q/mp"
! grep -q 'if (x' "$q/mp/a/a.odin" || { echo "FAIL q-gate-second-run-drops-a-one-off-copy did not write the edit"; exit 1; }
echo '{}' > "$q/ols.json"
rm -rf "$q/mp" "$q/mp.a.orig" "$q/mp.c.orig" "$q/mp-odin" "$q/mp.seen"
# A quoted checker_args value keeps its space.
mkdir -p "$q/sp/my lib/lib" "$q/sp/use"
printf 'package lib\n\nV :: 3\n' > "$q/sp/my lib/lib/l.odin"
printf 'package use\n\nimport "x:lib"\n\nf :: proc() -> int {\n\treturn lib.V\n}\n' > "$q/sp/use/u.odin"
echo '{"checker_args": "-collection:x=\"'"$q"'/sp/my lib\""}' > "$q/ols.json"
expect_not 0 q-checker-args-quoted-space "error" "$ODINLINT" check "$q/sp/use"
rm -rf "$q/sp"
echo '{}' > "$q/ols.json"

# Path arguments, the workspace root and check without an argument.
mkdir -p "$q/cli/pkg" "$q/cli/other" "$q/cli/empty" "$q/cli/none"
echo '{}' > "$q/cli/ols.json"
printf 'package pkg\n\nhelper :: proc() {}\n\nuse_a :: proc() { helper() }\n\nOne :: struct {\n\tx: int,\n}\n\nzed :: proc() {}\n\nalpha :: proc() {}\n' > "$q/cli/pkg/a.odin"
printf 'package pkg\n\nuse_b :: proc() { helper() }\n' > "$q/cli/pkg/b.odin"
printf 'package other\n\nimport "core:testing"\n\n@(test)\nnamed :: proc(t: ^testing.T) {}\n\nx: int = "s"\n' > "$q/cli/other/o_test.odin"
echo '{}' > "$q/cli/none/ols.json"
# check without an argument covers every package below the root, and exits 1 on an error.
expect 1 q-check-root "other/o_test.odin:8:10: error:" sh -c "cd \"$q/cli\" && \"$ODINLINT\" check"
expect 2 q-check-empty-dir "^error: no package in .*cli/empty$" "$ODINLINT" check "$q/cli/empty"
expect 2 q-check-no-package "^error: no package in .*cli/none$" sh -c "cd \"$q/cli/none\" && \"$ODINLINT\" check"
# In a directory with .odin files it covers that package alone; with no ols.json and no package it is an error.
expect_not 0 q-check-cwd-package-only "o_test" sh -c "cd \"$q/cli/pkg\" && \"$ODINLINT\" check"
mkdir "$dir.bare"
expect 2 q-check-no-ols-json "^error: no package in .*\.bare$" sh -c "cd \"$dir.bare\" && \"$ODINLINT\" check"
rmdir "$dir.bare"
expect 0 q-check-clean-exit "" "$ODINLINT" check "$q/cli/pkg"
