package tests

import "core:testing"

import test "src:testing"

@(test)
lint_allocator_mismatch :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

temp :: proc() {
	x := make([]int, 4, context.temp_allocator)
	delete(x)
}

matching :: proc() {
	y := make([]int, 4, context.temp_allocator)
	delete(y, context.temp_allocator)
}

default :: proc() {
	z := make([]int, 4, context.allocator)
	delete(z)
}
`,
		config = {enable_lint_allocator = true},
	}

	test.expect_lint_diagnostics(t, &source, {{4, "allocator-mismatch"}})
}

@(test)
lint_make_len_append :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

grow :: proc() {
	xs := make([dynamic]int, 4)
	append(&xs, 1)
}

empty :: proc() {
	ys := make([dynamic]int, 0)
	append(&ys, 1)
}

filled :: proc() {
	zs := make([dynamic]int, 4)
	zs[0] = 1
	append(&zs, 2)
}
`,
		config = {enable_lint_allocator = true},
	}

	test.expect_lint_diagnostics(t, &source, {{3, "make-len-append"}})
}

@(test)
lint_make_len_append_named_type :: proc(t: ^testing.T) {
	// A named dynamic array type starts with its length too. A named slice type cannot grow by append.
	source := test.Source {
		main = `package test

Array :: [dynamic]int
Slice :: []int

grow :: proc() {
	a := make(Array, 4)
	append(&a, 1)
}

fixed :: proc() {
	s := make(Slice, 4)
	_ = s
}
`,
		config = {enable_lint_allocator = true},
	}

	test.expect_lint_diagnostics(t, &source, {{6, "make-len-append"}})
}

@(test)
lint_fix_allocator_mismatch :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

f :: proc() {
	x := make([]int, 4, context.temp_allocator)
	delete(x{*})
}
`,
		config = {enable_lint_allocator = true},
	}

	test.expect_action_applied(
		t,
		&source,
		"Free with context.temp_allocator",
		`package test

f :: proc() {
	x := make([]int, 4, context.temp_allocator)
	delete(x, context.temp_allocator)
}
`,
	)
}

@(test)
lint_fix_make_len_append :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

f :: proc() {
	xs := make([dynamic]int, 4{*})
	append(&xs, 1)
}
`,
		config = {enable_lint_allocator = true},
	}

	test.expect_action_applied(
		t,
		&source,
		"Make with capacity instead of length",
		`package test

f :: proc() {
	xs := make([dynamic]int, 0, 4)
	append(&xs, 1)
}
`,
	)
}

@(test)
lint_allocator_cases :: proc(t: ^testing.T) {
	cases := []Lint_Case {
		{
			"named allocator freed with the context allocator",
			`package test

Allocator :: struct {}

f :: proc(my_allocator: Allocator) {
	s := make([]int, 3, my_allocator)
	delete(s)
}
`,
			{{6, "allocator-mismatch"}},
		},
		{
			"named allocator matched on both sides",
			`package test

Allocator :: struct {}

f :: proc(my_allocator: Allocator) {
	s := make([]int, 3, my_allocator)
	delete(s, my_allocator)
}
`,
			{},
		},
		{
			"deferred free",
			`package test

f :: proc() {
	s := make([]int, 3, context.temp_allocator)
	defer delete(s)
}
`,
			{{4, "allocator-mismatch"}},
		},
		{
			"new freed with free",
			`package test

f :: proc() {
	p := new(int, context.temp_allocator)
	free(p)
}
`,
			{{4, "allocator-mismatch"}},
		},
		{
			"free_all is not a free",
			`package test

f :: proc() {
	p := new(int, context.temp_allocator)
	free_all(context.temp_allocator)
	_ = p
}
`,
			{},
		},
		{
			"the last allocation before the free wins",
			`package test

f :: proc() {
	s := make([]int, 3, context.temp_allocator)
	s = make([]int, 4, context.allocator)
	delete(s)
}
`,
			{},
		},
		{"make with capacity", `package test

f :: proc() {
	xs := make([dynamic]int, 0, 10)
	append(&xs, 1)
}
`, {}},
		{
			"make with a length and no append",
			`package test

f :: proc() {
	xs := make([dynamic]int, 4)
	xs[0] = 1
}
`,
			{},
		},
	}

	expect_lint_cases(t, cases, {enable_lint_allocator = true})
}

