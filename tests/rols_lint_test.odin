package tests

import "core:testing"

import "src:common"
import test "src:testing"

Lint_Case :: struct {
	name:   string,
	source: string,
	expect: []test.LintExpect,
}

// Each case is linted on its own; a failure is followed by the name of the case that produced it.
expect_lint_cases :: proc(
	t: ^testing.T,
	cases: []Lint_Case,
	config: common.Config,
	packages: []test.Package = nil,
	collections: map[string]string = nil,
) {
	for c in cases {
		source := test.Source {
			main        = c.source,
			packages    = packages,
			collections = collections,
			config      = config,
		}
		before := t.error_count
		test.expect_lint_diagnostics(t, &source, c.expect)
		if t.error_count > before {
			testing.expectf(t, false, "in case %q", c.name)
		}
	}
}

@(test)
lint_self_assignment :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

P :: struct {
	x: int,
}

f :: proc(y: int) -> int {
	return y
}

main :: proc() {
	x := 1
	y := 2
	p: P
	x = x
	p.x = p.x
	x = y
	x, y = y, x
	x = f(x)
	x += x
}
`,
		config = {enable_lint_self_assignment = true},
	}

	test.expect_lint_diagnostics(t, &source, {{14, "self-assignment"}, {15, "self-assignment"}})
}

@(test)
lint_identical_branches :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

f :: proc(c: bool) -> int {
	x := 0
	if c {
		x = 1
	} else {
		x = 1
	}
	if c {
		x = 1
	} else {
		x = 2
	}
	if c {
		x = 1
	} else if !c {
		x = 1
	}
	x = c ? 3 : 3
	x = c ? 3 : 4
	return x
}
`,
		config = {enable_lint_identical_branches = true},
	}

	test.expect_lint_diagnostics(t, &source, {{4, "identical-branches"}, {19, "identical-branches"}})
}

@(test)
lint_unreachable_code :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

f :: proc(c: bool) -> int {
	if c {
		return 1
	}
	for {
		if c {
			break
		}
		continue
		_ = c
	}
	switch c {
	case true:
		panic("no")
		return 2
		return 3
	}
	return 0
	return 1
}
`,
		config = {enable_lint_unreachable_code = true},
	}

	test.expect_lint_diagnostics(
		t,
		&source,
		{{20, "unreachable-code"}, {11, "unreachable-code"}, {16, "unreachable-code"}},
	)
}

@(test)
lint_unreachable_code_range :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

f :: proc() -> int {
	return 0
	a := 1
	b := 2
	return a + b
}
`,
		config = {enable_lint_unreachable_code = true},
	}

	test.expect_lint_diagnostics(t, &source, {{4, "unreachable-code"}})
}

@(test)
lint_float_equality :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

P :: struct {
	x: f32,
	n: int,
}

f :: proc(a, b: f32, i, j: int, p: P) -> bool {
	r := a == b
	r = i == j
	r = i != 1
	r = i == 1.5
	r = p.x != p.x
	r = p.n == p.n
	r = a < b
	return r
}
`,
		config = {enable_lint_float_equality = true},
	}

	test.expect_lint_diagnostics(t, &source, {{8, "float-equality"}, {11, "float-equality"}, {12, "float-equality"}})
}

@(test)
lint_disabled :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

f :: proc(a: f32) -> bool {
	x := 1
	x = x
	if a == 1.0 {
		return true
	} else {
		return true
	}
	return false
	return false
}
`,
	}

	test.expect_lint_diagnostics(t, &source, {})
}

// Only a `@(require_results)` callee makes a discarded result an error, whatever the result type.
@(test)
lint_ignored_result :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

import "expect"

Error :: enum {
	None,
	Bad,
}

@(require_results)
status :: proc() -> bool {
	return true
}

@(require_results)
fail :: proc() -> (Error, int) {
	return .None, 0
}

plain_bool :: proc() -> bool {
	return true
}

plain_error :: proc() -> Error {
	return .None
}

