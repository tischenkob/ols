package tests

import "base:runtime"
import "core:strings"
import "core:testing"

import "src:server"

@(private = "file")
finished_with :: proc(output: string) -> server.CheckProcess {
	buffer := make([dynamic]u8, context.temp_allocator)
	append(&buffer, output)
	return {finished = true, buffer = buffer}
}

@(private = "file")
capture_write :: proc(ctx: rawptr, data: []byte) -> (int, int) {
	append((^[dynamic]u8)(ctx), ..data)
	return len(data), 0
}

@(test)
output_that_is_not_json_is_named_in_the_failure :: proc(t: ^testing.T) {
	processes := []server.CheckProcess{finished_with("Unknown flag for 'odin check': 'x'\nmore\n")}
	server.record_check_run(1, processes, 0)
	testing.expect_value(
		t,
		server.check_run.failure,
		"`odin check` printed output that is not its JSON error list: Unknown flag for 'odin check': 'x'",
	)
}

@(test)
json_that_does_not_parse_keeps_the_plain_failure :: proc(t: ^testing.T) {
	processes := []server.CheckProcess{finished_with("{\"errors\": [")}
	server.record_check_run(1, processes, 0)
	testing.expect_value(t, server.check_run.failure, "`odin check` printed output that is not its JSON error list")
}

// The editor check shows a failure to the user once, until a check succeeds, and leaves a timeout to the log.
@(test)
editor_check_shows_a_failure_once :: proc(t: ^testing.T) {
	captured: [dynamic]u8
	defer delete(captured)
	writer := server.make_writer(capture_write, &captured)
	shown: string
	defer delete(shown, runtime.heap_allocator())
	failure := "`odin check` printed output that is not its JSON error list: Unknown flag for 'odin check': 'x'"

	server.check_run = {
		ran     = true,
		failure = failure,
	}
	server.report_check_failure(&writer, &shown)
	text := string(captured[:])
	testing.expectf(t, strings.contains(text, `"method": "window/showMessage"`), "no showMessage in %q", text)
	testing.expectf(t, strings.contains(text, "Unknown flag for"), "no odin text in %q", text)
	testing.expectf(t, strings.contains(text, `"type": 1`), "not an error message: %q", text)

	// A report consumes the run, so a later check that returns before it records a run, such as a save in
	// a skipped package, does not report the failure again from freed temp memory.
	testing.expect(t, !server.check_run.ran, "the report consumes the run")
	testing.expect_value(t, server.check_run.failure, "")
	clear(&captured)
	server.report_check_failure(&writer, &shown)
	testing.expect_value(t, len(captured), 0)

	delete(shown, runtime.heap_allocator())
	shown = ""
	server.check_run = {
		failure = failure,
	}
	server.report_check_failure(&writer, &shown)
	testing.expect_value(t, len(captured), 0)

	server.check_run = {
		ran = true,
	}
	server.report_check_failure(&writer, &shown)
	testing.expect_value(t, len(captured), 0)

	server.check_run = {
		ran     = true,
		failure = server.CHECK_TIMED_OUT,
	}
	server.report_check_failure(&writer, &shown)
	testing.expect_value(t, len(captured), 0)

	server.check_run = {
		ran     = true,
		failure = failure,
	}
	server.report_check_failure(&writer, &shown)
	testing.expect(t, len(captured) > 0, "a failure after a clean check shows again")
}
