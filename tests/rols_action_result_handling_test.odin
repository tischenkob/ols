package tests

import "core:testing"

import test "src:testing"

OR_RETURN_ACTION :: "Add or_return"
OR_ELSE_ACTION :: "Add or_else"
HANDLE_IF_ACTION :: "Handle result with if"
DISCARD_ACTION :: "Discard result"

expect_result_action :: proc(t: ^testing.T, action, main, expected: string) {
	source := test.Source {
		main = main,
		config = {enable_code_action_result_handling = true},
	}
	test.expect_action_applied(t, &source, action, expected)
}

expect_no_result_action :: proc(t: ^testing.T, action, main: string, enabled := true) {
	source := test.Source {
		main = main,
		config = {enable_code_action_result_handling = enabled},
	}
	test.expect_action_missing(t, &source, action)
}

@(test)
result_or_return_value :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		OR_RETURN_ACTION,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() -> bool {
	x := f({*})
	return x > 0
}
`,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() -> bool {
	x := f() or_return
	return x > 0
}
`,
	)
}

@(test)
result_or_return_statement :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		OR_RETURN_ACTION,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() -> bool {
	f({*})
	return true
}
`,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() -> bool {
	f() or_return
	return true
}
`,
	)
}

@(test)
result_or_return_error :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		OR_RETURN_ACTION,
		`package test

My_Error :: enum { None, Bad }

f :: proc() -> (int, My_Error) { return 1, .None }

main :: proc() -> My_Error {
	x := f({*})
	return nil
}
`,
		`package test

My_Error :: enum { None, Bad }

f :: proc() -> (int, My_Error) { return 1, .None }

main :: proc() -> My_Error {
	x := f() or_return
	return nil
}
`,
	)
}

@(test)
result_or_return_union :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		OR_RETURN_ACTION,
		`package test

Parse_Error :: enum { None, Bad }
Error :: union { Parse_Error, Allocator_Error }

f :: proc() -> (int, Parse_Error) { return 1, .None }

main :: proc() -> Error {
	x := f({*})
	return nil
}
`,
		`package test

Parse_Error :: enum { None, Bad }
Error :: union { Parse_Error, Allocator_Error }

f :: proc() -> (int, Parse_Error) { return 1, .None }

main :: proc() -> Error {
	x := f() or_return
	return nil
}
`,
	)
}

@(test)
result_or_return_no_results :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		OR_RETURN_ACTION,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() {
	x := f({*})
}
`,
	)
}

@(test)
result_or_return_mismatch :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		OR_RETURN_ACTION,
		`package test

My_Error :: enum { None, Bad }

f :: proc() -> (int, bool) { return 1, true }

main :: proc() -> My_Error {
	x := f({*})
	return nil
}
`,
	)
}

@(test)
result_or_return_already :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		OR_RETURN_ACTION,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() -> bool {
	x := f({*}) or_return
	return x > 0
}
`,
	)
}

@(test)
result_or_else_int :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		OR_ELSE_ACTION,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() {
	x := f({*})
}
`,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() {
	x := f() or_else 0
}
`,
	)
}

@(test)
result_or_else_struct :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		OR_ELSE_ACTION,
		`package test

Point :: struct { x, y: int }

f :: proc() -> (Point, bool) { return {}, true }

main :: proc() {
	p := f({*})
}
`,
		`package test

Point :: struct { x, y: int }

f :: proc() -> (Point, bool) { return {}, true }

main :: proc() {
	p := f() or_else {}
}
`,
	)
}

@(test)
result_or_else_three_results :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		OR_ELSE_ACTION,
		`package test

f :: proc() -> (int, int, bool) { return 1, 2, true }

main :: proc() {
	a, b := f({*})
}
`,
	)
}

@(test)
result_or_else_statement :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		OR_ELSE_ACTION,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() {
	f({*})
}
`,
	)
}

@(test)
result_if_bool_bare_return :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		HANDLE_IF_ACTION,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() {
	x := f({*})
}
`,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() {
	x, ok := f()
	if !ok {
		return
	}
}
`,
	)
}

@(test)
result_if_bool_zeros :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		HANDLE_IF_ACTION,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() -> (int, bool) {
	x := f({*})
	return x, true
}
`,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() -> (int, bool) {
	x, ok := f()
	if !ok {
		return 0, false
	}
	return x, true
}
`,
	)
}

@(test)
result_if_error_propagates :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		HANDLE_IF_ACTION,
		`package test

