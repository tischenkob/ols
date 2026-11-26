package tests

import "core:reflect"
import "core:strings"
import "core:testing"

import test "src:testing"

// Where a user puts the cursor to ask for an action: each test marks the span with `{<` … `>}`, and
// `expect_action_reach` asks at every cursor in it. Every code action is enabled, as in an editor with the defaults.
// A span that the server does not reach yet is commented out with the finding it waits for, `// gap: F<n>`, from
// the action reach fix plan.

@(private = "file")
reach :: proc(main: string) -> test.Source {
	source := test.Source {
		main = main,
	}
	for field in reflect.struct_fields_zipped(type_of(source.config)) {
		if field.type.id == bool && strings.has_prefix(field.name, "enable_code_action_") {
			(^bool)(uintptr(&source.config) + field.offset)^ = true
		}
	}
	source.config.enable_lint_allocator = true
	return source
}

@(test)
rols_reach_invert_if_header :: proc(t: ^testing.T) {
	source := reach(`package test

f :: proc(a: int) -> int {
	{<if a > 0>} {
		return 1
	}
	return 0
}
`)
	test.expect_action_reach(t, &source, "Invert if")
}

@(test)
rols_reach_invert_if_open_brace :: proc(t: ^testing.T) {
	// gap: F3, a cursor on or after the `{` that ends a header line is inside the body, not on the statement
	// source := reach(`package test
	//
	// f :: proc(a: int) -> int {
	// 	if a > 0 {<{>}
	// 		return 1
	// 	}
	// 	return 0
	// }
	// `)
	// test.expect_action_reach(t, &source, "Invert if")
}

@(test)
rols_reach_surround_statement :: proc(t: ^testing.T) {
	source := reach(`package test

g :: proc() {}

f :: proc() {
	{<g()>}
}
`)
	test.expect_action_reach(t, &source, "Surround with block")
}

@(test)
rols_reach_proc_header :: proc(t: ^testing.T) {
	source := reach(`package test

{<f :: proc(a: int) -> int >}{
	return a
}
`)
	test.expect_action_reach(t, &source, "Add @(private)")
	source = reach("package test\n\n{<f>} :: proc(a: int) -> int {\n\treturn a\n}\n")
	test.expect_action_reach(t, &source, "Add doc comment")
	// gap: F5, the doc comment and move actions are offered only on the declaration's name
	// source = reach("package test\n\n{<f :: proc(a: int) -> int {>}\n\treturn a\n}\n")
	// test.expect_action_reach(t, &source, "Add doc comment")
}

@(test)
rols_reach_proc_header_open_brace :: proc(t: ^testing.T) {
	// gap: F3
	// source := reach(`package test
	//
	// f :: proc(a: int) -> int {<{>}
	// 	return a
	// }
	// `)
	// test.expect_action_reach(t, &source, "Add @(private)")
	// test.expect_action_reach(t, &source, "Add doc comment")
}

@(test)
rols_reach_constant_declaration :: proc(t: ^testing.T) {
	source := reach(`package test

{<LIMIT :: >}10

g :: proc() -> int {
	return LIMIT
}
`)
	test.expect_action_reach(t, &source, "Add @(private)")
	// gap: F4, a cursor in the value after its first character, or at the line's end, misses the attribute actions
	// source = reach("package test\n\nLIMIT :: {<10>}\n\ng :: proc() -> int {\n\treturn LIMIT\n}\n")
	// test.expect_action_reach(t, &source, "Add @(private)")
}

@(test)
rols_reach_range_loop_header :: proc(t: ^testing.T) {
	source := reach(`package test

f :: proc(xs: []int) {
	{<for x in xs>} {
		_ = x
	}
}
`)
	test.expect_action_reach(t, &source, "Add index")
}

@(test)
rols_reach_fill_struct :: proc(t: ^testing.T) {
	source := reach(`package test

Point :: struct {
	x, y: int,
}

f :: proc() -> Point {
	return {<Point{}>}
}
`)
	test.expect_action_reach(t, &source, "Fill all fields")
}

@(test)
rols_reach_populate_switch :: proc(t: ^testing.T) {
	source := reach(
		`package test

Color :: enum {
	Red,
	Green,
}

f :: proc(c: Color) {
	#partial {<switch c>} {
	case .Red:
	}
}
`,
	)
	test.expect_action_reach(t, &source, "populate remaining switch cases")
	// gap: F6, the `#partial` of a switch misses the switch actions
	// source = reach("package test\n\nColor :: enum {\n\tRed,\n\tGreen,\n}\n\nf :: proc(c: Color) {\n\t{<#partial >}switch c {\n\tcase .Red:\n\t}\n}\n")
	// test.expect_action_reach(t, &source, "populate remaining switch cases")
}

@(test)
rols_reach_free_with_temp_argument :: proc(t: ^testing.T) {
	source := reach(`package test

f :: proc() {
	p := new(int, context.temp_allocator)
	free(p{<>})
}
`)
	test.expect_action_reach(t, &source, "Free with context.temp_allocator")
	// gap: F1, a lint fix is offered only strictly inside its diagnostic range, here the argument, so neither the
	// called name nor the start of the argument reaches it
	// source = reach("package test\n\nf :: proc() {\n\tp := new(int, context.temp_allocator)\n\t{<free(p)>}\n}\n")
	// test.expect_action_reach(t, &source, "Free with context.temp_allocator")
}

@(test)
rols_reach_array_length_marker :: proc(t: ^testing.T) {
	source := reach("package test\n\nx: int\n\nf :: proc() {\n\ts := [{<?>}]struct {\n\t\tp: rawptr,\n\t} {\n\t\t{&x},\n\t}\n\t_ = s\n}\n")
	// `s` is used after the statement, so a block would end its life and only "Surround with when" is offered.
	test.expect_action_reach(t, &source, "Surround with when")
}

@(test)
rols_reach_maybe_unwrap_marker :: proc(t: ^testing.T) {
	source := reach("package test\n\nf :: proc(v: Maybe(int)) {\n\t_ = v.{<?>}\n}\n")
	test.expect_action_reach(t, &source, "Surround with block")
}
