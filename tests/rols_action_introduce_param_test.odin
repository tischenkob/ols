package tests

import "core:testing"

import test "src:testing"

INTRODUCE_PARAM_ACTION :: "Introduce parameter"

expect_introduce_param :: proc(t: ^testing.T, main, expected: string, title := INTRODUCE_PARAM_ACTION) {
	source := test.Source {
		main = main,
		config = {enable_code_action_introduce_param = true},
	}
	test.expect_action_applied_files(t, &source, title, {{"main.odin", expected}})
}

expect_no_introduce_param :: proc(t: ^testing.T, main: string, files: []test.File = {}, enabled := true) {
	source := test.Source {
		main = main,
		files = files,
		config = {enable_code_action_introduce_param = enabled},
	}
	test.expect_action_missing(t, &source, INTRODUCE_PARAM_ACTION)
}

@(test)
action_introduce_param_two_callers :: proc(t: ^testing.T) {
	expect_introduce_param(
		t,
		`package test

grow :: proc(x: int) -> int {
	return x * {*}2
}

main :: proc() {
	a := grow(1)
	b := grow(a)
}
`,
		`package test

grow :: proc(x: int, value: int) -> int {
	return x * value
}

main :: proc() {
	a := grow(1, 2)
	b := grow(a, 2)
}
`,
	)
}

@(test)
action_introduce_param_no_params_named_by_argument :: proc(t: ^testing.T) {
	expect_introduce_param(
		t,
		`package test

area :: proc(radius: f32) -> f32 {
	return radius * radius
}

run :: proc() {
	a := area({[3.5]})
}

main :: proc() {
	run()
}
`,
		`package test

area :: proc(radius: f32) -> f32 {
	return radius * radius
}

run :: proc(radius: f32) {
	a := area(radius)
}

main :: proc() {
	run(3.5)
}
`,
	)
}

@(test)
action_introduce_param_takes_the_callee_parameter_type :: proc(t: ^testing.T) {
	expect_introduce_param(
		t,
		`package test

scale :: proc(factor: f64) -> f64 {
	return factor
}

run :: proc() {
	a := scale({[2]})
}

main :: proc() {
	run()
}
`,
		`package test

scale :: proc(factor: f64) -> f64 {
	return factor
}

run :: proc(factor: f64) {
	a := scale(factor)
}

main :: proc() {
	run(2)
}
`,
	)
}

@(test)
action_introduce_param_caller_in_other_file :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

greet :: proc(name: string) -> string {
	return {["hi "]} + name
}
`,
		files = {{"b.odin", `package test

main :: proc() {
	s := greet("bob")
}
`}},
		config = {enable_code_action_introduce_param = true},
	}
	test.expect_action_applied_files(
		t,
		&source,
		INTRODUCE_PARAM_ACTION,
		{
			{
				"main.odin",
				`package test

greet :: proc(name: string, value: string) -> string {
	return value + name
}
`,
			},
			{"b.odin", `package test

main :: proc() {
	s := greet("bob", "hi ")
}
`},
		},
	)
}

@(test)
action_introduce_param_refused_not_constant :: proc(t: ^testing.T) {
	expect_no_introduce_param(
		t,
		`package test

grow :: proc(x: int) -> int {
	y := 3
	return x * {[y + 1]}
}

main :: proc() {
	a := grow(1)
}
`,
	)
}

@(test)
action_introduce_param_refused_used_as_value :: proc(t: ^testing.T) {
	expect_no_introduce_param(
		t,
		`package test

grow :: proc(x: int) -> int {
	return x * {*}2
}

main :: proc() {
	f := grow
	a := f(1)
}
`,
	)
}

@(test)
action_introduce_param_refused_named_argument_in_other_file :: proc(t: ^testing.T) {
	expect_no_introduce_param(
		t,
		`package test

grow :: proc(x: int) -> int {
	return x * {*}2
}
`,
		{{"b.odin", `package test

main :: proc() {
	a := grow(x = 1)
}
`}},
	)
}

@(test)
action_introduce_param_disabled :: proc(t: ^testing.T) {
	expect_no_introduce_param(
		t,
		`package test

grow :: proc(x: int) -> int {
	return x * {*}2
}

main :: proc() {
	a := grow(1)
}
`,
		enabled = false,
	)
}

@(test)
action_introduce_param_string_holding_a_comma :: proc(t: ^testing.T) {
	expect_introduce_param(
		t,
		`package test

greet :: proc(name: string) -> string {
	return {["a, b"]} + name
}

main :: proc() {
	s := greet("bob")
}
`,
		`package test

greet :: proc(name: string, value: string) -> string {
	return value + name
}

main :: proc() {
	s := greet("bob", "a, b")
}
`,
	)
}

@(test)
action_introduce_param_binary_constant :: proc(t: ^testing.T) {
	expect_introduce_param(
		t,
		`package test

use :: proc(n: int) {
}

f :: proc(x: int) {
	use(x)
	use({[1 + 2]})
}

main :: proc() {
	f(1)
}
`,
		`package test

use :: proc(n: int) {
}

f :: proc(x: int, n: int) {
	use(x)
	use(n)
}

main :: proc() {
	f(1, 1 + 2)
}
`,
	)
}

@(test)
action_introduce_param_name_collision :: proc(t: ^testing.T) {
	expect_introduce_param(
		t,
		`package test

grow :: proc(value: int) -> int {
	return value * {*}2
}

main :: proc() {
	a := grow(1)
}
`,
		`package test

grow :: proc(value: int, value2: int) -> int {
	return value * value2
}

