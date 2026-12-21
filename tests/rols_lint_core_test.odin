package tests

import "core:testing"

import test "src:testing"

@(private = "file")
packages := []test.Package {
	{
		pkg = "time",
		source = `package time
Duration :: distinct i64
Millisecond :: Duration(1000000)
Second :: Duration(1000000000)
sleep :: proc(d: Duration) {}
`,
	},
	{
		pkg = "strings",
		source = `package strings
replace :: proc(s, old, new: string, n: int) -> (output: string, was_allocation: bool) { return "", false }
replace_all :: proc(s, old, new: string) -> (output: string, was_allocation: bool) { return "", false }
`,
	},
	{
		pkg = "math",
		source = `package math
ceil :: proc(x: f64) -> f64 { return 0 }
floor :: proc(x: f64) -> f64 { return 0 }
round :: proc(x: f64) -> f64 { return 0 }
`,
	},
	{
		pkg = "slice",
		source = `package slice
sort_by :: proc{sort_by_runtime, sort_by_constant where ODIN_OPTIMIZATION_MODE >= .Speed}
sort_by_runtime :: proc(data: $T/[]$E, less: proc(i, j: E) -> bool) {}
sort_by_constant :: proc(data: $T/[]$E, $less: proc(i, j: E) -> bool) {}
stable_sort_by :: sort_by
cold_sort_by :: proc(data: $T/[]$E, less: proc(i, j: E) -> bool) {}
is_sorted_by :: proc(data: $T/[]$E, less: proc(i, j: E) -> bool) -> bool { return true }
`,
	},
	{
		pkg = "text/regex",
		source = `package regex
Regular_Expression :: struct {}
create :: proc(pattern: string) -> (Regular_Expression, bool) { return {}, false }
`,
	},
}

@(private = "file")
source :: proc(main: string) -> test.Source {
	return test.Source{main = main, packages = packages, config = {enable_lint_core_misuse = true}}
}

@(test)
lint_sleep_literal :: proc(t: ^testing.T) {
	src := source(
		`package test

import "time"

main :: proc() {
	time.sleep(100)
	time.sleep(-100)
	time.sleep(100 * time.Millisecond)
}
`,
	)

	test.expect_lint_diagnostics(t, &src, {{5, "sleep-literal"}, {6, "sleep-literal"}})
}

@(test)
lint_replace_count :: proc(t: ^testing.T) {
	src := source(
		`package test

import "strings"

main :: proc() {
	strings.replace("a", "b", "c", 0)
	strings.replace("a", "b", "c", -1)
	strings.replace("a", "b", "c", 2)
}
`,
	)

	test.expect_lint_diagnostics(t, &src, {{5, "replace-count"}, {6, "replace-count"}})
}

@(test)
lint_replace_count_fix :: proc(t: ^testing.T) {
	src := source(`package test

import "strings"

main :: proc() {
	s, _ := strings.rep{*}lace("a", "b", "c", -1)
}
`)

	test.expect_action_applied(
		t,
		&src,
		"Use strings.replace_all",
		`package test

import "strings"

main :: proc() {
	s, _ := strings.replace_all("a", "b", "c")
}
`,
	)
}

@(test)
lint_ceil_integer :: proc(t: ^testing.T) {
	src := source(
		`package test

import "math"

main :: proc() {
	n: int
	f: f64
	math.ceil(f64(n))
	math.floor(cast(f64)n)
	math.ceil(f64(f))
	math.ceil(f)
}
`,
	)

	test.expect_lint_diagnostics(t, &src, {{7, "ceil-integer"}, {8, "ceil-integer"}})
}

@(test)
lint_regex_syntax :: proc(t: ^testing.T) {
	src := source(
		`package test

import "text/regex"

main :: proc() {
	regex.create("[a-z")
	regex.create("[a-z]+")
}
`,
	)

	test.expect_lint_diagnostics(t, &src, {{5, "regex-syntax"}})
}

@(test)
lint_core_misuse_cases :: proc(t: ^testing.T) {
	cases := []Lint_Case {
		{
			"sleep with a unit constant",
			`package test

import "time"

main :: proc() {
	time.sleep(time.Second)
}
`,
			{},
		},
		{
			"sleep with a variable",
			`package test

import "time"

main :: proc(d: time.Duration) {
	time.sleep(d)
}
`,
			{},
		},
		{
			"replace with a named count",
			`package test

import "strings"

main :: proc() {
	strings.replace("a", "b", "c", n = 1)
}
`,
			{},
		},
		{"floor on a float", `package test

import "math"

main :: proc(x: f32) {
	math.floor(f32(x))
}
`, {}},
		{
			"rounding a division is not a converted integer",
			`package test

import "math"

main :: proc(i: int) {
	math.round(f64(i) / 2)
}
`,
			{},
		},
		{
			"invalid pattern with an escape",
			`package test

import "text/regex"

main :: proc() {
	regex.create("\\d+(")
}
`,
			{{5, "regex-syntax"}},
		},
		{
			"valid pattern in a raw string",
			"package test\n\nimport \"text/regex\"\n\nmain :: proc() {\n\tregex.create(`\\d+`)\n}\n",
			{},
		},
		{
			"pattern in a variable",
			`package test

import "text/regex"

main :: proc(p: string) {
	regex.create(p)
}
`,
			{},
		},
		{
			"reversed repetition bounds",
			`package test

import "text/regex"

main :: proc() {
	regex.create("a{2,1}")
}
`,
			{{5, "regex-syntax"}},
		},
	}

	expect_lint_cases(t, cases, {enable_lint_core_misuse = true}, packages)
}

