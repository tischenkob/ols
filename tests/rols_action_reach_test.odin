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
	source := reach(`package test

f :: proc(a: int) -> int {
	if a > 0 {<{ >}// positive
		return 1
	}
	return 0
}
`)
	test.expect_action_reach(t, &source, "Invert if")
}

@(test)
rols_reach_invert_if_do_line_end :: proc(t: ^testing.T) {
	source := reach(`package test

f :: proc(a: int) -> int {
	if a > 0 do return 1{<>}
	return 0
}
`)
	test.expect_action_reach(t, &source, "Invert if")
}

@(test)
rols_reach_helix_line_break :: proc(t: ^testing.T) {
	// Helix sends a cursor at the end of a line as a one-character range over the line break.
	source := reach("package test\n\nf :: proc(a: int) -> int {\n\tif a > 0 {{[\n]}\t\treturn 1\n\t}\n\treturn 0\n}\n")
	test.expect_action(t, &source, {"Invert if"})
	source = reach("package test\n\nf :: proc(a: int) -> int {{[\n]}\treturn a\n}\n")
	test.expect_action(t, &source, {"Add @(private)"})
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
	source = reach("package test\n\n{<f :: proc(a: int) -> int {>}\n\treturn a\n}\n")
	test.expect_action_reach(t, &source, "Add doc comment")
	test.expect_action_reach(t, &source, "Add #force_inline")
	source.config.client_create_file_support = true
	test.expect_action_reach(t, &source, "Move to new file f.odin")
	source = reach("package test\n\n{<@(private) f :: proc(a: int) -> int {>}\n\treturn a\n}\n")
	test.expect_action_reach(t, &source, "Remove @(private)")
}

@(test)
rols_reach_proc_group_header :: proc(t: ^testing.T) {
	source := reach(`package test

{<draw_int :: proc(v: int) {>}
}

draw_str :: proc(s: string) {}
`)
	test.expect_action_reach(t, &source, "Make group draw")
}

@(test)
rols_reach_struct_header :: proc(t: ^testing.T) {
	source := reach(`package test

{<Foo :: struct {>}
	items: [dynamic]int,
}
`)
	test.expect_action_reach(t, &source, "Generate destroy_foo")
	test.expect_action_reach(t, &source, "Add doc comment")
}

@(test)
rols_reach_proc_header_open_brace :: proc(t: ^testing.T) {
	source := reach(`package test

f :: proc(a: int) -> int {<{>}
	return a
}
`)
	test.expect_action_reach(t, &source, "Add @(private)")
	test.expect_action_reach(t, &source, "Add doc comment")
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
	source = reach("package test\n\nLIMIT :: 10{< >}// the limit\n\ng :: proc() -> int {\n\treturn LIMIT\n}\n")
	test.expect_action_reach(t, &source, "Add @(private)")
	source = reach("package test\n\nLIMIT :: {<10>}\n\ng :: proc() -> int {\n\treturn LIMIT\n}\n")
	test.expect_action_reach(t, &source, "Add @(private)")
	test.expect_action_reach(t, &source, "Add doc comment")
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
	source = reach("package test\n\nColor :: enum {\n\tRed,\n\tGreen,\n}\n\nf :: proc(c: Color) {\n\t{<#partial >}switch c {\n\tcase .Red:\n\t}\n}\n")
	test.expect_action_reach(t, &source, "populate remaining switch cases")
	source = reach("package test\n\nColor :: enum {\n\tRed,\n\tGreen,\n}\n\nf :: proc(c: Color) {\n\t{[#partial]} switch c {\n\tcase .Red:\n\t}\n}\n")
	test.expect_action(t, &source, {"populate remaining switch cases"})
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
	// The fix inserts at the closing paren, and the diagnostic covers the whole call.
	source = reach("package test\n\nf :: proc() {\n\tp := new(int, context.temp_allocator)\n\t{<free(p)>}\n}\n")
	test.expect_action_reach(t, &source, "Free with context.temp_allocator")
	source = reach(
		"package test\n\nf :: proc() {\n\ts := make([]int, 4, context.temp_allocator)\n\t{<delete(s)>}\n}\n",
	)
	test.expect_action_reach(t, &source, "Free with context.temp_allocator")
	// The fix replaces the allocator argument only.
	source = reach(
		"package test\n\nf :: proc() {\n\tp := new(int, context.temp_allocator)\n\t{<free(p, context.allocator)>}\n}\n",
	)
	test.expect_action_reach(t, &source, "Free with context.temp_allocator")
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

@(test)
rols_reach_selected_word :: proc(t: ^testing.T) {
	// A double-click selects one word, which counts as a cursor at its start for the cursor actions.
	source := reach(`package test

P :: struct {
	px, py: int,
}

f :: proc() -> int {
	p: P
	return p.{[px]} + p.py
}
`)
	test.expect_action(t, &source, {"Lift using p"})
}

@(test)
rols_reach_selected_last_word :: proc(t: ^testing.T) {
	// The last word of a line, selected, offers what the cursor after it offers.
	source := reach("package test\n\nf :: proc(a: int) {\n\tif a > 0 do {[return]}\n\tg()\n}\n\ng :: proc() {}\n")
	test.expect_action(t, &source, {"Invert if"})
}