@(test)
lint_fix_allocator_free :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

f :: proc() {
	p := new(int, context.temp_allocator)
	free(p{*})
}
`,
		config = {enable_lint_allocator = true},
	}

	test.expect_action_applied(
		t,
		&source,
		"Free with context.temp_allocator",
		`package test

f :: proc() {
	p := new(int, context.temp_allocator)
	free(p, context.temp_allocator)
}
`,
	)
}

@(test)
lint_fix_allocator_twice :: proc(t: ^testing.T) {
	cases := []Fix_Twice {
		{
			"allocator-mismatch delete",
			"Free with context.temp_allocator",
			`package test

f :: proc() {
	x := make([]int, 4, context.temp_allocator)
	delete(x{*})
}
`,
			"delete(x, context.temp_allocator)",
		},
		{
			"allocator-mismatch free",
			"Free with context.temp_allocator",
			`package test

f :: proc() {
	p := new(int, context.temp_allocator)
	free(p{*})
}
`,
			"free(p, context.temp_allocator)",
		},
		{
			"make-len-append",
			"Make with capacity instead of length",
			`package test

f :: proc() {
	xs := make([dynamic]int, 4{*})
	append(&xs, 1)
}
`,
			"make([dynamic]int, 0, 4)",
		},
	}

	expect_fix_twice(t, cases, {enable_lint_allocator = true})
}

@(test)
allocator_mismatch_skips_dynamic_array_and_map :: proc(t: ^testing.T) {
	// Corpus: Skald bidi/resolve.odin and karl2d font_cache:153, see docs/corpus-validation.md.
	source := test.Source {
		main = `package test

f :: proc() -> int {
	a := make([dynamic]int, 0, 8, context.temp_allocator)
	defer delete(a)
	m := make(map[int]int, context.temp_allocator)
	defer delete(m)
	s := make([]int, 4, context.temp_allocator)
	defer delete(s)
	append(&a, 1)
	m[1] = 1
	return len(a) + len(m) + len(s)
}
`,
		config = {enable_lint_allocator = true},
	}

	// A slice does not store its allocator, so only `delete(s)` frees with the wrong one.
	test.expect_lint_diagnostics(t, &source, {{8, "allocator-mismatch"}})
}

@(test)
allocator_mismatch_ignores_named_dynamic_types :: proc(t: ^testing.T) {
	// A named dynamic array or map stores its allocator like the written form does.
	source := test.Source {
		main = `package test

Array :: [dynamic]int
Table :: map[string]int
Ids :: distinct [dynamic]int
Fixed :: []int

f :: proc() {
	a := make(Array, 0, 4, context.temp_allocator)
	delete(a)
	m := make(Table, 4, context.temp_allocator)
	delete(m)
	d := make(Ids, 0, 4, context.temp_allocator)
	delete(d)
	s := make(Fixed, 4, context.temp_allocator)
	delete(s)
}
`,
		config = {enable_lint_allocator = true},
	}

	test.expect_lint_diagnostics(t, &source, {{15, "allocator-mismatch"}})
}

@(test)
allocator_mismatch_ignores_dynamic_type_from_other_package :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

import "containers"

f :: proc() {
	a := make(containers.Array, 0, 4, context.temp_allocator)
	delete(a)
	s := make(containers.Fixed, 4, context.temp_allocator)
	delete(s)
}
`,
		packages = {{pkg = "containers", source = `package containers

Array :: [dynamic]int
Fixed :: []int
`}},
		config = {enable_lint_allocator = true},
	}

	test.expect_lint_diagnostics(t, &source, {{8, "allocator-mismatch"}})
}

