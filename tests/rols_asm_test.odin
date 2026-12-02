package tests

import "core:testing"

import "src:common"

import test "src:testing"

@(private = "file")
ASM_SOURCE :: `package test

@(private)
entry :: proc "c" (p: rawptr) -> uint {
	return 0
}

@(private)
n :: proc() {}

call_by_name :: asm(p: rawptr) -> (n: uint) [
	p = %rdi,
	n = %rax,
	#align_stack,
] {
	call entry
	mov n, 1
}
`

@(test)
asm_call_is_a_reference :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

ent{*}ry :: proc "c" (p: rawptr) -> uint {
	return 0
}

call_by_name :: asm(p: rawptr) -> (n: uint) [
	p = %rdi,
	n = %rax,
	#align_stack,
] {
	call entry
}
`,
	}
	locations := []common.Location {
		{range = {start = {line = 2, character = 0}, end = {line = 2, character = 5}}},
		{range = {start = {line = 11, character = 6}, end = {line = 11, character = 11}}},
	}
	test.expect_reference_locations(t, &source, locations)
}

// `entry` is used by the call, and the operand `n` is the template's result, not the procedure of that name.
@(test)
asm_call_uses_a_declaration :: proc(t: ^testing.T) {
	source := test.Source {
		main = ASM_SOURCE,
		config = {enable_lint_unused_declaration = true},
	}
	test.expect_unused_declarations(t, &source, {{"main.odin", 8}})
}
