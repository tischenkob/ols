package tests

import "core:testing"

import test "src:testing"

@(private = "file")
source :: proc(main: string) -> test.Source {
	return test.Source{main = main, config = {enable_lint_integer_range = true}}
}

@(test)
lint_shift_overflow :: proc(t: ^testing.T) {
	src := source(
		`package test

main :: proc() {
	a: u8 = 1
	b: i32 = 1
	c: uint = 1
	_ = a << 8
	_ = b >> 32
	_ = c << 64
	b <<= 40
	_ = a << 7
	_ = c >> 63
	b >>= 4
}
`,
	)

	test.expect_lint_diagnostics(
		t,
		&src,
		{{6, "shift-overflow"}, {7, "shift-overflow"}, {8, "shift-overflow"}, {9, "shift-overflow"}},
	)
}

@(test)
lint_unsigned_negative_compare :: proc(t: ^testing.T) {
	src := source(
		`package test

main :: proc() {
	u: u32 = 1
	i: int = 1
	_ = u == -1
	_ = u < -3
	_ = -1 != u
	_ = u < 0
	_ = u >= 0
	_ = 0 > u
	_ = i == -1
	_ = i < 0
	_ = u > 0
	_ = u == 3
}
`,
	)

	test.expect_lint_diagnostics(
		t,
		&src,
		{
			{5, "unsigned-negative-compare"},
			{6, "unsigned-negative-compare"},
			{7, "unsigned-negative-compare"},
			{8, "unsigned-negative-compare"},
			{9, "unsigned-negative-compare"},
			{10, "unsigned-negative-compare"},
		},
	)
}

@(test)
lint_integer_division_float :: proc(t: ^testing.T) {
	src := source(
		`package test

main :: proc() {
	a: int = 3
	b: int = 4
	f: f64 = 1
	_ = f64(a / b)
	_ = f32((a / b))
	_ = cast(f64)(a / b)
	_ = f64(1 / 2)
	_ = f64(a) / f64(b)
	_ = f64(a * b)
	_ = f / 2
}
`,
	)

	test.expect_lint_diagnostics(
		t,
		&src,
		{
			{6, "integer-division-float"},
			{7, "integer-division-float"},
			{8, "integer-division-float"},
			{9, "integer-division-float"},
		},
	)
}

@(test)
lint_integer_range_cases :: proc(t: ^testing.T) {
	cases := []Lint_Case {
		{"shift below the bit width", `package test

main :: proc() {
	a: u32 = 1
	_ = a << 31
}
`, {}},
		{"a wider type takes the same shift", `package test

main :: proc() {
	a: u64 = 1
	_ = a << 32
}
`, {}},
		{"a variable shift amount", `package test

main :: proc(n: uint) {
	a: u32 = 1
	_ = a << n
}
`, {}},
		{"an untyped constant has no width", `package test

main :: proc() {
	X :: 1
	_ = X << 64
}
`, {}},
		{"unsigned compared to zero for inequality", `package test

main :: proc() {
	u: u32 = 1
	_ = u != 0
}
`, {}},
		{
			"integer division inside a float conversion",
			`package test

main :: proc(a: int) {
	_ = f32(a / 2)
}
`,
			{{3, "integer-division-float"}},
		},
		{"remainder is not division", `package test

main :: proc(a, b: int) {
	_ = f64(a % b)
}
`, {}},
		{"dividing floats", `package test

main :: proc(a, b: f32) {
	_ = f64(a / b)
}
`, {}},
	}

	expect_lint_cases(t, cases, {enable_lint_integer_range = true})
}

@(test)
unsigned_compare_accepts_u64_literal_above_i64_max :: proc(t: ^testing.T) {
	// Corpus: tina src/extensions/http/server/parser.odin:930, see docs/corpus-validation.md.
	source := source(`package test

f :: proc(x: u64) -> bool { return x == 9_999_999_999_999_999_999 }
`)

	test.expect_lint_diagnostics(t, &source, {})
}

@(test)
lint_integer_bounds :: proc(t: ^testing.T) {
	main :: `package test

f :: proc(x: u32, n: int, xs, ys: []int, m: map[int]int, get: proc() -> []int, signed: proc() -> int) {
	_ = x & 7 == 8
	_ = 8 == (x & 7)
	_ = len(xs) < 0
	_ = 0 > cap(xs)
	_ = xs[len(xs)]
	_ = min(0, max(100, n))
	_ = max(n, 100)
	_ = max(min(n, -1), 0)
	_ = x & 7 == 4
	_ = x & 7 == 0x1_0000_0000
	_ = n & 7 == 8
	_ = len(xs) == 0
	_ = signed() < 0
	_ = xs[:len(xs)]
	_ = xs[len(ys)]
	_ = get()[len(get())]
	_ = m[len(m)]
	_ = min(100, max(0, n))
	_ = max(0, min(100, n))
	_ = xs[len(xs)] // ols:ignore index-equals-length
	k := 42
	_ = min(0, max(100, k))
	v: f32
	_ = max(100, min(0, v))
	small: u8
	_ = min(0, max(256, small))
	_ = max(1, min(-1, small))
	when false {
		_ = len(xs) < 0
	}
}

shadow :: proc(xs: []int, len: proc([]int) -> int, min: proc(int, int) -> int, n: int) {
	_ = xs[len(xs)]
	_ = len(xs) < 0
	_ = min(0, max(100, n))
}
`
	src := source(main)
	src.config.enable_lint_suppression = true
	test.expect_lint_diagnostics(t, &src, {
		{3, "bad-bit-mask"},
		{4, "bad-bit-mask"},
		{5, "impossible-builtin-comparison"},
		{6, "impossible-builtin-comparison"},
		{7, "index-equals-length"},
		{8, "min-max-constant"},
		{10, "min-max-constant"},
		{24, "min-max-constant"},
	})
	disabled := test.Source{main = main}
	test.expect_lint_diagnostics(t, &disabled, {})
}

@(test)
lint_misplaced_widening_cast :: proc(t: ^testing.T) {
	main :: `package test

Wide :: i64
Narrow :: i32

f :: proc(a, b: Narrow, u: u32, unknown: Missing) {
	_ = i64(a * b)
	_ = cast(i64)((a + b))
	_ = Wide(a - b)
	_ = i64(a) * i64(b)
	_ = i32(a * b)
	_ = i64(a * u)
	_ = i64(a * 1)
	_ = i64(2 * 3)
	_ = i64(unknown * b)
	_ = i64(a / b)
	_ = f64(a / b)
	_ = i64(a * b) // ols:ignore misplaced-widening-cast
	when false {
		_ = i64(a * b)
	}
}

shadow :: proc(a, b: i32, i64: proc(i32) -> int) {
	_ = i64(a * b)
}
`
	src := source(main)
	src.config.enable_lint_suppression = true
	test.expect_lint_diagnostics(t, &src, {
		{6, "misplaced-widening-cast"},
		{7, "misplaced-widening-cast"},
		{8, "misplaced-widening-cast"},
		{16, "integer-division-float"},
	})
	disabled := test.Source{main = main, config = {enable_lint_loops = true}}
	test.expect_lint_diagnostics(t, &disabled, {})

	incomplete := source(`package test
f :: proc(a, b: i32) {
	_ = i64(a * b
}
`)
	test.expect_lint_diagnostics(t, &incomplete, {})

	incomplete_cast := source(`package test
f :: proc(a, b: i32) {
	_ = cast(i64)(a * b
}
`)
	test.expect_lint_diagnostics(t, &incomplete_cast, {})
}