main :: proc() {
	status()
	_ = status()
	(fail())
	plain_bool()
	plain_error()
	defer status()
	if status() {
	}
	expect.equal(nil, 1, 1)
	expect.must(true)
}
`,
		packages = {
			{
				pkg = "expect",
				source = `package expect
equal :: proc(t: rawptr, a, b: int) -> bool {
	return a == b
}
@(require_results)
must :: proc(ok: bool) -> bool {
	return ok
}
`,
			},
		},
		config = {enable_lint_ignored_result = true},
	}

	test.expect_lint_diagnostics(
		t,
		&source,
		{{28, "ignored-result"}, {30, "ignored-result"}, {37, "ignored-result"}},
		{
			"result of status is ignored (bool)",
			"result of fail is ignored (Error)",
			"result of expect.must is ignored (bool)",
		},
	)
}

@(test)
lint_unused_parameter :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

P :: struct {
	x: int,
}

used :: proc(a: int, b: int) -> int {
	return a
}

closure :: proc(a: int, b: int) -> int {
	f := proc(x: int) -> int {
		return x
	}
	return f(a)
}

underscore :: proc(_: int, _unused: int) {
	x := 1
}

using_param :: proc(using p: P) {
	x := 1
}

poly :: proc($T: typeid, v: T, n: int) {
	x := 1
}

stub :: proc(a: int) {
}

todo :: proc(a: int) {
	unreachable()
}

@(export)
exported :: proc(a: int) {
	x := 1
}

callback :: proc "c" (a: int) {
	x := 1
}

anon := proc(a: int, b: int) -> int {
	return b
}

field_name :: proc(x: int, y: int) -> P {
	return P{x = y}
}
`,
		config = {enable_lint_unused_parameter = true},
	}

	test.expect_lint_diagnostics(
		t,
		&source,
		{
			{6, "unused-parameter"},
			{10, "unused-parameter"},
			{25, "unused-parameter"},
			{45, "unused-parameter"},
			{49, "unused-parameter"},
		},
	)
}

@(test)
lint_results_disabled :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

ok_proc :: proc(a: int) -> bool {
	return true
}

main :: proc() {
	ok_proc(1)
}
`,
	}

	test.expect_lint_diagnostics(t, &source, {})
}

@(test)
lint_self_assignment_forms :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

S :: struct {
	a: int,
	b: int,
}

f :: proc(xs: []int, i, j: int, p: ^int, u, v: S) {
	xs := xs
	u := u
	x := 1
	xs[i] = xs[i]
	xs [i] = xs[i]
	x = (x)
	xs[i] = xs[j]
	u.b = v.a
	p^ = p^
	{
		x := x
		_ = x
	}
}
`,
		config = {enable_lint_self_assignment = true},
	}

	test.expect_lint_diagnostics(
		t,
		&source,
		{{11, "self-assignment"}, {12, "self-assignment"}, {13, "self-assignment"}, {16, "self-assignment"}},
	)
}

@(test)
lint_identical_branches_forms :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

g :: proc() {}

f :: proc(c, d: bool) -> string {
	if c {
		g()
	} else if d {
		g()
		g()
	} else {
		g()
		g()
	}
	if c {
		// first
		g()
	} else {
		g()
	}
	if c {
		return "a"
	} else {
		return "A"
	}
	if c do g() else do g()
	return ""
}
`,
		config = {enable_lint_identical_branches = true},
	}

	// A comment in one branch and a string differing only in case both keep the branches apart.
	test.expect_lint_diagnostics(t, &source, {{7, "identical-branches"}, {25, "identical-branches"}})
}

@(test)
lint_identical_branches_empty :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

f :: proc(c: bool) {
	if c {
	} else {
	}
}
`,
		config = {enable_lint_identical_branches = true, enable_lint_no_op = true},
	}

	test.expect_lint_diagnostics(t, &source, {{3, "identical-branches"}, {3, "empty-body"}, {4, "empty-body"}})
}

@(test)
lint_unreachable_code_forms :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

g :: proc() {}

after_unreachable :: proc() {
	unreachable()
	g()
}

after_for :: proc() {
	for {
		g()
	}
	g()
}

