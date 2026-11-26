#+private file
package server

import "src:common"

// Set while add_reach_actions runs get_code_actions at the extra cursors, so the nested calls add none of their own
// and leave make_titles_distinct to the outer call. Thread-local like the indexer, as the test runner runs requests
// on several threads.
@(thread_local)
reaching: bool

/*
	Adds the actions at the cursor that a user means at `range`, the normalized range of a code action request:

	- at the end of a line's code, or on a `{` that ends the line: the first token of the line;
	- on a selection of exactly one identifier or keyword: a cursor at its start, and the first token of the line
	  when the word ends the line's code;
	- in a `#partial` or `#reverse` directive, or on a selection of exactly that directive: the start of the next token.

	Each action whose title `actions` does not offer yet is appended. Returns true inside such a nested call.
*/
@(private = "package")
add_reach_actions :: proc(
	document: ^Document,
	ctx: CodeActionContext,
	range: common.Range,
	config: ^common.Config,
	files: []Package_File,
	actions: ^[dynamic]CodeAction,
) -> (
	nested: bool,
) {
	if reaching {
		return true
	}
	text := document.text[:document.used_text]
	absolute, ok := common.get_absolute_range(range, text)
	if !ok {
		return false
	}

	cursors: [2]int
	count := 0
	if absolute.start == absolute.end {
		if first, ok := line_end_cursor(text, absolute.start); ok {
			cursors[count] = first
			count += 1
		}
		if next, ok := directive_cursor(text, absolute.start); ok {
			cursors[count] = next
			count += 1
		}
	} else if range.start.line == range.end.line {
		if is_one_word(text, absolute.start, absolute.end) {
			cursors[count] = absolute.start
			count += 1
			// The last word of a line also offers what the cursor after it offers.
			if first, ok := line_end_cursor(text, absolute.end); ok && first != absolute.start {
				cursors[count] = first
				count += 1
			}
		} else if text[absolute.start] == '#' && is_one_word(text, absolute.start + 1, absolute.end) {
			if next, ok := directive_cursor(text, absolute.start); ok {
				cursors[count] = next
				count += 1
			}
		}
	}
	if count == 0 {
		return false
	}

	offered := make(map[string]struct{}, context.temp_allocator)
	for action in actions {
		offered[action.title] = {}
	}

	reaching = true
	defer reaching = false
	for offset in cursors[:count] {
		position := common.get_relative_token_position(offset, text, 0)
		extra, extra_ok := get_code_actions(document, ctx, {position, position}, config, files)
		if !extra_ok {
			continue
		}
		for action in extra {
			if action.title not_in offered {
				append(actions, action)
			}
		}
		// Titles of this cursor's actions count as offered for the next cursor, which must not add them again.
		for action in extra {
			offered[action.title] = {}
		}
	}
	return false
}

// The first token of the line when `offset` is at the end of its code, with only blanks or a `//` comment after it,
// or on a `{` that ends the line.
line_end_cursor :: proc(text: []u8, offset: int) -> (int, bool) {
	line_start := offset
	for line_start > 0 && text[line_start - 1] != '\n' {
		line_start -= 1
	}
	first := line_start
	for first < offset && is_blank(text[first]) {
		first += 1
	}
	if first == offset || text[first] == '/' && first + 1 < len(text) && text[first + 1] == '/' {
		return 0, false
	}

	after := offset
	if after < len(text) && text[after] == '{' {
		after += 1
	}
	for after < len(text) && is_blank(text[after]) {
		after += 1
	}
	at_end :=
		after == len(text) ||
		text[after] == '\n' ||
		text[after] == '\r' ||
		text[after] == '/' && after + 1 < len(text) && text[after + 1] == '/'
	return first, at_end
}

// The start of the token after a `#partial` or `#reverse` directive that holds `offset`, its end included.
directive_cursor :: proc(text: []u8, offset: int) -> (int, bool) {
	hash := offset
	for hash > 0 && is_word_byte(text[hash - 1]) {
		hash -= 1
	}
	if hash < len(text) && text[hash] != '#' && hash > 0 && text[hash - 1] == '#' {
		hash -= 1
	}
	if hash >= len(text) || text[hash] != '#' {
		return 0, false
	}
	end := hash + 1
	for end < len(text) && is_word_byte(text[end]) {
		end += 1
	}
	if offset > end {
		return 0, false
	}
	name := string(text[hash + 1:end])
	if name != "partial" && name != "reverse" {
		return 0, false
	}
	next := end
	for next < len(text) && (is_blank(text[next]) || text[next] == '\n' || text[next] == '\r') {
		next += 1
	}
	return next, next < len(text)
}

// Whether text[start:end] is one identifier or keyword, with no word character on either side.
is_one_word :: proc(text: []u8, start, end: int) -> bool {
	if '0' <= text[start] && text[start] <= '9' {
		return false
	}
	for c in text[start:end] {
		if !is_word_byte(c) {
			return false
		}
	}
	return (start == 0 || !is_word_byte(text[start - 1])) && (end == len(text) || !is_word_byte(text[end]))
}

is_word_byte :: proc(c: u8) -> bool {
	return c == '_' || c >= 0x80 || 'a' <= c && c <= 'z' || 'A' <= c && c <= 'Z' || '0' <= c && c <= '9'
}

is_blank :: proc(c: u8) -> bool {
	return c == ' ' || c == '\t'
}
