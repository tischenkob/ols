package tests

import "core:fmt"
import "core:odin/ast"
import "core:odin/parser"
import "core:testing"

import "src:common"
import "src:server"

import test "src:testing"

// The shape of `slice.sort_by` since Odin dev-2026-12: a constant comparator picks the `$` member at -o:speed.
@(private = "file")
group_packages :: proc(gate: string) -> []test.Package {
	packages := make([dynamic]test.Package, context.temp_allocator)
	append(
		&packages,
		test.Package {
			pkg = "sorts",
			source = fmt.tprintf(
				`package sorts

by :: proc{{
	by_runtime,
	by_constant%s,
}}

by_runtime :: proc(data: $T/[]$E, less: proc(i, j: E) -> bool) {{}}

by_constant :: proc(data: $T/[]$E, $less: proc(i, j: E) -> bool) {{}}
`,
				gate,
			),
		},
	)
	return packages[:]
}

@(private = "file")
SPEED_GATE :: " where ODIN_OPTIMIZATION_MODE >= .Speed"

@(private = "file")
LITERAL :: "sorts.b{*}y(xs, proc(i, j: int) -> bool {return i < j})"

@(private = "file")
NAMED :: "sorts.b{*}y(xs, less)"

@(private = "file")
VARIABLE :: "sorts.b{*}y(xs, chosen)"

// 7 is the line of by_runtime and 9 the line of by_constant.
@(private = "file")
expect_member :: proc(t: ^testing.T, gate, call: string, line: int, loc := #caller_location) {
	source := test.Source {
		main = fmt.tprintf(
			"package test\n\nimport \"sorts\"\n\nless :: proc(i, j: int) -> bool {{\n\treturn i < j\n}}\n\nmain :: proc() {{\n\txs: []int\n\tchosen := less\n\t%s\n}}\n",
			call,
		),
		packages = group_packages(gate),
		config = {enable_overload_resolution = true},
	}
	length := len("by_runtime") if line == 7 else len("by_constant")
	locations := []common.Location {
		{range = {start = {line = line, character = 0}, end = {line = line, character = length}}},
	}
	test.expect_definition_locations(t, &source, locations)
}

// odin checks with -o:minimal unless told otherwise.
@(test)
group_gate_drops_a_member_below_its_mode :: proc(t: ^testing.T) {
	expect_member(t, SPEED_GATE, LITERAL, 7)
	expect_member(t, SPEED_GATE, NAMED, 7)
	expect_member(t, SPEED_GATE, VARIABLE, 7)
}

// A comparator that is no constant takes the plain member.
@(test)
group_constant_member_needs_a_constant :: proc(t: ^testing.T) {
	expect_member(t, "", VARIABLE, 7)
	expect_member(t, "", NAMED, 9)
	expect_member(t, "", LITERAL, 9)
	expect_member(t, " where ODIN_OPTIMIZATION_MODE >= .Minimal", LITERAL, 9)
}

@(test)
group_gate_folds_the_mode_and_keeps_the_unknown :: proc(t: ^testing.T) {
	Case :: struct {
		gate, args: string,
		off:        bool,
	}
	cases := []Case {
		{"ODIN_OPTIMIZATION_MODE >= .Speed", "", true},
		{"ODIN_OPTIMIZATION_MODE >= .Speed", "-vet -o:size", true},
		{"ODIN_OPTIMIZATION_MODE >= .Speed", "-vet -o:speed", false},
		{"ODIN_OPTIMIZATION_MODE >= .Speed", "-o:aggressive", false},
		{"ODIN_OPTIMIZATION_MODE == .Minimal", "", false},
		{"ODIN_OPTIMIZATION_MODE == .Minimal", "-o:none", true},
		{"ODIN_OPTIMIZATION_MODE >= .Speed", "-o:bogus", false},
		{"!(.Speed <= ODIN_OPTIMIZATION_MODE)", "", false},
		{"!(.Speed <= ODIN_OPTIMIZATION_MODE)", "-o:speed", true},
		{"ODIN_OPTIMIZATION_MODE >= .Speed && SOMETHING", "", true},
		{"ODIN_OPTIMIZATION_MODE >= .Speed && SOMETHING", "-o:speed", false},
		{"ODIN_OPTIMIZATION_MODE >= .Speed || SOMETHING", "", false},
		{"SOMETHING", "", false},
	}
	for c in cases {
		file := ast.File {
			src      = fmt.tprintf("package p\nG :: proc{{a where %s}}\n", c.gate),
			fullpath = "gate.odin",
		}
		p := parser.default_parser()
		context.allocator = context.temp_allocator
		if !testing.expect(t, parser.parse_file(&p, &file)) do continue
		group := file.decls[0].derived.(^ast.Value_Decl).values[0].derived.(^ast.Proc_Group)
		gate := group.args[0].derived.(^ast.Binary_Expr)
		testing.expectf(
			t,
			server.group_member_is_gated_off(gate.right, c.args) == c.off,
			"%q with %q: expected off=%v",
			c.gate,
			c.args,
			c.off,
		)
	}
}

// Signature help lists only the members that the build has.
@(test)
group_gate_applies_to_signature_help :: proc(t: ^testing.T) {
	source := test.Source {
		main     = "package test\n\nimport \"sorts\"\n\nmain :: proc() {\n\txs: []int\n\tsorts.by(xs, {*})\n}\n",
		packages = group_packages(SPEED_GATE),
	}
	test.expect_signature_labels(t, &source, {"sorts.by_runtime :: proc(data: $T/[]$E, less: proc(i, j: E) -> bool)"})
}