ALLOCATOR_RUNTIME :: `package runtime

@builtin
make :: proc($T: typeid, len: int) -> T { return {} }

@builtin
new :: proc($T: typeid) -> ^T { return nil }

@builtin
free :: proc(ptr: rawptr) {}

@builtin
free_all :: proc(allocator: int) {}

@builtin
delete :: proc(array: $T/[]$E, allocator := 0) -> int { return 0 }
`

@(test)
lint_allocator_release_cases :: proc(t: ^testing.T) {
	cases := []Lint_Case {
		{
			"slice and pointer accesses after release",
			`package test
f :: proc() {
	s := make([]int, 2)
	delete(s)
	_ = s[0]
	p := new(int)
	free(p)
	p^ = 1
}
`,
			{{4, "use-after-free"}, {7, "use-after-free"}},
		},
		{
			"branch-local allocations and releases",
			`package test
f :: proc(flag, other: bool) {
	if flag {
		xs := make([]int, 1)
		delete(xs)
		_ = xs[0]
		delete(xs)
	} else if other {
		xs := make([]int, 1)
		delete(xs)
	} else {
		xs := make([]int, 1)
		defer delete(xs)
		_ = xs[0]
	}
}
`,
			{{5, "use-after-free"}, {6, "double-free"}},
		},
		{
			"if initializer is available independently in each alternative",
			`package test
f :: proc(flag, other: bool) {
	if xs := make([]int, 1); flag {
		err := delete(xs)
		_ = err
		_ = xs[0]
	} else if ys := make([]int, 1); other {
		_ = xs[0]
		delete(xs)
		delete(ys)
		_ = ys[0]
	} else {
		_ = xs[0]
		_ = ys[0]
		delete(xs)
		delete(ys)
	}
	xs := make([]int, 1)
	_ = xs[0]
	delete(xs)
}
`,
			{{5, "use-after-free"}, {10, "use-after-free"}},
		},
		{
			"named release operands",
			`package test
f :: proc() {
	xs := make([]int, 1)
	err := delete(allocator = 0, array = xs)
	_ = err
	_ = xs[0]
	delete(array = xs)
	p := new(int)
	free(ptr = p)
	_ = p^
	free(ptr = p)
}
`,
			{{5, "use-after-free"}, {6, "double-free"}, {9, "use-after-free"}, {10, "double-free"}},
		},
		{
			"releases with assigned results",
			`package test
f :: proc() {
	xs := make([]int, 1)
	err := delete(xs)
	_ = xs[0]
	err = delete(xs)
	ys := make([]int, 1)
	err = delete(ys)
	_ = ys[0]
	delete(ys)
	_ = err
}
`,
			{{4, "use-after-free"}, {5, "double-free"}, {8, "use-after-free"}, {9, "double-free"}},
		},
		{
			"direct and deferred releases in execution order",
			`package test
f :: proc() {
	s := make([]int, 2)
	delete(s)
	delete(s)
	p := new(int)
	defer free(p)
	defer free(p)
	free(p)
}
`,
			{{4, "double-free"}, {7, "double-free"}, {6, "double-free"}},
		},
		{
			"only the earlier of two defers releases twice",
			`package test
f :: proc() {
	p := new(int)
	defer free(p)
	defer free(p)
}
`,
			{{3, "double-free"}},
		},
		{
			"nested straight-line scopes release on exit",
			`package test
f :: proc() {
	p := new(int)
	{
		defer free(p)
		_ = p^
	}
	_ = p^
}
`,
			{{7, "use-after-free"}},
		},
		{
			"defer reads the binding after reassignment",
			`package test
f :: proc() {
	p := new(int)
	defer free(p)
	free(p)
	p = new(int)
	_ = p^
}
`,
			{},
		},
		{
			"defer sees the replacement release",
			`package test
f :: proc() {
	p := new(int)
	defer free(p)
	p = new(int)
	free(p)
}
`,
			{{3, "double-free"}},
		},
		{
			"shadowing and separate procedures",
			`package test
f :: proc() {
	p := new(int)
	free(p)
	{
		p := new(int)
		defer free(p)
		_ = p^
	}
	g :: proc() {
		p := new(int)
		free(p)
	}
	g()
}
`,
			{},
		},
		{
			"exclusive alternatives and escape",
			`package test
unknown :: proc(p: ^^int) {}
f :: proc(cond: bool) {
	p := new(int)
	if cond {
		free(p)
	} else {
		free(p)
	}
	_ = p^
	q := new(int)
	unknown(&q)
	free(q)
	free(q)
}
`,
			{},
		},
		{
			"interior address and subslice escape",
			`package test
f :: proc() {
	p := new(int)
	q := &p^
	free(q)
	free(p)
	free(p)

	s := make([]int, 2)
	other := s[:]
	delete(other)
	delete(s)
	delete(s)
}
`,
			{},
		},
		{
			"user procedures shadow allocator builtins",
			`package test
f :: proc() {
	p := new(int)
	{
		free :: proc(p: ^int) {}
		free(p)
		free(p)
		_ = p^
	}
	new :: proc(T: typeid) -> ^int { return nil }
	q := new(int)
	free(q)
	free(q)
}
`,
			{},
		},
		{
			"return reads before defers run",
			`package test
f :: proc() -> int {
	p := new(int)
	defer free(p)
	{
		defer free(p)
		return p^
	}
}
`,
			{{3, "double-free"}},
		},
		{
			"inactive code and inline active when",
			`package test
f :: proc() {
	p := new(int)
	when false {
		free(p)
		free(p)
	} else {
		defer free(p)
	}
	_ = p^
	free(p)
}
`,
			{{7, "double-free"}},
		},
		{
			"suppression targets the release or access",
			`package test
f :: proc() {
	p := new(int)
	free(p)
	free(p) // ols:ignore double-free
	_ = p^ // ols:ignore use-after-free
	_ = p^
}
`,
			{{6, "use-after-free"}},
		},
		{
			"incomplete release",
			`package test
f :: proc() {
	p := new(int)
	free(p)
	free(p
}
`,
			{},
		},
	}
	expect_lint_cases(
		t,
		cases,
		{enable_lint_allocator = true, enable_lint_suppression = true},
		{{pkg = "runtime", source = ALLOCATOR_RUNTIME}},
	)
}

