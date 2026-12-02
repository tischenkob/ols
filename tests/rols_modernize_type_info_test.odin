package tests

import "core:testing"

import test "src:testing"

// The shape of `base:runtime` since Odin dev-2026-12, where `Type_Info.variant` holds pointers.
@(private = "file")
packages := []test.Package {
	{
		pkg = "runtime",
		source = `package runtime
Type_Info_Named :: struct {
	using header: Type_Info,
	name: string,
	base: ^Type_Info,
}
Type_Info_Slice :: struct {
	using header: Type_Info,
	elem: ^Type_Info,
}
Type_Info_Any :: struct {
	using header: Type_Info,
}
Type_Info :: struct {
	size: int,
	variant: union {
		^Type_Info_Named,
		^Type_Info_Slice,
		^Type_Info_Any,
	},
}
type_info_base :: proc(info: ^Type_Info) -> ^Type_Info { return info }
`,
	},
}

@(private = "file")
expect_type_info :: proc(t: ^testing.T, main, expected: string) {
	src := test.Source {
		main     = main,
		packages = packages,
	}
	test.expect_modernized(t, &src, {"type-info-pointer"}, expected)
}

@(test)
migrate_type_info_switch :: proc(t: ^testing.T) {
	expect_type_info(
		t,
		`package test

import "runtime"

f :: proc(ti: ^runtime.Type_Info) -> int {
	#partial switch info in ti.variant {
	case runtime.Type_Info_Named:
		return info.base.size
	case runtime.Type_Info_Slice, ^runtime.Type_Info_Any:
		return 2
	case nil:
		return 0
	}
	switch _ in runtime.type_info_base(ti).variant {
	case runtime.Type_Info_Any:
	}
	return 1
}
`,
		`package test

import "runtime"

f :: proc(ti: ^runtime.Type_Info) -> int {
	#partial switch info in ti.variant {
	case ^runtime.Type_Info_Named:
		return info.base.size
	case ^runtime.Type_Info_Slice, ^runtime.Type_Info_Any:
		return 2
	case nil:
		return 0
	}
	switch _ in runtime.type_info_base(ti).variant {
	case ^runtime.Type_Info_Any:
	}
	return 1
}
`,
	)
}

@(test)
migrate_type_info_assertion :: proc(t: ^testing.T) {
	expect_type_info(
		t,
		`package test

import rt "runtime"

f :: proc(ti: ^rt.Type_Info) -> (size: int, ok: bool) {
	elem := ti.variant.(rt.Type_Info_Slice).elem
	if named, is_named := ti.variant.(rt.Type_Info_Named); is_named {
		return named.base.size, true
	}
	_, is_any := ti.variant.(rt.Type_Info_Any)
	again := ti.variant.(rt.Type_Info_Named) or_return
	return elem.size + again.size, is_any
}
`,
		`package test

import rt "runtime"

f :: proc(ti: ^rt.Type_Info) -> (size: int, ok: bool) {
	elem := ti.variant.(^rt.Type_Info_Slice).elem
	if named, is_named := ti.variant.(^rt.Type_Info_Named); is_named {
		return named.base.size, true
	}
	_, is_any := ti.variant.(^rt.Type_Info_Any)
	again := ti.variant.(^rt.Type_Info_Named) or_return
	return elem.size + again.size, is_any
}
`,
	)
}

// `in &ti.variant` binds a pointer to the value already, so the `&` goes and the binding keeps its type.
@(test)
migrate_type_info_switch_on_the_address :: proc(t: ^testing.T) {
	expect_type_info(
		t,
		`package test

import "runtime"

f :: proc(ti: ^runtime.Type_Info) -> int {
	#partial switch info in &ti.variant {
	case runtime.Type_Info_Named:
		return info.base.size
	case nil:
	case runtime.Type_Info_Slice:
		return info.elem.size
	}
	return 1
}
`,
		`package test

import "runtime"

f :: proc(ti: ^runtime.Type_Info) -> int {
	#partial switch info in ti.variant {
	case ^runtime.Type_Info_Named:
		return info.base.size
	case nil:
	case ^runtime.Type_Info_Slice:
		return info.elem.size
	}
	return 1
}
`,
	)
}

// A value that is copied, passed on or bound by reference would change its type, so the deprecated form stays.
@(test)
migrate_type_info_keeps_a_used_value :: proc(t: ^testing.T) {
	SOURCE :: `package test

import "runtime"

take :: proc(named: runtime.Type_Info_Named) {}

f :: proc(ti: ^runtime.Type_Info) {
	#partial switch info in ti.variant {
	case runtime.Type_Info_Named:
		take(info)
	}
}

g :: proc(ti: ^runtime.Type_Info) -> runtime.Type_Info_Slice {
	slice := ti.variant.(runtime.Type_Info_Slice)
	return slice
}

h :: proc(ti: ^runtime.Type_Info) {
	#partial switch &info in ti.variant {
	case runtime.Type_Info_Named:
		info.size = 1
	}
	take(ti.variant.(runtime.Type_Info_Named) or_else {})
}
`
	expect_type_info(t, SOURCE, SOURCE)
}

// A union that holds the values themselves keeps its cases.
@(test)
migrate_type_info_look_alike :: proc(t: ^testing.T) {
	SOURCE :: `package test

import "runtime"

Mine :: struct {
	variant: union {
		runtime.Type_Info_Named,
		runtime.Type_Info_Slice,
	},
}

f :: proc(mine: Mine) -> string {
	#partial switch info in mine.variant {
	case runtime.Type_Info_Named:
		return info.name
	}
	return mine.variant.(runtime.Type_Info_Named).name
}
`
	expect_type_info(t, SOURCE, SOURCE)
}