return_in_if :: proc(c: bool) {
	if c {
		return
	}
	g()
}

defer_after_return :: proc() {
	return
	defer g()
}

comment_only :: proc() {
	return
	// nothing here
}

after_fallthrough :: proc(x: int) {
	switch x {
	case 1:
		fallthrough
		g()
	case 2:
		g()
	}
}
`,
		config = {enable_lint_unreachable_code = true},
	}

	// A statement after `for {}` is not reported.
	test.expect_lint_diagnostics(
		t,
		&source,
		{{6, "unreachable-code"}, {25, "unreachable-code"}, {37, "unreachable-code"}},
	)
}

@(test)
lint_float_equality_forms :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

PI :: 3.14

f :: proc(a: f32, b: f64, x, y: int, eps: f32) -> bool {
	r := a == 1.5
	r = b != b
	r = abs(a - eps) == 0
	r = a == 0.25
	r = x == 1
	r = f32(x) == f32(y)
	r = PI == 3.14
	switch a {
	case 1.0:
		r = true
	}
	return r
}
`,
		config = {enable_lint_float_equality = true},
	}

	// A call result, a conversion and a switch case go unreported.
	test.expect_lint_diagnostics(
		t,
		&source,
		{{5, "float-equality"}, {6, "float-equality"}, {8, "float-equality"}, {11, "float-equality"}},
	)
}

@(test)
lint_ignored_result_forms :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

Err :: enum {
	None,
}

@(require_results)
maybe_proc :: proc() -> Maybe(int) {
	return nil
}

@(require_results)
err_proc :: proc() -> Err {
	return .None
}

main :: proc() {
	maybe_proc()
	p := err_proc
	p()
}
`,
		config = {enable_lint_ignored_result = true},
	}

	test.expect_lint_diagnostics(t, &source, {{17, "ignored-result"}, {19, "ignored-result"}})
}

@(test)
lint_unused_parameter_scopes :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

g :: proc(v: int) {}

in_when :: proc(a: int) {
	when ODIN_DEBUG {
		x := a
		_ = x
	}
}

in_defer :: proc(a: int) {
	defer g(a)
	x := 1
	_ = x
}

named_results :: proc(a: int) -> (out: int) {
	out = a
	return
}

group_a :: proc(a: int) {
	x := 1
	_ = x
}

group_b :: proc(a: string) {
	x := 1
	_ = x
}

grouped :: proc {
	group_a,
	group_b,
}
`,
		config = {enable_lint_unused_parameter = true},
	}

	// A use inside `when` or `defer` counts, a named result is not a parameter, and every member
	// of a proc group is checked on its own.
	test.expect_lint_diagnostics(t, &source, {{22, "unused-parameter"}, {27, "unused-parameter"}})
}

@(test)
lint_identical_branches_do_bodies :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

foo :: proc() {}
goo :: proc() {}
f :: proc(c: bool) {
	if c do foo()
	else do goo()
	if c do foo()
	else do foo()
}
`,
		config = {enable_lint_identical_branches = true},
	}

	test.expect_lint_diagnostics(t, &source, {{7, "identical-branches"}})
}

@(test)
lint_float_equality_skips_zero_and_one :: proc(t: ^testing.T) {
	// Corpus: Skald, 118 of 145 hits compared with a literal 0 or 1.
	source := test.Source {
		main = `package test

f :: proc(a, b: f32) -> bool {
	r := a == 0
	r = a != 0.0
	r = 1 == a
	r = (1.0) == a
	r = a == 2
	r = a == 0.5
	r = a == b
	return r
}
`,
		config = {enable_lint_float_equality = true},
	}

	test.expect_lint_diagnostics(t, &source, {{7, "float-equality"}, {8, "float-equality"}, {9, "float-equality"}})
}

@(test)
lint_unused_parameter_skips_callback_signatures :: proc(t: ^testing.T) {
	// Corpus: handlers passed as values and per-platform implementations.
	source := test.Source {
		main = `package test

Handler :: #type proc(x: int)

Table :: struct {
	run: Handler,
}

register :: proc(h: Handler) {
	h(1)
}

