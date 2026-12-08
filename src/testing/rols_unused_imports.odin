package ols_testing

import "base:runtime"

import "core:slice"
import "core:sync"
import "core:testing"

import "src:server"

// Expects exactly the imports named by `expected`, as written in their import declarations, to be unused.
expect_unused_imports :: proc(t: ^testing.T, src: ^Source, expected: []string) {
	setup(src)
	defer teardown(src)

	unused := server.find_unused_imports(src.document)
	got := make([]string, len(unused), context.temp_allocator)
	for imp, i in unused {
		got[i] = imp.base
	}
	testing.expectf(t, slice.equal(got, expected), "\nExpected unused imports %v but received %v", expected, got)
}

// Expects the unused-import diagnostics that check_unused_imports stores to start on exactly these zero-based
// lines. Unlike expect_unused_imports it runs the producer, so `// ols:ignore` comments apply.
expect_unused_import_lines :: proc(t: ^testing.T, src: ^Source, expected: []int) {
	// The diagnostics go to the global maps; the teardown frees them and releases the lock, as for a seed.
	sync.lock(&seed_mutex)
	seed_locked = true

	setup(src)
	defer teardown(src)

	diagnostics: []server.Diagnostic
	{
		context.allocator = runtime.default_allocator()
		server.check_unused_imports(src.document, &src.config)
		diagnostics = server.diagnostics_of(.Unused, src.document.uri.uri, context.temp_allocator)
	}
	got := make([]int, len(diagnostics), context.temp_allocator)
	for d, i in diagnostics {
		got[i] = d.range.start.line
	}
	testing.expectf(
		t,
		slice.equal(got, expected),
		"\nExpected unused imports on lines %v but received %v",
		expected,
		got,
	)
}
