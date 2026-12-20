package tests

import "core:testing"

import test "src:testing"

@(test)
lint_duplicate_values :: proc(t: ^testing.T) {
	for enabled in ([]bool{false, true}) {
		source := test.Source {
			config = {enable_lint_duplicate_values = enabled, enable_lint_suppression = true},
			main = `package test
Mode :: enum {
	Read = 1,
	Write = 0x1,
	Other = 2,
	Alias = 1 + 0,
}
Modes :: bit_set[Mode]
f :: proc() {
	x := Modes{.Read,
		.Read}
	y: Modes = {.Write, .Write}
	z := [2]Mode{.Read, .Read}
	y = {.Read, .Read}
	_ = Modes{.Missing, .Missing}
	_ = Modes{.Read, .Write}
	_ = Modes{.Read, .Read} // ols:ignore duplicate-bit-set-value
	when false {
		_ = Modes{.Read, .Read}
	}
}
`,
		}
		if enabled {
			test.expect_lint_diagnostics(t, &source, {
				{3, "duplicate-enum-value"},
				{10, "duplicate-bit-set-value"},
				{11, "duplicate-bit-set-value"},
				{13, "duplicate-bit-set-value"},
			})
		} else {
			test.expect_lint_diagnostics(t, &source, {})
		}
	}
}