passed :: proc(x: int) {
	n := 1
	_ = n
}

stored :: proc(x: int) {
	n := 1
	_ = n
}

assigned :: proc(x: int) {
	n := 1
	_ = n
}

only_called :: proc(x: int) {
	n := 1
	_ = n
}

main :: proc() {
	register(passed)
	t := Table{run = stored}
	h: Handler
	h = assigned
	register(proc(x: int) {
		n := 1
		_ = n
	})
	typed: Handler = proc(x: int) {
		n := 1
		_ = n
	}
	only_called(1)
	_, _ = t, h
	_ = typed
}
`,
		config = {enable_lint_unused_parameter = true},
	}

	test.expect_lint_diagnostics(t, &source, {{27, "unused-parameter"}})
}

@(test)
lint_ignored_result_names_the_type_as_the_file_writes_it :: proc(t: ^testing.T) {
	// Corpus: `(Error)` without its package, and an absolute package path for a package the file does not import.
	packages := []test.Package {
		{
			pkg = "io",
			source = `package io
Error :: enum {
	None,
	Bad,
}
@(require_results)
write :: proc() -> Error {
	return .None
}
`,
		},
		{
			pkg = "other",
			source = `package other
import "../io"
@(require_results)
get :: proc() -> io.Error {
	return .None
}
`,
		},
	}
	aliased := test.Source {
		main = `package test

import renamed "io"
import "other"

main :: proc() {
	renamed.write()
	other.get()
}
`,
		packages = packages,
		config = {enable_lint_ignored_result = true},
	}
	test.expect_lint_diagnostics(
		t,
		&aliased,
		{{6, "ignored-result"}, {7, "ignored-result"}},
		{"result of renamed.write is ignored (renamed.Error)", "result of other.get is ignored (renamed.Error)"},
	)

	not_imported := test.Source {
		main = `package test

import "other"

main :: proc() {
	other.get()
}
`,
		packages = packages,
		config = {enable_lint_ignored_result = true},
	}
	test.expect_lint_diagnostics(
		t,
		&not_imported,
		{{5, "ignored-result"}},
		{"result of other.get is ignored (io.Error)"},
	)
}

@(test)
lint_unused_parameter_value_use_follows_resolution :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

Handler :: #type proc(x: int)

count :: proc(x: int) {
	n := 1
	_ = n
}

other :: proc() {
	count := 3
	_ = count
}

fielded :: proc(x: int) {
	n := 1
	_ = n
}

P :: struct {
	fielded: int,
}

p := P{}
q := p.fielded

default_cb :: proc(x: int) {
	n := 1
	_ = n
}

take :: proc(cb: Handler = default_cb) {
	cb(1)
}
`,
		config = {enable_lint_unused_parameter = true},
	}

	// A local variable named like the procedure and a field of that name do not count as uses. A parameter
	// default does.
	test.expect_lint_diagnostics(t, &source, {{4, "unused-parameter"}, {14, "unused-parameter"}})
}

@(test)
ignored_result_judges_a_poly_result_by_its_instance :: proc(t: ^testing.T) {
	// A poly result is named by the type the call instantiates it with.
	source := test.Source {
		main = `package test

Error :: enum { None, Bad }
@(require_results)
make_pair :: proc($E: typeid, x: int) -> (E, int) { return E{}, x }
f :: proc() {
	make_pair(Error, 1)
	make_pair(bool, 1)
}
`,
		config = {enable_lint_ignored_result = true},
	}

	test.expect_lint_diagnostics(
		t,
		&source,
		{{6, "ignored-result"}, {7, "ignored-result"}},
		{"result of make_pair is ignored (Error)", "result of make_pair is ignored (bool)"},
	)
}

// A procedure that another file of the package passes as a value has its signature fixed there.
@(test)
lint_unused_parameter_value_use_in_another_file :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

f :: proc(x: int) {
	n := 1
	_ = n
}

g :: proc(x: int) {
	n := 1
	_ = n
}
`,
		files = {
			{"b.odin", `package test

register :: proc(cb: proc(x: int)) {}

