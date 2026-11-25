package ols_testing

import "core:fmt"
import "core:strings"
import "core:testing"
import "core:unicode/utf8"

import "src:common"
import "src:server"

/*
	Asserts that the action `title` is offered at every cursor in the `{<` … `>}` span of `src.main`. Each offset
	from the span's first character to the offset after its last is tried twice: as an empty range, and as a
	one-character range, the range some clients send for a plain cursor. Every offset that misses the action is
	reported in one failure, as line:column with the text around it.

	Each probe runs its own setup and teardown, as each editor request runs against fresh request state.
*/
expect_action_reach :: proc(
	t: ^testing.T,
	src: ^Source,
	title: string,
	ctx: server.CodeActionContext = {},
	loc := #caller_location,
) {
	START :: "{<"
	END :: ">}"

	start := strings.index(src.main, START)
	if start < 0 {
		testing.expectf(t, false, "No %s marker in `%s`", START, src.main, loc = loc)
		return
	}
	end := strings.index(src.main[start + len(START):], END)
	if end < 0 {
		testing.expectf(t, false, "No %s after %s in `%s`", END, START, src.main, loc = loc)
		return
	}
	end += start + len(START)

	text := strings.concatenate(
		{src.main[:start], src.main[start + len(START):end], src.main[end + len(END):]},
		context.temp_allocator,
	)
	span_end := end - len(START)

	missing := reach_misses(src, text, start, span_end, title, ctx)

	testing.expectf(
		t,
		len(missing) == 0,
		"%q is missing at %d of the span's cursors:\n%s",
		title,
		len(missing),
		strings.join(missing, "\n", context.temp_allocator),
		loc = loc,
	)
}

// The probes of the span [start, end] of text, the source of src.main without markers, that miss the action.
@(private = "file")
reach_misses :: proc(
	src: ^Source,
	text: string,
	start, end: int,
	title: string,
	ctx: server.CodeActionContext,
) -> []string {
	// A seeded checker diagnostic belongs to the caller, so the probes' teardowns must keep it.
	seeded := seed_locked
	seed_locked = false
	defer seed_locked = seeded

	missing := make([dynamic]string, context.temp_allocator)
	for offset := start; offset <= end; offset += 1 {
		if offset < len(text) && !utf8.rune_start(text[offset]) {
			continue
		}
		for one_character in ([?]bool{false, true}) {
			main: string
			if one_character {
				if offset == len(text) || text[offset] == '\n' {
					continue
				}
				_, width := utf8.decode_rune_in_string(text[offset:])
				main = strings.concatenate(
					{text[:offset], "{[", text[offset:offset + width], "]}", text[offset + width:]},
					context.temp_allocator,
				)
			} else {
				main = strings.concatenate({text[:offset], "{*}", text[offset:]}, context.temp_allocator)
			}

			probe := src^
			probe.main = main
			probe.document = nil
			probe.collections = clone_map(src.collections)
			probe.config.collections = clone_map(src.config.collections)
			if !offers_action(&probe, title, ctx) {
				append(&missing, describe_offset(text, offset, one_character))
			}
		}
	}
	return missing[:]

	clone_map :: proc(m: map[string]string) -> map[string]string {
		if m == nil {
			return nil
		}
		result := make(map[string]string, len(m))
		for k, v in m {
			result[k] = v
		}
		return result
	}
}

/*
	With ROLS_REACH_SWEEP set, every cursor test of an action also probes the rest of the token under its cursor:
	each offset of the identifier, keyword or directive, and the offset after it. Each miss prints one line,
	`REACH<TAB>title<TAB>probe`, on stderr. The sweep reports and never fails a test.
*/
reach_sweep :: proc(src: Source, title: string, ctx: server.CodeActionContext = {}) {
	if !REACH_SWEEP || len(src.main) == 0 || strings.contains(src.main, "{[") {
		return
	}
	at := strings.index(src.main, "{*}")
	if at < 0 {
		return
	}
	text := strings.concatenate({src.main[:at], src.main[at + 3:]}, context.temp_allocator)

	start, end := at, at
	for start > 0 && is_token_byte(text[start - 1]) {
		start -= 1
	}
	for end < len(text) && is_token_byte(text[end]) {
		end += 1
	}
	if start == end {
		return
	}

	src := src
	for miss in reach_misses(&src, text, start, end, title, ctx) {
		fmt.eprintf("REACH\t%s\t%s\n", title, miss)
	}

	is_token_byte :: proc(c: u8) -> bool {
		return(
			c == '_' ||
			c == '#' ||
			c >= 0x80 ||
			('a' <= c && c <= 'z') ||
			('A' <= c && c <= 'Z') ||
			('0' <= c && c <= '9') \
		)
	}
}

@(private = "file")
REACH_SWEEP :: #config(ROLS_REACH_SWEEP, false)

@(private = "file")
offers_action :: proc(src: ^Source, title: string, ctx: server.CodeActionContext) -> bool {
	range := source_remove_selection(src)

	setup(src)
	defer teardown(src)

	// Other files resolve names from the open document through the index.
	if len(src.files) > 1 {
		server.collect_symbols(&server.indexer.index.collection, src.document.ast, src.document.uri.uri)
	}

	actions, ok := server.get_code_actions(src.document, ctx, range, &src.config, package_files(src))
	if !ok {
		return false
	}
	for action in actions {
		if action.title == title {
			return true
		}
	}
	return false
}

// `line:column` (1-based) of the offset, the probe kind, and its line with `|` at the offset.
@(private = "file")
describe_offset :: proc(text: string, offset: int, one_character: bool) -> string {
	position := common.get_relative_token_position(offset, transmute([]u8)text, 0)
	line_start := strings.last_index_byte(text[:offset], '\n') + 1
	line_end := strings.index_byte(text[offset:], '\n')
	line_end = line_end < 0 ? len(text) : offset + line_end
	kind := one_character ? "1-char" : "cursor"
	return fmt.tprintf(
		"  %d:%d %s  %s|%s",
		position.line + 1,
		position.character + 1,
		kind,
		strings.trim_left_space(text[line_start:offset]),
		text[offset:line_end],
	)
}