My_Error :: enum { None, Bad }

f :: proc() -> (string, My_Error) { return "", .None }

main :: proc() -> My_Error {
	s := f({*})
	return nil
}
`,
		`package test

My_Error :: enum { None, Bad }

f :: proc() -> (string, My_Error) { return "", .None }

main :: proc() -> My_Error {
	s, err := f()
	if err != nil {
		return err
	}
	return nil
}
`,
	)
}

@(test)
result_if_error_other_results :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		HANDLE_IF_ACTION,
		`package test

My_Error :: enum { None, Bad }

f :: proc() -> (string, My_Error) { return "", .None }

main :: proc() -> (string, bool) {
	s := f({*})
	return s, true
}
`,
		`package test

My_Error :: enum { None, Bad }

f :: proc() -> (string, My_Error) { return "", .None }

main :: proc() -> (string, bool) {
	s, err := f()
	if err != nil {
		return "", false
	}
	return s, true
}
`,
	)
}

@(test)
result_if_name_collision :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		HANDLE_IF_ACTION,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() {
	ok := true
	x := f({*})
}
`,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() {
	ok := true
	x, ok2 := f()
	if !ok2 {
		return
	}
}
`,
	)
}

@(test)
result_if_not_decl :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		HANDLE_IF_ACTION,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() {
	x, y := f({*})
}
`,
	)
}

@(test)
result_discard_one :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		DISCARD_ACTION,
		`package test

f :: proc() -> int { return 1 }

main :: proc() {
	f({*})
}
`,
		`package test

f :: proc() -> int { return 1 }

main :: proc() {
	_ = f()
}
`,
	)
}

@(test)
result_discard_two :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		DISCARD_ACTION,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() {
	f({*})
}
`,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() {
	_, _ = f()
}
`,
	)
}

@(test)
result_discard_no_results :: proc(t: ^testing.T) {
	expect_no_result_action(t, DISCARD_ACTION, `package test

f :: proc() {}

main :: proc() {
	f({*})
}
`)
}

@(test)
result_handling_disabled :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		DISCARD_ACTION,
		`package test

f :: proc() -> int { return 1 }

main :: proc() {
	f({*})
}
`,
		enabled = false,
	)
}

@(test)
result_or_return_single_result_statement :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		OR_RETURN_ACTION,
		`package test

f :: proc() -> bool { return true }

main :: proc() -> bool {
	f({*})
	return true
}
`,
		`package test

f :: proc() -> bool { return true }

main :: proc() -> bool {
	f() or_return
	return true
}
`,
	)
}

@(test)
result_or_return_single_result_value :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		OR_RETURN_ACTION,
		`package test

f :: proc() -> bool { return true }

main :: proc() -> bool {
	x := f({*})
	return x
}
`,
	)
}

@(test)
result_if_single_result :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		HANDLE_IF_ACTION,
		`package test

f :: proc() -> bool { return true }

main :: proc() -> bool {
	x := f({*})
	return x
}
`,
	)
}

@(test)
result_discard_already_assigned :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		DISCARD_ACTION,
		`package test

f :: proc() -> int { return 1 }

main :: proc() {
	x := f({*})
}
`,
	)
}

@(test)
result_optional_ok :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		OR_ELSE_ACTION,
		`package test

f :: proc() -> (int, bool) #optional_ok { return 1, true }

main :: proc() {
	x := f({*})
}
`,
		`package test

f :: proc() -> (int, bool) #optional_ok { return 1, true }

main :: proc() {
	x := f() or_else 0
}
`,
	)
}

@(test)
result_optional_allocator_error :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		HANDLE_IF_ACTION,
		`package test

Allocator_Error :: enum { None, Out_Of_Memory }

f :: proc() -> ([]int, Allocator_Error) #optional_allocator_error { return nil, .None }

main :: proc() {
	s := f({*})
}
`,
		`package test

Allocator_Error :: enum { None, Out_Of_Memory }

f :: proc() -> ([]int, Allocator_Error) #optional_allocator_error { return nil, .None }

main :: proc() {
	s, err := f()
	if err != nil {
		return
	}
}
`,
	)
}