init :: proc() {
	register(f)
	g(1)
}
`},
		},
		config = {enable_lint_unused_parameter = true},
	}

	test.expect_lint_diagnostics(t, &source, {{7, "unused-parameter"}})
}

// A procedure that a workspace package importing its package passes as a value has its signature fixed there. A
// call through the import, or a selector on an alias of another package, is no such use.
@(test)
lint_unused_parameter_value_use_in_an_importing_package :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

handler :: proc(x: int) {
	n := 1
	_ = n
}

called :: proc(x: int) {
	n := 1
	_ = n
}

other :: proc(x: int) {
	n := 1
	_ = n
}
`,
		packages = {
			{
				pkg = "b",
				source = `package b

import a ".."

register :: proc(cb: proc(x: int)) {}

init :: proc() {
	register(a.handler)
	a.called(1)
}
`,
			},
			{pkg = "c", source = `package c

import a "../b"

init :: proc() {
	a.register(a.other)
}
`},
		},
		config = {enable_lint_unused_parameter = true},
	}

	test.expect_lint_diagnostics(t, &source, {{7, "unused-parameter"}, {12, "unused-parameter"}})
}

// After the first few names, the other files are looked up through an index of their words.
@(test)
lint_unused_parameter_value_use_in_another_file_indexed :: proc(t: ^testing.T) {
	source := test.Source {
		main = `package test

a :: proc(x: int) { _ = 1 }
b :: proc(x: int) { _ = 1 }
c :: proc(x: int) { _ = 1 }
d :: proc(x: int) { _ = 1 }
e :: proc(x: int) { _ = 1 }
f :: proc(x: int) { _ = 1 }
g :: proc(x: int) { _ = 1 }
`,
		files = {
			{
				"b.odin",
				`package test

register :: proc(cb: proc(x: int)) {}

init :: proc() {
	register(e)
	d(1)
	// f
}
`,
			},
		},
		config = {enable_lint_unused_parameter = true},
	}

	test.expect_lint_diagnostics(
		t,
		&source,
		{
			{2, "unused-parameter"},
			{3, "unused-parameter"},
			{4, "unused-parameter"},
			{5, "unused-parameter"},
			{7, "unused-parameter"},
			{8, "unused-parameter"},
		},
	)
}

@(test)
lint_discarded_error :: proc(t: ^testing.T) {
	src := test.Source {
		main = `package test

import fs "os"
import "mem"

flag :: proc() -> (int, bool) { return 0, true }
@(require_results)
must :: proc() -> fs.Error { return .None }

main :: proc(path: string) {
	h, _ := fs.open(path)
	h, _ = fs.open(path)
	_, _ = 0, must()
	h, err := fs.open(path)
	_, err = fs.open(path)
	h, _ = fs.open(path) // ols:ignore discarded-error
	_, _ = flag()
	p, _ := mem.alloc(12)
	must()
	when false {
		h, _ = fs.open(path)
	}
	h, _, _ = grouped()
	h, _, _, _ = grouped()
	defer _ = must()
}

grouped :: proc() -> (handle, status: int, err: fs.Error) { return 0, 0, .None }
`,
		packages = {
			{
				pkg = "os",
				source = `package os
Error :: enum {None, Bad}
open :: proc(path: string) -> (int, Error) { return 0, .None }
`,
			},
			{
				pkg = "mem",
				source = `package mem
Allocator_Error :: enum {None, Out_Of_Memory}
alloc :: proc(size: int) -> (rawptr, Allocator_Error) { return nil, .None }
`,
			},
		},
		config = {enable_lint_ignored_result = true, enable_lint_suppression = true},
	}
	test.expect_lint_diagnostics(
		t,
		&src,
		{
			{10, "discarded-error"},
			{11, "discarded-error"},
			{12, "discarded-error"},
			{17, "discarded-error"},
			{18, "ignored-result"},
			{22, "discarded-error"},
			{24, "discarded-error"},
		},
	)
	src.config.enable_lint_ignored_result = false
	test.expect_lint_diagnostics(t, &src, {})
}