@(test)
lint_allocator_release_disabled :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test
f :: proc() {
	p := new(int)
	free(p)
	free(p)
	_ = p^
}
`,
		packages = {{pkg = "runtime", source = ALLOCATOR_RUNTIME}},
	}
	test.expect_lint_diagnostics(t, &source, {})
}

ALLOCATOR_TEMP_SOURCE :: `package test
import output "core:fmt"
f :: proc() -> string {
	s := output.tprintf("%d", 42)
	_ = free_all(allocator = context.temp_allocator)
	return s
}
`

@(test)
lint_allocator_temp_reset_cases :: proc(t: ^testing.T) {
	collections := make(map[string]string, context.temp_allocator)
	collections["core"] = "test"
	cases := []Lint_Case {
		{"return after reset", ALLOCATOR_TEMP_SOURCE, {{5, "temp-use-after-reset"}}},
		{
			"read before reset, stale reads and fresh allocations",
			`package test
import "core:fmt"
f :: proc() {
	s := fmt.tprintf("%d", 42)
	fmt.println(s)
	x := make([]int, 2, context.temp_allocator)
	x[0] = 1
	free_all(context.temp_allocator)
	free_all(context.temp_allocator)
	fmt.println(s)
	fmt.println(s)
	_ = x[0]
	s = fmt.tprintf("%d", 43)
	fmt.println(s)
	free_all(context.temp_allocator)
	fmt.println(s)
	_ = x[0]
}
`,
			{{9, "temp-use-after-reset"}, {11, "temp-use-after-reset"}, {15, "temp-use-after-reset"}},
		},
		{
			"independent owned copy and unrelated reset",
			`package test
