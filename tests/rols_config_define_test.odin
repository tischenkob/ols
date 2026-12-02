package tests

import "core:fmt"
import "core:odin/ast"
import "core:odin/parser"
import "core:strings"
import "core:testing"

import "src:server"

import test "src:testing"

// Odin dev-2026-12 reads a -define value by the type of its `#config` default: a string takes the text verbatim, and an
// enum takes a field name.
@(test)
config_define_takes_the_type_of_its_default :: proc(t: ^testing.T) {
	Case :: struct {
		default, define: string,
		expected:        server.When_Expr,
	}
	cases := []Case {
		{`"dev"`, "true", "true"},
		{`"dev"`, "1.0", "1.0"},
		{`"dev"`, "", ""},
		{`"dev"`, `"quoted"`, `"quoted"`},
		{".Release", "Debug", "Debug"},
		{"false", "true", true},
		{"1", "0x10", 16},
	}
	for c in cases {
		file := ast.File {
			src      = fmt.tprintf("package p\nV :: #config(V, %s)\n", c.default),
			fullpath = "config.odin",
		}
		p := parser.default_parser()
		context.allocator = context.temp_allocator
		if !testing.expect(t, parser.parse_file(&p, &file)) do continue
		call := file.decls[0].derived.(^ast.Value_Decl).values[0].derived.(^ast.Call_Expr)
		defines := make(map[string]string, context.temp_allocator)
		defines["V"] = c.define
		value, ok := server.resolve_config_directive({}, call, defines)
		testing.expectf(t, ok && value == c.expected, "%s with %q: got %v, %v", c.default, c.define, value, ok)
	}
}

// Odin dev-2026-12 checks the default of a parameter in the scope of its procedure.
@(test)
poly_parameter_defaults_resolve_in_the_callee :: proc(t: ^testing.T) {
	SOURCE :: `package test

HIDDEN :: 7

scale :: proc($T: typeid, x := T(3), y: T = HIDDEN, p := proc(v: T) -> T {return v}) -> T {
	z := (T)(2)
	IN_CALLEE
}

main :: proc() {
	a := scale(f32)
	IN_MAIN
}
`
	with_uses :: proc(in_callee, in_main: string) -> string {
		source, _ := strings.replace(SOURCE, "IN_CALLEE", in_callee, 1, context.temp_allocator)
		source, _ = strings.replace(source, "IN_MAIN", in_main, 1, context.temp_allocator)
		return source
	}
	in_callee := []string{"x{*}", "y{*}", "z{*}"}
	for use in in_callee {
		source := test.Source {
			main = with_uses(use, ""),
		}
		test.expect_hover(t, &source, fmt.tprintf("test.%s: T", use[:1]))
	}
	source := test.Source {
		main = with_uses("", "a{*}"),
	}
	test.expect_hover(t, &source, "test.a: f32")
}
