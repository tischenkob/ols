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
free :: proc(p: rawptr) {}

@builtin
delete :: proc(s: $T/[]$E) {}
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
