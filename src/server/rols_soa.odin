package server

import "core:odin/ast"

// The names of the columns that an array element of up to four items has in an #soa array.
@(rodata)
SOA_LANES := [4]string{"x", "y", "z", "w"}

symbol_struct_value_has_soa_split :: proc(v: SymbolStructValue, index: int) -> bool {
	for split in v.soa_splits {
		if split == index {
			return true
		}
	}
	return false
}

// The prefix of field index as its struct writes it, with a trailing space, or empty.
struct_field_prefix :: proc(v: SymbolStructValue, index: int) -> string {
	using_field := symbol_struct_value_has_using(v, index)
	if symbol_struct_value_has_soa_split(v, index) {
		return "using #soa_split " if using_field else "#soa_split "
	}
	return "using " if using_field else ""
}

// The value of the column that holds items of type expr: an array in an `#soa[N]T`, whose length is size, and a
// slice in any other #soa array, the fixed capacity one included (Odin dev-2026-12).
soa_column_value :: proc(expr, size: ^ast.Expr) -> SymbolValue {
	if size != nil {
		return SymbolFixedArrayValue{expr = expr, len = size}
	}
	return SymbolSliceValue{expr = expr}
}

// The number of lanes of an #soa element that is an array, 0 when it has no lane columns.
soa_lane_count :: proc(ast_context: ^AstContext, array: SymbolFixedArrayValue) -> int {
	n, ok := array_count(ast_context, array.len, 0)
	return int(n) if ok && n <= len(SOA_LANES) else 0
}

// The offset of column index of an `#soa[N]T` or `#soa[dynamic; N]T`, after the compiler's soa_stagger_column: a
// column that starts within 128 bytes of an earlier one, modulo 4 KiB, moves forward to a 128-byte boundary that does
// not. A column moves at most its own size, and only the first 32 move. offsets holds the earlier columns.
soa_stagger_column :: proc(offsets: []i64, offset, align, size: i64) -> i64 {
	PERIOD :: 4096
	SLOT :: 128

	if len(offsets) >= PERIOD / SLOT {
		return offset
	}
	moved := offset
	for i := 0; i < len(offsets); {
		apart := moved - offsets[i]
		residue := apart % PERIOD
		if apart >= PERIOD - SLOT && (residue < SLOT || residue > PERIOD - SLOT) {
			moved = align_forward(moved + 1, max(align, SLOT))
			if moved - offset > min(size, PERIOD) {
				return offset
			}
			// The moved column can collide with an earlier one now.
			i = 0
			continue
		}
		i += 1
	}
	return moved
}

// The size and alignment of columns of n items each, stored inline one after the other.
soa_inline_layout :: proc(columns: []Type_Layout, n: i64) -> (size, align: i64) {
	align = 1
	offsets := make([dynamic]i64, 0, len(columns), context.temp_allocator)
	for column in columns {
		offset := soa_stagger_column(offsets[:], align_forward(size, column.align), column.align, column.size * n)
		append(&offsets, offset)
		size = offset + column.size * n
		align = max(align, column.align)
	}
	return
}