main :: proc() {
	a := grow(1, 2)
}
`,
	)
}

@(test)
action_introduce_param_no_params :: proc(t: ^testing.T) {
	expect_introduce_param(
		t,
		`package test

f :: proc() -> int {
	return {*}10
}

main :: proc() {
	a := f()
}
`,
		`package test

f :: proc(value: int) -> int {
	return value
}

main :: proc() {
	a := f(10)
}
`,
	)
}

@(test)
action_introduce_param_refused_variadic_param :: proc(t: ^testing.T) {
	expect_no_introduce_param(
		t,
		`package test

f :: proc(xs: ..int) -> int {
	return {*}10
}

main :: proc() {
	a := f(1)
}
`,
	)
}

@(test)
action_introduce_param_refused_default_param :: proc(t: ^testing.T) {
	expect_no_introduce_param(
		t,
		`package test

f :: proc(a: int = 1) -> int {
	return {*}10
}

main :: proc() {
	b := f()
}
`,
	)
}

@(test)
action_introduce_param_avoids_constant_in_other_file :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

grow :: proc(x: int) -> int {
	return x * {*}2
}

main :: proc() {
	a := grow(1)
}
`,
		files = {{name = "values.odin", source = `package test

value :: 5
`}},
		config = {enable_code_action_introduce_param = true},
	}

	test.expect_action_applied_files(
		t,
		&source,
		INTRODUCE_PARAM_ACTION,
		{
			{
				"main.odin",
				`package test

grow :: proc(x: int, value2: int) -> int {
	return x * value2
}

main :: proc() {
	a := grow(1, 2)
}
`,
			},
		},
	)
}

// The action edits one declaration, so a procedure with a platform variant gets no new parameter.
@(test)
action_introduce_param_skips_platform_variant :: proc(t: ^testing.T) {
	expect_no_introduce_param(
		t,
		`#+build !windows
package test

grow :: proc(x: int) -> int {
	return x * {*}2
}

main :: proc() {
	a := grow(1)
}
`,
		{{"grow_windows.odin", "#+build windows\npackage test\n\ngrow :: proc(x: int) -> int {\n\treturn x * 2\n}\n"}},
	)
}

@(test)
action_introduce_param_cursor_offers_each_width :: proc(t: ^testing.T) {
	main := `package test

grow :: proc(x: int) -> int {
	return x * (2 + {*}3)
}

main :: proc() {
	a := grow(1)
}
`
	listed := test.Source {
		main = main,
		config = {enable_code_action_introduce_param = true},
	}
	test.expect_action(t, &listed, {"Introduce parameter (3)", "Introduce parameter (2 + 3)"})
	missing := test.Source {
		main = main,
		config = {enable_code_action_introduce_param = true},
	}
	test.expect_action_missing(t, &missing, "Introduce parameter ((2 + 3))")

	expect_introduce_param(
		t,
		main,
		`package test

grow :: proc(x: int, value: int) -> int {
	return x * (value)
}

main :: proc() {
	a := grow(1, 2 + 3)
}
`,
		"Introduce parameter (2 + 3)",
	)
}

// A selected type, procedure or package is no value: `len` as a parameter would shadow the builtin in every call.
@(test)
action_introduce_param_refused_for_non_values :: proc(t: ^testing.T) {
	cases := []string {
		`package test

grow :: proc(xs: []int) -> int {
	return {[len]}(xs)
}

main :: proc() {
	a := grow(nil)
}
`,
		`package test

Meters :: distinct f32

grow :: proc(x: f32) -> Meters {
	return {[Meters]}(x)
}

main :: proc() {
	a := grow(1)
}
`,
		`package test

helper :: proc(x: int) -> int {
	return x
}

twice :: proc{helper}

grow :: proc(x: int) -> int {
	return {[helper]}(x)
}

main :: proc() {
	a := grow(1)
}
`,
		`package test

grow :: proc(x: int) -> int {
	return {[twice]}(x)
}

helper :: proc(x: int) -> int {
	return x
}

twice :: proc{helper}

main :: proc() {
	a := grow(1)
}
`,
		// An argument the resolver cannot type leaves the group call ambiguous, as `copy(dst, slice.reinterpret(…))`.
		`package test

pick_int :: proc(a, b: int) -> int {
	return a
}

pick_str :: proc(a, b: string) -> string {
	return a
}

pick :: proc{pick_int, pick_str}

grow :: proc(x: int) {
	{[pick]}(x, missing)
}

main :: proc() {
	grow(1)
}
`,
	}
	for main in cases {
		expect_no_introduce_param(t, main)
	}

	source := test.Source {
		main = `package test

import "util"

grow :: proc(x: int) -> int {
	return {[util]}.twice(x)
}

main :: proc() {
	a := grow(1)
}
`,
		packages = {{pkg = "util", source = `package util
twice :: proc(x: int) -> int { return x * 2 }
`}},
		config = {enable_code_action_introduce_param = true},
	}
	test.expect_action_missing(t, &source, INTRODUCE_PARAM_ACTION)
}

@(test)
action_introduce_param_named_constant :: proc(t: ^testing.T) {
	expect_introduce_param(
		t,
		`package test

LIMIT :: 4

grow :: proc(x: int) -> int {
	return x * {[LIMIT]}
}

main :: proc() {
	a := grow(1)
}
`,
		`package test

LIMIT :: 4

grow :: proc(x: int, value: int) -> int {
	return x * value
}

main :: proc() {
	a := grow(1, LIMIT)
}
`,
	)
}