@(test)
result_in_expression :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		HANDLE_IF_ACTION,
		`package test

f :: proc() -> (int, bool) { return 1, true }
g :: proc(x: int) {}

main :: proc() {
	g(f({*}))
}
`,
	)
	expect_no_result_action(
		t,
		DISCARD_ACTION,
		`package test

f :: proc() -> (int, bool) { return 1, true }
g :: proc(x: int) {}

main :: proc() {
	g(f({*}))
}
`,
	)
}

@(test)
result_no_error_like_result :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		OR_ELSE_ACTION,
		`package test

f :: proc() -> (int, int) { return 1, 2 }

main :: proc() {
	x := f({*})
}
`,
	)
}

@(test)
result_or_else_maybe :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		OR_ELSE_ACTION,
		`package test

Maybe :: union($T: typeid) { T }

f :: proc() -> (Maybe(int), bool) { return nil, true }

main :: proc() {
	x := f({*})
}
`,
		`package test

Maybe :: union($T: typeid) { T }

f :: proc() -> (Maybe(int), bool) { return nil, true }

main :: proc() {
	x := f() or_else {}
}
`,
	)
}

@(test)
result_or_return_then_expand :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

My_Error :: enum { None, Bad }

f :: proc() -> (int, My_Error) { return 1, .None }

main :: proc() -> (int, My_Error) {
	x := f({*})
	return x, nil
}
`,
		config = {enable_code_action_result_handling = true, enable_code_action_expand = true},
	}
	test.expect_action_chain(
		t,
		&source,
		{OR_RETURN_ACTION, "Expand or_return"},
		`package test

My_Error :: enum { None, Bad }

f :: proc() -> (int, My_Error) { return 1, .None }

main :: proc() -> (int, My_Error) {
	x, err := f()
	if err != nil {
		return 0, err
	}
	return x, nil
}
`,
	)
}

@(test)
result_or_return_binds_ok :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		OR_RETURN_ACTION,
		`package test

make_it :: proc() -> (int, bool) { return 1, true }

use :: proc() -> (n: int, ok: bool) {
	v, vok := make_{*}it()
	if !vok { return 0, false }
	return v, true
}
`,
	)
}

@(test)
result_or_else_binds_ok :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		OR_ELSE_ACTION,
		`package test

make_it :: proc() -> (int, bool) { return 1, true }

use :: proc() -> int {
	v, vok := make_{*}it()
	if !vok { return 0 }
	return v
}
`,
	)
}

@(test)
result_or_return_assign_binds_ok :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		OR_RETURN_ACTION,
		`package test

make_it :: proc() -> (int, bool) { return 1, true }

use :: proc() -> (n: int, ok: bool) {
	v: int
	vok: bool
	v, vok = make_{*}it()
	if !vok { return 0, false }
	return v, true
}
`,
	)
}

@(test)
result_or_return_parenthesized_binds_ok :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		OR_RETURN_ACTION,
		`package test

make_it :: proc() -> (int, bool) { return 1, true }

use :: proc() -> (n: int, ok: bool) {
	v, vok := (make_{*}it())
	if !vok { return 0, false }
	return v, true
}
`,
	)
}

@(test)
result_or_else_several_values :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		OR_ELSE_ACTION,
		`package test

make_it :: proc() -> (int, bool) { return 1, true }

use :: proc() -> int {
	a, b := make_{*}it(), 2
	return a + b
}
`,
		`package test

make_it :: proc() -> (int, bool) { return 1, true }

use :: proc() -> int {
	a, b := make_it() or_else 0, 2
	return a + b
}
`,
	)
}

// Odin converts between boolean types within or_return.
@(test)
result_or_return_b32_through_bool :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		OR_RETURN_ACTION,
		`package test

f :: proc() -> (int, b32) { return 1, true }

main :: proc() -> bool {
	x := f({*})
	return x > 0
}
`,
		`package test

f :: proc() -> (int, b32) { return 1, true }