@(test)
lint_fix_replace_count_extra_args :: proc(t: ^testing.T) {
	src := source(
		`package test

import "strings"

main :: proc() {
	s, _ := strings.rep{*}lace("a", "b", "c", -1, context.temp_allocator)
}
`,
	)

	test.expect_action_applied(
		t,
		&src,
		"Use strings.replace_all",
		`package test

import "strings"

main :: proc() {
	s, _ := strings.replace_all("a", "b", "c", context.temp_allocator)
}
`,
	)
}

@(test)
lint_fix_replace_count_twice :: proc(t: ^testing.T) {
	cases := []Fix_Twice {
		{
			"replace-count",
			"Use strings.replace_all",
			`package test

import "strings"

main :: proc() {
	s, _ := strings.rep{*}lace("a", "b", "c", -1)
}
`,
			"replace_all(",
		},
	}

	expect_fix_twice(t, cases, {enable_lint_core_misuse = true}, packages)
}

// `less(x, x)` must be false, which `<=` between the same expression of both parameters breaks.
@(test)
lint_sort_comparator :: proc(t: ^testing.T) {
	src := source(
		`package test

import "slice"

Item :: struct {
	key, rank: int,
}

main :: proc() {
	xs: []int
	items: []Item
	slice.sort_by(xs, proc(i, j: int) -> bool {return i <= j})
	slice.cold_sort_by(items, proc(a, b: Item) -> bool {
		return (a.key >= b.key)
	})
	slice.stable_sort_by(items, less = proc(a, b: Item) -> bool {return b.rank <= a.rank})
	slice.sort_by(xs, proc(i, j: int) -> bool {return i < j})
	slice.sort_by(xs, proc(i, j: int) -> bool {return i + 1 <= j})
	slice.sort_by(items, proc(a, b: Item) -> bool {return a.key <= b.rank})
	slice.sort_by(items, proc(a, b: Item) -> bool {
		if a.key != b.key do return a.key < b.key
		return a.rank <= b.rank
	})
	_ = slice.is_sorted_by(xs, proc(i, j: int) -> bool {return i <= j})
}
`,
	)

	test.expect_lint_diagnostics(t, &src, {{11, "sort-comparator"}, {13, "sort-comparator"}, {15, "sort-comparator"}})
}

@(test)
lint_assert_side_effect :: proc(t: ^testing.T) {
	src := source(`package test

advance :: proc(i: ^int) -> bool {
	i^ += 1
	return true
}
read :: proc(i: ^int) -> bool {
	return i^ > 0
}

main :: proc() {
	i := 0
	assert(advance(&i))
	assert(true && advance(&i))
	assert(advance(&i)) // ols:ignore assert-side-effect
	assert(read(&i))
	ensure(advance(&i))
	assert(unknown(&i))
	when false {
		assert(advance(&i))
	}
	{
		assert := proc(v: bool) {}
		assert(advance(&i))
	}
	bump :: proc(p: ^int) -> bool {
		p^ += 1
		return true
	}
	assert(bump(&i))
	predicate :: proc(p: ^int) -> bool {
		when false {
			p^ += 1
		}
		x := p^
		{
			p := &x
			p^ += 1
		}
		return x > 0
	}
	assert(predicate(&i))
	assert(true || advance(&i))
	assert(false && advance(&i))
	assert(false || advance(&i))
	{
		true := false
		assert(true || advance(&i))
	}
}
`)
	src.packages = {{pkg = "runtime", source = `package runtime
@builtin
assert :: proc(condition: bool) {}
@builtin
ensure :: proc(condition: bool) {}
`}}
	src.config.enable_lint_suppression = true
	test.expect_lint_diagnostics(t, &src, {
		{12, "assert-side-effect"},
		{13, "assert-side-effect"},
		{29, "assert-side-effect"},
		{44, "assert-side-effect"},
		{47, "assert-side-effect"},
	})
	src.config.enable_lint_core_misuse = false
	test.expect_lint_diagnostics(t, &src, {})
}
