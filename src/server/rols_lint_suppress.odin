package server

import "core:fmt"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:reflect"
import "core:slice"
import "core:strings"

import "src:common"

@(private = "file")
IGNORE_MARK :: "ols:ignore"

@(private = "file")
Lint_Suppression :: struct {
	comment:     tokenizer.Token,
	target_line: int,
	codes:       []string,
}

// Each directive targets its own line after code or the next line when the comment stands alone.
@(private = "file")
lint_suppressions :: proc(
	file: ^ast.File,
	directives: ^[dynamic]Lint_Suppression = nil,
	allocator := context.temp_allocator,
) -> map[int][]string {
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
				if code != "" && !slice.contains(codes[:], code) do append(&codes, code)
			}
			if len(codes) == 0 do continue

			line := tok.pos.line - 1
			if alone_on_line(file.src, tok.pos.offset) do line += 1
			if directives != nil do append(directives, Lint_Suppression{tok, line, codes[:]})
			if existing, ok := suppressions[line]; ok {
				suppressions[line] = slice.concatenate([][]string{existing, codes[:]}, allocator)
			} else {
				suppressions[line] = codes[:]
			}
		}
	}
	return suppressions
}

@(private = "package")
suppress_document_lints :: proc(w: ^Walker) -> []Diagnostic {
	diags := w.diags[:]
	if !w.ctx.config.enable_lint_suppression do return diags
	file := &w.ctx.document.ast
	if w.inactive > 0 || file.syntax_error_count > 0 do return filter_suppressed(file, diags, w.ctx.config)

	directives := make([dynamic]Lint_Suppression, context.temp_allocator)
	suppressions := lint_suppressions(file, &directives)
	if len(directives) == 0 do return diags

	append(&w.diags, ..unused_suppression_hints(w, directives[:], suppressions))
	return filter_lint_suppressions(suppressions, w.diags[:])
}

@(private = "file")
unused_suppression_hints :: proc(
	w: ^Walker,
	directives: []Lint_Suppression,
	suppressions: map[int][]string,
) -> []Diagnostic {
	Target :: struct {
		line: int,
		code: string,
	}
	used := make(map[Target]struct{}, context.temp_allocator)
	for diagnostic in w.diags {
		if lint_suppressed(suppressions, diagnostic) {
			used[{diagnostic.range.start.line, diagnostic.code}] = {}
		}
	}

	// A resolved lint can stay silent when it finds an unresolved name or a platform fallback.
	uncertain := make(map[int]struct{}, context.temp_allocator)
	for _, entry in (w.ctx.symbols.? or_else nil) {
		if (entry.is_unresolved || entry.symbol == nil) && entry.node != nil {
			uncertain[entry.node.pos.line - 1] = {}
		}
	}
	for _, entry in w.ctx.fallbacks {
		uncertain[entry.node.pos.line - 1] = {}
	}

	hints := make([dynamic]Diagnostic, context.temp_allocator)
	for directive in directives {
		line := directive.target_line
		comment_line := directive.comment.pos.line - 1
		if line in uncertain do continue
		if in_spans(w.inactive_lines[:], line) || in_spans(w.inactive_lines[:], comment_line) do continue
		if line != comment_line {
			after_comment := w.ctx.src[directive.comment.pos.offset + len(directive.comment.text):]
			newline := strings.index_byte(after_comment, '\n')
			if newline < 0 || newline + 1 == len(after_comment) do continue
		}
		for code in directive.codes {
			if code == "unused-suppression" || code == "Unused" || code == "unused-declaration" do continue
			if (Target{line, code}) in used do continue
			rule := lint_rule(code) or_continue
			enabled := reflect.struct_field_value_by_name(w.ctx.config^, rule.config_key).(bool) or_continue
			if !enabled do continue

			// The code is a substring of the comment and registered codes are ASCII.
			pos := directive.comment.pos
			delta := int(uintptr(raw_data(code)) - uintptr(raw_data(directive.comment.text)))
			pos.offset += delta
			pos.column += delta
			start := common.token_pos_to_position(pos, w.ctx.src)
			append(&hints, Diagnostic{
				range = {start, {start.line, start.character + len(code)}},
				severity = .Hint,
				code = "unused-suppression",
				message = fmt.tprintf("Suppression for %s is unused", code),
				tags = unnecessary_tags,
			})
		}
	}
	return hints[:]
}

lint_suppressed :: proc(suppressions: map[int][]string, diagnostic: Diagnostic) -> bool {
	return slice.contains(suppressions[diagnostic.range.start.line], diagnostic.code)
}

// diags without the suppressed diagnostics, filtered in place.
filter_suppressed :: proc(file: ^ast.File, diags: []Diagnostic, config: ^common.Config) -> []Diagnostic {
	if !config.enable_lint_suppression || len(diags) == 0 do return diags
	return filter_lint_suppressions(lint_suppressions(file), diags)
}

@(private = "file")
filter_lint_suppressions :: proc(suppressions: map[int][]string, diags: []Diagnostic) -> []Diagnostic {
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
