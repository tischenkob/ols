package server

import "core:odin/ast"
import "core:slice"
import "core:strings"

import "src:common"

@(private = "file")
IGNORE_MARK :: "ols:ignore"

// The codes that each `// ols:ignore CODE[,CODE…] [reason]` comment of file names, keyed by the 0-based line they
// apply to: the comment's own line after code, or the next line when the comment is alone on its line. A comment
// without a code names nothing.
lint_suppressions :: proc(file: ^ast.File, allocator := context.temp_allocator) -> map[int][]string {
	suppressions := make(map[int][]string, allocator)
	for group in file.comments {
		for tok in group.list {
			if !strings.has_prefix(tok.text, "//") do continue
			rest := strings.trim_left_space(tok.text[2:])
			if !strings.has_prefix(rest, IGNORE_MARK) do continue
			rest = rest[len(IGNORE_MARK):]
			// `// ols:ignored` is not the mark.
			if rest == "" || (rest[0] != ' ' && rest[0] != '\t') do continue
			rest = strings.trim_left_space(rest)
			if end := strings.index_any(rest, " \t\r"); end >= 0 do rest = rest[:end]

			codes := make([dynamic]string, allocator)
			for code in strings.split_iterator(&rest, ",") {
				if code != "" do append(&codes, code)
			}
			if len(codes) == 0 do continue

			line := tok.pos.line - 1
			if alone_on_line(file.src, tok.pos.offset) do line += 1
			if existing, ok := suppressions[line]; ok {
				suppressions[line] = slice.concatenate([][]string{existing, codes[:]}, allocator)
			} else {
				suppressions[line] = codes[:]
			}
		}
	}
	return suppressions
}

lint_suppressed :: proc(suppressions: map[int][]string, diagnostic: Diagnostic) -> bool {
	return slice.contains(suppressions[diagnostic.range.start.line], diagnostic.code)
}

// diags without the suppressed diagnostics, filtered in place.
filter_suppressed :: proc(file: ^ast.File, diags: []Diagnostic, config: ^common.Config) -> []Diagnostic {
	if !config.enable_lint_suppression || len(diags) == 0 do return diags
	suppressions := lint_suppressions(file)
	if len(suppressions) == 0 do return diags
	kept := 0
	for diagnostic in diags {
		if lint_suppressed(suppressions, diagnostic) do continue
		diags[kept] = diagnostic
		kept += 1
	}
	return diags[:kept]
}

// Whether an `// ols:ignore Unused` comment suppresses the unused import imp.
unused_import_suppressed :: proc(document: ^Document, imp: Package, config: ^common.Config) -> bool {
	if !config.enable_lint_suppression do return false
	diagnostic := Diagnostic {
		range = common.get_token_range(imp.import_decl, document.ast.src),
		code  = "Unused",
	}
	return lint_suppressed(lint_suppressions(&document.ast), diagnostic)
}

@(private = "file")
alone_on_line :: proc(src: string, offset: int) -> bool {
	for i := offset - 1; i >= 0; i -= 1 {
		switch src[i] {
		case '\n':
			return true
		case ' ', '\t':
		case:
			return false
		}
	}
	return true
}
