package tests

import "core:testing"

import test "src:testing"

APPEND_RUNTIME :: `package runtime

@builtin
append :: proc {append_elem, append_elems, append_elem_string}

@builtin
append_elem :: proc(dst: ^$T/[dynamic]$E, value: E) {}

@builtin
append_elems :: proc(dst: ^$T/[dynamic]$E, values: ..E) {}

@builtin
append_elem_string :: proc(dst: ^$T/[dynamic]$E/u8, value: string) {}
`

@(test)
lint_simplify_hint_settings :: proc(t: ^testing.T) {
	code := `package test

run :: proc(xs: []int) {
	item := 0
	p: ^int = &item
	_ = &p^
	src := [2]int{1, 2}
	dst: [dynamic]int
	for value in src {
		append(&dst, value)
	}
	if xs != nil {
		for value in xs {
			_ = value
		}
	}
}
`
	source := test.Source {
		main = code,
		packages = {{pkg = "runtime", source = APPEND_RUNTIME}},
		config = {enable_lint_simplify = true, enable_lint_use_stdlib = true},
	}
	test.expect_lint_diagnostics(t, &source, {
		{5, "redundant-address-deref"},
		{8, "append-loop"},
		{11, "redundant-nil-loop-guard"},
	})
	source = {main = code, config = {enable_lint_simplify = true}}
	test.expect_lint_diagnostics(t, &source, {{5, "redundant-address-deref"}, {11, "redundant-nil-loop-guard"}})
	source = {
		main = code,
		packages = {{pkg = "runtime", source = APPEND_RUNTIME}},
		config = {enable_lint_use_stdlib = true},
	}
	test.expect_lint_diagnostics(t, &source, {{8, "append-loop"}})
}

@(test)
lint_simplify_hint_suppression :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

run :: proc(xs: []int) {
	item := 0
	p := &item
	_ = &p^ // ols:ignore redundant-address-deref
	src := [2]int{1, 2}
	dst: [dynamic]int
	// ols:ignore append-loop
	for value in src {
		append(&dst, value)
	}
	if nil != xs { // ols:ignore redundant-nil-loop-guard
		for value in xs {
			_ = value
		}
	}
}
`,
		packages = {{pkg = "runtime", source = APPEND_RUNTIME}},
		config = {enable_lint_simplify = true, enable_lint_use_stdlib = true, enable_lint_suppression = true},
	}
	test.expect_lint_diagnostics(t, &source, {})
}

@(test)
lint_simplify_hint_negative :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

get_pointer :: proc() -> ^int { return nil }

run :: proc(arg: ^int, xs, ys: []int) {
	_ = &arg^
	_ = &get_pointer()^
	item := 0
	p := &item
	p = arg
	_ = &p^

	src := [2]int{1, 2}
	dst: [dynamic]int
	for value in src {
		append(&dst, value * 2)
	}
	for value in dst {
		append(&dst, value)
	}
	text := [2]string{"a", "b"}
	bytes: [dynamic]u8
	for value in text {
		append(&bytes, value)
	}
	handled: [dynamic]int
	for value in src {
		_, err := append(&handled, value)
		_ = err
	}
	{
		append :: proc(dst: ^[dynamic]int, value: int) {}
		shadowed: [dynamic]int
		for value in src {
			append(&shadowed, value)
		}
	}

	if xs != nil {
		for value in ys {
			_ = value
		}
	}
	if xs != nil {
		_ = item
		for value in xs {
			_ = value
		}
	}
	if xs != nil {
		for value in xs {
			_ = value
		}
	} else {
		_ = item
	}
	when false {
		q := &item
		_ = &q^
		inactive: [dynamic]int
		for value in src {
			append(&inactive, value)
		}
		if xs != nil {
			for value in xs {
				_ = value
			}
		}
	}
}
`,
		packages = {{pkg = "runtime", source = APPEND_RUNTIME}},
		config = {enable_lint_simplify = true, enable_lint_use_stdlib = true},
	}
	test.expect_lint_diagnostics(t, &source, {})
}
