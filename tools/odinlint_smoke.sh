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
trap 'rm -rf "$dir"' EXIT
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
	b := 2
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
