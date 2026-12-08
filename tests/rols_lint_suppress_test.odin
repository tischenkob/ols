package tests

import "core:testing"

import test "src:testing"

@(private = "file")
suppress_source :: proc(body: string, suppression := true) -> test.Source {
	return test.Source {
		main = body,
		config = {
			enable_lint_self_assignment = true,
			enable_lint_float_equality = true,
			enable_lint_suppression = suppression,
		},
	}
}

@(test)
lint_suppress_same_line :: proc(t: ^testing.T) {
	source := suppress_source(`package test

f :: proc() {
	x := 1
	x = x // ols:ignore self-assignment
	_ = x
}
`)
	test.expect_lint_diagnostics(t, &source, {})
}

@(test)
lint_suppress_line_above :: proc(t: ^testing.T) {
	source := suppress_source(`package test

f :: proc() {
	x := 1
	// ols:ignore self-assignment
	x = x
	x = x
}
`)
	test.expect_lint_diagnostics(t, &source, {{6, "self-assignment"}})
}

@(test)
lint_suppress_two_codes :: proc(t: ^testing.T) {
	source := suppress_source(
		`package test

f :: proc(y: f32) -> bool {
	x := 1
	// ols:ignore float-equality,self-assignment
	x = x; ok := y == 0.5
	return ok
}
`,
	)
	test.expect_lint_diagnostics(t, &source, {})
}

@(test)
lint_suppress_other_code :: proc(t: ^testing.T) {
	source := suppress_source(`package test

f :: proc() {
	x := 1
	x = x // ols:ignore float-equality
}
`)
	test.expect_lint_diagnostics(t, &source, {{4, "self-assignment"}})
}

@(test)
lint_suppress_without_code :: proc(t: ^testing.T) {
	source := suppress_source(`package test

f :: proc() {
	x := 1
	// ols:ignore
	x = x
	x = x // ols:ignore
}
`)
	test.expect_lint_diagnostics(t, &source, {{5, "self-assignment"}, {6, "self-assignment"}})
}

@(test)
lint_suppress_with_reason :: proc(t: ^testing.T) {
	source := suppress_source(
		`package test

f :: proc() {
	x := 1
	x = x // ols:ignore self-assignment the generated code needs it, see #12
	// ols:ignore	self-assignment	tab-separated reason
	x = x
}
`,
	)
	test.expect_lint_diagnostics(t, &source, {})
}

// A trailing comment belongs to its own line, never to the next one.
@(test)
lint_suppress_trailing_comment_above :: proc(t: ^testing.T) {
	source := suppress_source(`package test

f :: proc() {
	x := 1 // ols:ignore self-assignment
	x = x
}
`)
	test.expect_lint_diagnostics(t, &source, {{4, "self-assignment"}})
}

@(test)
lint_suppress_inside_string :: proc(t: ^testing.T) {
	source := suppress_source(
		`package test

f :: proc() {
	x := 1
	s := "// ols:ignore self-assignment"; x = x
	_ = s
}
`,
	)
	test.expect_lint_diagnostics(t, &source, {{4, "self-assignment"}})
}

@(test)
lint_suppress_flag_off :: proc(t: ^testing.T) {
	source := suppress_source(
		`package test

f :: proc() {
	x := 1
	x = x // ols:ignore self-assignment
}
`,
		suppression = false,
	)
	test.expect_lint_diagnostics(t, &source, {{4, "self-assignment"}})
}

@(test)
lint_suppress_unused_import :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

import "a" // ols:ignore Unused
// ols:ignore Unused
import "b"
import "c"

main :: proc() {}
`,
		packages = {
			{pkg = "a", source = "package a\n"},
			{pkg = "b", source = "package b\n"},
			{pkg = "c", source = "package c\n"},
		},
		config = {enable_diagnostics = true, enable_unused_imports_reporting = true, enable_lint_suppression = true},
	}
	test.expect_unused_import_lines(t, &source, {5})
}

@(test)
lint_suppress_unused_declaration :: proc(t: ^testing.T) {
	source := test.Source {
		config = {enable_lint_unused_declaration = true, enable_lint_suppression = true},
		main = `package test

@(private)
// ols:ignore unused-declaration kept for the debugger
helper :: proc() {}

@(private)
LIMIT :: 10 // ols:ignore unused-declaration

@(private)
other :: proc() {}

main :: proc() {}
`,
	}
	test.expect_unused_declarations(t, &source, {{"main.odin", 10}})
}