import "core:fmt"
import "core:strings"
f :: proc() {
	s := fmt.tprintf("%d", 42)
	owned := strings.clone(s)
	free_all(context.allocator)
	fmt.println(s)
	free_all(context.temp_allocator)
	fmt.println(owned)
	fmt.println(s)
}
`,
			{{10, "temp-use-after-reset"}},
		},
		{
			"replacement, address escape and shadowed reset",
			`package test
import "core:fmt"
f :: proc() {
	s := fmt.tprintf("%d", 42)
	context.temp_allocator = context.allocator
	free_all(context.temp_allocator)
	fmt.println(s)

	s = fmt.tprintf("%d", 43)
	p := &s
	free_all(context.temp_allocator)
	fmt.println(p^)

	x := make([]int, 2, context.temp_allocator)
	free_all :: proc(a: int) {}
	free_all(context.temp_allocator)
	_ = x[0]
}
`,
			{},
		},
		{
			"nested and inactive procedures",
			`package test
import "core:fmt"
tprintf :: proc(s: string) -> string { return s }
f :: proc() {
	s := tprintf("owned")
	outer := fmt.tprintf("%d", 42)
	when false {
		free_all(context.temp_allocator)
		fmt.println(outer)
	}
	fmt.println(outer)

	g :: proc() {
		inner := fmt.tprintf("%d", 43)
		free_all(context.temp_allocator)
		fmt.println(inner)
	}
	free_all(context.temp_allocator)
	fmt.println(s)
	g()
}
`,
			{{15, "temp-use-after-reset"}},
		},
		{
			"explicit release has its own diagnostic",
			`package test
f :: proc() {
	x := make([]int, 2, context.temp_allocator)
	delete(x, context.temp_allocator)
	free_all(context.temp_allocator)
	_ = x[0]
}
`,
			{{5, "use-after-free"}},
		},
		{
			"suppression targets the stale read",
			`package test
f :: proc() {
	x := make([]int, 2, context.temp_allocator)
	free_all(context.temp_allocator)
	_ = x[0] // ols:ignore temp-use-after-reset
	_ = x[0]
}
`,
			{},
		},
		{
			"incomplete reset",
			`package test
f :: proc() {
	x := make([]int, 2, context.temp_allocator)
	free_all(context.temp_allocator
	_ = x[0]
}
`,
			{},
		},
	}

	expect_lint_cases(
		t,
		cases,
		{enable_lint_allocator = true, enable_lint_suppression = true},
		{
			{pkg = "runtime", source = ALLOCATOR_RUNTIME},
			{pkg = "fmt", source = `package fmt
tprintf :: proc(format: string, args: ..any) -> string { return "" }
println :: proc(args: ..any) {}
`},
			{pkg = "strings", source = `package strings
clone :: proc(s: string) -> string { return s }
`},
		},
		collections,
	)
}

@(test)
lint_allocator_temp_reset_disabled :: proc(t: ^testing.T) {
	collections := make(map[string]string, context.temp_allocator)
	collections["core"] = "test"
	source := test.Source {
		main = ALLOCATOR_TEMP_SOURCE,
		collections = collections,
		packages = {
			{pkg = "runtime", source = ALLOCATOR_RUNTIME},
			{pkg = "fmt", source = `package fmt
tprintf :: proc(format: string, args: ..any) -> string { return "" }
`},
		},
	}
	test.expect_lint_diagnostics(t, &source, {})
}