main :: proc() -> bool {
	x := f() or_return
	return x > 0
}
`,
	)
}

@(test)
result_discard_parenthesized_statement :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		DISCARD_ACTION,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() {
	(f({*}))
}
`,
	)
}

@(test)
result_if_parenthesized_value :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		HANDLE_IF_ACTION,
		`package test

f :: proc() -> (int, bool) { return 1, true }

main :: proc() {
	x := (f({*}))
	_ = x
}
`,
	)
}

@(test)
result_or_return_distinct_bool :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		OR_RETURN_ACTION,
		`package test

My_Ok :: distinct bool

f :: proc() -> (int, My_Ok) { return 1, true }

main :: proc() -> My_Ok {
	x := f({*})
	return x > 0
}
`,
		`package test

My_Ok :: distinct bool

f :: proc() -> (int, My_Ok) { return 1, true }

main :: proc() -> My_Ok {
	x := f() or_return
	return x > 0
}
`,
	)
}

// A boolean result has nothing to pass through a procedure that returns no boolean.
@(test)
result_or_return_bool_through_slice :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		OR_RETURN_ACTION,
		`package test

f :: proc() -> (int, distinct bool) { return 1, true }

main :: proc() -> []int {
	x := f({*})
	return nil
}
`,
	)
}

// The callee's file names the boolean type through an import that the caller's file lacks.
@(test)
result_if_bool_type_imported_by_callee_file_only :: proc(t: ^testing.T) {
	files := make([]test.File, 1, context.temp_allocator)
	files[0] = {"b.odin", `package test

import o "okp"

f :: proc() -> (int, o.My_Ok) { return 1, true }
`}
	source := test.Source {
		main = `package test

main :: proc() {
	x := f({*})
}
`,
		files = files,
		packages = {{pkg = "okp", source = "package okp\n\nMy_Ok :: distinct bool\n"}},
		config = {enable_code_action_result_handling = true},
	}
	test.expect_action_applied(
		t,
		&source,
		HANDLE_IF_ACTION,
		`package test

main :: proc() {
	x, ok := f()
	if !ok {
		return
	}
}
`,
	)
}

// The caller's file imports another package as o, whose My_Ok is a boolean. The callee's My_Ok is not.
@(test)
result_if_not_bool_through_caller_import_of_same_name :: proc(t: ^testing.T) {
	files := make([]test.File, 1, context.temp_allocator)
	files[0] = {"b.odin", `package test

import o "okp"

f :: proc() -> (int, o.My_Ok) { return 1, 1 }
`}
	source := test.Source {
		main = `package test

import o "boolp"

main :: proc() {
	x := f({*})
	_ = o.My_Ok(true)
}
`,
		files = files,
		packages = {
			{pkg = "okp", source = "package okp\n\nMy_Ok :: distinct int\n"},
			{pkg = "boolp", source = "package boolp\n\nMy_Ok :: distinct bool\n"},
		},
		config = {enable_code_action_result_handling = true},
	}
	test.expect_action_missing(t, &source, HANDLE_IF_ACTION)
}

// `return g() or_return` would pass on one value where the procedure returns two.
@(test)
result_or_return_return_passes_every_value :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		OR_RETURN_ACTION,
		`package test

Error :: enum { None, Bad }

g :: proc() -> (int, Error) { return 1, .None }

f :: proc() -> (n: int, err: Error) {
	return g({*})
}
`,
	)
}

@(test)
result_or_else_return_passes_every_value :: proc(t: ^testing.T) {
	expect_no_result_action(
		t,
		OR_ELSE_ACTION,
		`package test

Error :: enum { None, Bad }

g :: proc() -> (int, Error) { return 1, .None }

f :: proc() -> (n: int, err: Error) {
	return g({*})
}
`,
	)
}

@(test)
result_or_else_return_one_value :: proc(t: ^testing.T) {
	expect_result_action(
		t,
		OR_ELSE_ACTION,
		`package test

Error :: enum { None, Bad }

g :: proc() -> (int, Error) { return 1, .None }

f :: proc() -> int {
	return g({*})
}
`,
		`package test

Error :: enum { None, Bad }

g :: proc() -> (int, Error) { return 1, .None }

f :: proc() -> int {
	return g() or_else 0
}
`,
	)
}
