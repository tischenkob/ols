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

	source := test.Source {
		config = {enable_lint_duplicate_values = true},
		main = `package test
import "flags"
Mode :: enum { Read, Write }
Modes :: bit_set[Mode]
Other :: enum { Read }
Options :: struct { Read: Mode }
options := Options{}
f :: proc() {
	_ = Modes{Mode.Read,
		Mode.Read}
	_ = Modes{Mode.Read,
		.Read}
	_ = Modes{.Read,
		Mode.Read}
	typed: Modes = {Mode.Read,
		Mode.Read}
	_ = [2]Mode{Mode.Read, Mode.Read}
	_ = Modes{Mode.Missing, Mode.Missing}
	_ = Modes{Mode.Read, Other.Read, Other.Read}
	_ = Modes{options.Read, options.Read}
	_ = Modes{Mode.Read, Mode.Write}
	typed = {Mode.Read,
		Mode.Read}
	_ = bit_set[Mode]{Mode.Read,
		Mode.Read}
	Mode_Alias :: Mode
	_ = Modes{Mode_Alias.Read,
		Mode.Read}
	Local_Mode :: enum { Read }
	Local_Modes :: bit_set[Local_Mode]
	_ = Local_Modes{Local_Mode.Read,
		Local_Mode.Read}
	_ = Modes{Mode.Read.Read, Mode.Read.Read}
	_ = flags.Modes{flags.Mode.Read,
		flags.Mode.Read}
}
`,
		packages = {{pkg = "flags", source = `package flags
Mode :: enum { Read }
Modes :: bit_set[Mode]
`}},
	}
	test.expect_lint_diagnostics(t, &source, {
		{9, "duplicate-bit-set-value"},
		{11, "duplicate-bit-set-value"},
		{13, "duplicate-bit-set-value"},
		{15, "duplicate-bit-set-value"},
		{22, "duplicate-bit-set-value"},
		{24, "duplicate-bit-set-value"},
		{27, "duplicate-bit-set-value"},
		{31, "duplicate-bit-set-value"},
		{34, "duplicate-bit-set-value"},
	})
}
