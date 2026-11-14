package tests

import "core:testing"

import "src:common"

import test "src:testing"

// Line 7 picks push_back, line 8 picks push_back_elems.
@(private = "file")
overload_source :: proc(cursor_line: int, cursor: string) -> string {
	lines := [?]string {
		"package test",
		"\t\tpush_back :: proc(arr: ^[dynamic]int, val: int) {}",
		"\t\tpush_back_elems :: proc(arr: ^[dynamic]int, vals: ..int) {}",
		"\t\tappend :: proc{push_back, push_back_elems}",
		"",
		"\t\tmain :: proc() {",
		"\t\t\tarr: [dynamic]int",
		"\t\t\tappend(&arr, 1)",
		"\t\t\tappend(&arr, 1, 2)",
		"\t\t\tpush_back(&arr, 3)",
		"\t\t}",
	}
	lines[cursor_line] = cursor
	return join_lines(lines[:])
}

@(private = "file")
join_lines :: proc(lines: []string) -> string {
	out: [dynamic]u8
	out.allocator = context.temp_allocator
	for line in lines {
		append(&out, line)
		append(&out, '\n')
	}
	return string(out[:])
}

@(private = "file")
push_back_uses := []common.Location {
	{range = {start = {line = 1, character = 2}, end = {line = 1, character = 11}}},
	{range = {start = {line = 3, character = 17}, end = {line = 3, character = 26}}},
	{range = {start = {line = 7, character = 3}, end = {line = 7, character = 9}}},
	{range = {start = {line = 9, character = 3}, end = {line = 9, character = 12}}},
}

@(private = "file")
append_uses := []common.Location {
	{range = {start = {line = 3, character = 2}, end = {line = 3, character = 8}}},
	{range = {start = {line = 7, character = 3}, end = {line = 7, character = 9}}},
	{range = {start = {line = 8, character = 3}, end = {line = 8, character = 9}}},
}

@(test)
overload_references_from_group_call :: proc(t: ^testing.T) {
	source := test.Source {
		main   = overload_source(7, "\t\t\tapp{*}end(&arr, 1)"),
		config = {enable_overload_resolution = true},
	}
	test.expect_reference_locations(t, &source, push_back_uses)
}

@(test)
overload_references_from_overload_declaration :: proc(t: ^testing.T) {
	source := test.Source {
		main   = overload_source(1, "\t\tpush_b{*}ack :: proc(arr: ^[dynamic]int, val: int) {}"),
		config = {enable_overload_resolution = true},
	}
	test.expect_reference_locations(t, &source, push_back_uses)
}

@(test)
overload_references_from_group_declaration :: proc(t: ^testing.T) {
	source := test.Source {
		main   = overload_source(3, "\t\tapp{*}end :: proc{push_back, push_back_elems}"),
		config = {enable_overload_resolution = true},
	}
	test.expect_reference_locations(t, &source, append_uses)
}

@(test)
overload_references_off_keeps_group :: proc(t: ^testing.T) {
	source := test.Source {
		main = overload_source(7, "\t\t\tapp{*}end(&arr, 1)"),
	}
	test.expect_reference_locations(t, &source, append_uses)
}
