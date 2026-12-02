package tests

import "core:fmt"
import "core:testing"

import test "src:testing"

// The types and sizes below are what `odin` dev-2026-12 prints for type_of and size_of.

@(private = "file")
SOA_TYPES :: `package test

V3 :: struct {
	x, y, z: f32,
}
Split :: struct {
	#soa_split pos: V3,
	id:             u8,
	#soa_split col: [4]u8,
}
Nest :: struct {
	#soa_split s: Split,
	w:            f64,
}
`

@(private = "file")
expect_soa_hover :: proc(t: ^testing.T, decl, use, expected: string) {
	source := test.Source {
		main = fmt.tprintf("%s\nmain :: proc() {{\n\tv: %s\n\t%s\n}}\n", SOA_TYPES, decl, use),
	}
	test.expect_hover(t, &source, expected)
}

@(test)
soa_column_is_a_slice_except_in_a_fixed_array :: proc(t: ^testing.T) {
	expect_soa_hover(t, "#soa[]Split", "v.i{*}d", "v.id: []u8")
	expect_soa_hover(t, "#soa[dynamic]Split", "v.i{*}d", "v.id: []u8")
	expect_soa_hover(t, "#soa[dynamic; 4]Split", "v.i{*}d", "v.id: []u8")
	expect_soa_hover(t, "#soa[4]Split", "v.i{*}d", "v.id: [4]u8")
}

@(test)
soa_split_field_is_a_view :: proc(t: ^testing.T) {
	expect_soa_hover(t, "#soa[]Split", "v.po{*}s", "v.pos: #soa[]V3")
	expect_soa_hover(t, "#soa[dynamic; 4]Split", "v.po{*}s", "v.pos: #soa[]V3")
	expect_soa_hover(t, "#soa[4]Split", "v.po{*}s", "v.pos: #soa[]V3")
	expect_soa_hover(t, "#soa[]Split", "v.pos.x{*}", "pos.x: []f32")
	expect_soa_hover(t, "#soa[]Split", "v.col.w{*}", "col.w: []u8")
	expect_soa_hover(t, "#soa[]Nest", "v.s.pos.x{*}", "pos.x: []f32")
}

@(test)
soa_array_elements_have_lane_columns :: proc(t: ^testing.T) {
	expect_soa_hover(t, "#soa[][3]f32", "v.y{*}", "v.y: []f32")
	expect_soa_hover(t, "#soa[8][3]f32", "v.y{*}", "v.y: [8]f32")
}

@(test)
soa_split_element_keeps_its_own_type :: proc(t: ^testing.T) {
	expect_soa_hover(t, "#soa[]Split", "v[0].pos.x{*}", "V3.x: f32")
	expect_soa_hover(t, "#soa^#soa[]Split", "v.pos.x{*}", "V3.x: f32")
}

@(test)
soa_completion_lists_split_views_and_lanes :: proc(t: ^testing.T) {
	source := test.Source {
		main = SOA_TYPES + "\nmain :: proc() {\n\tv: #soa[dynamic]Split\n\tv.{*}\n}\n",
	}
	test.expect_completion_docs(t, &source, "", {"v.pos: #soa[]V3", "v.id: []u8", "v.col: #soa[][4]u8"})

	lanes := test.Source {
		main = SOA_TYPES + "\nmain :: proc() {\n\tv: #soa[]Split\n\tv.col.{*}\n}\n",
	}
	test.expect_completion_docs(t, &lanes, "", {"col.x: []u8", "col.y: []u8", "col.z: []u8", "col.w: []u8"})
}

@(test)
soa_split_shows_in_the_struct_hover :: proc(t: ^testing.T) {
	source := test.Source {
		main = "package test\n\nV :: struct {\n\tx: f32,\n}\n\nP{*} :: struct {\n\t#soa_split pos: V,\n\tid: u8,\n}\n",
	}
	test.expect_hover(t, &source, "test.P :: struct {\n\t#soa_split pos: V,\n\tid:             u8,\n}")
}

// A type of another package goes through the index, which keeps the split flags of its own.
@(test)
soa_split_of_another_package :: proc(t: ^testing.T) {
	packages := make([dynamic]test.Package, context.temp_allocator)
	append(
		&packages,
		test.Package {
			pkg = "particles",
			source = "package particles\n\nV :: struct {\n\tx: f32,\n}\n\nP :: struct {\n\t#soa_split pos: V,\n\tid: u8,\n}\n",
		},
	)
	source := test.Source {
		main     = "package test\n\nimport \"particles\"\n\nmain :: proc() {\n\tv: #soa[]particles.P\n\tv.pos.x{*}\n}\n",
		packages = packages[:],
	}
	test.expect_hover(t, &source, "pos.x: []f32")
}

@(private = "file")
expect_soa_size :: proc(t: ^testing.T, type: string, size, align: int) {
	source := test.Source {
		main = fmt.tprintf("%s\nHold{{*}}er :: struct {{\n\tv: %s,\n}}\n", SOA_TYPES, type),
	}
	source.config.enable_hover_layout = true
	test.expect_hover_contains(t, &source, fmt.tprintf("size=%d, align=%d", size, align))
}

@(test)
soa_sizes_match_the_compiler :: proc(t: ^testing.T) {
	expect_soa_size(t, "#soa[4]V3", 48, 4)
	// Columns that start within 128 bytes of an earlier one, modulo 4 KiB, move forward.
	expect_soa_size(t, "#soa[1000]V3", 12448, 4)
	expect_soa_size(t, "#soa[1024]V3", 12544, 4)
	expect_soa_size(t, "#soa[2048]V3", 24832, 4)
	expect_soa_size(t, "#soa[1024][4]f32", 16768, 4)
	expect_soa_size(t, "#soa[dynamic; 4]V3", 56, 8)
	expect_soa_size(t, "#soa[dynamic; 1024]V3", 12552, 8)
	expect_soa_size(t, "#soa[]Split", 72, 8)
	expect_soa_size(t, "#soa[dynamic]Split", 96, 8)
	expect_soa_size(t, "#soa[4]Split", 68, 4)
	expect_soa_size(t, "#soa[4096]Split", 70528, 4)
	expect_soa_size(t, "#soa[dynamic; 5]Split", 96, 8)
	expect_soa_size(t, "#soa[]Nest", 80, 8)
	expect_soa_size(t, "#soa[1024]Nest", 26112, 8)
	expect_soa_size(t, "#soa[dynamic; 3]Nest", 88, 8)
}
