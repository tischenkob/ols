package server

import "core:fmt"
import "core:odin/ast"
import "core:slice"

import "src:common"

lint_duplicate_values :: proc(ctx: ^LintContext, node: ^ast.Node, diags: ^[dynamic]Diagnostic) {
	if !ctx.config.enable_lint_duplicate_values || ctx.document.ast.syntax_error_count != 0 do return
	#partial switch n in node.derived {
	case ^ast.Enum_Type:
		seen := make(map[int]struct{}, len(n.fields), context.temp_allocator)
		for field in n.fields {
			pair := field.derived.(^ast.Field_Value) or_continue
			value := int_literal(pair.value) or_continue
			if value in seen {
				append(diags, Diagnostic {
					range = common.get_token_range(pair.field, ctx.src),
					severity = .Warning,
					code = "duplicate-enum-value",
					message = fmt.tprintf("enum value %d is already in use", value),
				})
			}
			seen[value] = {}
		}
	case ^ast.Comp_Lit:
		lint_duplicate_bit_set(ctx, n, n.type, diags)
	case ^ast.Value_Decl:
		if n.type == nil do return
		for value in n.values do lint_shorthand_bit_set(ctx, value, n.type, diags)
	case ^ast.Assign_Stmt:
		if n.op.kind != .Eq || len(n.lhs) != len(n.rhs) do return
		for value, i in n.rhs do lint_shorthand_bit_set(ctx, value, n.lhs[i], diags)
	}
}

// A shorthand literal with a resolved implicit member is handled when the visitor reaches the literal.
@(private = "file")
lint_shorthand_bit_set :: proc(ctx: ^LintContext, value, type: ^ast.Expr, diags: ^[dynamic]Diagnostic) {
	lit, is_lit := value.derived.(^ast.Comp_Lit)
	if !is_lit || lit.type != nil || len(lit.elems) < 2 do return
	if _, ok := implicit_bit_set(ctx, lit); ok do return
	lint_duplicate_bit_set(ctx, lit, type, diags)
}

@(private = "file")
lint_duplicate_bit_set :: proc(ctx: ^LintContext, lit: ^ast.Comp_Lit, type: ^ast.Expr, diags: ^[dynamic]Diagnostic) {
	if len(lit.elems) < 2 do return
	seen: map[string]struct{}
	enum_symbol: Symbol
	tried_enum := false
	for elem in lit.elems {
		name: string
		#partial switch member in elem.derived {
		case ^ast.Implicit_Selector_Expr:
			if member.field == nil do continue
			// The resolver validates the member and returns the enclosing bit set.
			symbol := duplicate_value_symbol(ctx, elem) or_continue
			if _, ok := symbol.value.(SymbolBitSetValue); !ok do continue
			name = member.field.name
		case ^ast.Selector_Expr:
			if member.op.kind != .Period || member.field == nil do continue
			#partial switch expr in member.expr.derived {
			case ^ast.Ident:
			case ^ast.Selector_Expr:
				pkg := duplicate_value_symbol(ctx, expr.expr) or_continue
				if pkg.type != .Package do continue
			case:
				continue
			}
			qualifier := duplicate_value_symbol(ctx, member.expr) or_continue
			fields := qualifier.value.(SymbolEnumValue) or_continue
			if qualifier.pointers != 0 || qualifier.flags & {.Variable, .Mutable, .Parameter} != {} do continue

			if !tried_enum {
				enum_symbol = bit_set_member_enum(ctx, lit, type) or_else {}
				tried_enum = true
			}
			expected := enum_symbol.value.(SymbolEnumValue) or_continue
			if fields.uri != expected.uri do continue
			name = member.field.name
			index := slice.linear_search(fields.names, name) or_continue
			expected_index := slice.linear_search(expected.names, name) or_continue
			if index >= len(fields.ranges) || expected_index >= len(expected.ranges) do continue
			// Aliases share the enum's member declarations.
			if fields.ranges[index] != expected.ranges[expected_index] do continue
			if .Distinct in (qualifier.flags | enum_symbol.flags) && qualifier.range != enum_symbol.range do continue
		case:
			continue
		}
		if seen == nil do seen = make(map[string]struct{}, len(lit.elems), context.temp_allocator)
		if name in seen {
			append(diags, Diagnostic {
				range = common.get_token_range(elem, ctx.src),
				severity = .Warning,
				code = "duplicate-bit-set-value",
				message = fmt.tprintf("bit-set member '.%s' appears more than once", name),
			})
		}
		seen[name] = {}
	}
}

@(private = "file")
duplicate_value_symbol :: proc(ctx: ^LintContext, node: ^ast.Node) -> (symbol: ^Symbol, ok: bool) {
	resolved := lint_symbols(ctx)[uintptr(node)] or_return
	return resolved.symbol, !resolved.is_unresolved && resolved.symbol != nil
}

@(private = "file")
implicit_bit_set :: proc(ctx: ^LintContext, lit: ^ast.Comp_Lit) -> (^Symbol, bool) {
	for elem in lit.elems {
		if _, implicit := elem.derived.(^ast.Implicit_Selector_Expr); !implicit do continue
		if symbol, ok := duplicate_value_symbol(ctx, elem); ok {
			if _, is_set := symbol.value.(SymbolBitSetValue); is_set do return symbol, true
		}
	}
	return nil, false
}

@(private = "file")
bit_set_member_enum :: proc(ctx: ^LintContext, lit: ^ast.Comp_Lit, type: ^ast.Expr) -> (member_enum: Symbol, ok: bool) {
	if type == nil {
		symbol := implicit_bit_set(ctx, lit) or_return
		return resolve_bit_set_member_enum(ctx, symbol)
	}
	if set, inline := type.derived.(^ast.Bit_Set_Type); inline {
		symbol := duplicate_value_symbol(ctx, set.elem) or_return
		return symbol^, true
	}
	symbol := duplicate_value_symbol(ctx, type) or_return
	if symbol.pointers != 0 do return {}, false
	if lit.type != nil && .Variable in symbol.flags do return {}, false
	return resolve_bit_set_member_enum(ctx, symbol)
}

@(private = "file")
resolve_bit_set_member_enum :: proc(ctx: ^LintContext, symbol: ^Symbol) -> (member_enum: Symbol, ok: bool) {
	set := symbol.value.(SymbolBitSetValue) or_return
	if element, ok := duplicate_value_symbol(ctx, set.expr); ok do return element^, true
	if .Local in symbol.flags do return {}, false

	ast_context := ctx.ast_context^
	ast_context.recursion_map = make(map[rawptr]struct{}, context.temp_allocator)
	ast_context.generic_recursion_map = make(map[rawptr]struct{}, context.temp_allocator)
	ast_context.call_expr_recursion_cache = make(map[rawptr]SymbolResult, context.temp_allocator)
	ast_context.enum_value_cache = nil
	ast_context.current_package = symbol.pkg
	ast_context.use_locals = false
	resolved := resolve_type_expression(&ast_context, set.expr) or_return
	return resolved, .Fallback not_in resolved.flags
}
