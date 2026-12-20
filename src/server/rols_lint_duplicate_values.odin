package server

import "core:fmt"
import "core:odin/ast"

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
		if len(n.elems) < 2 do return
		// The implicit selector resolves to its enclosing bit set even in a shorthand literal.
		seen: map[string]struct{}
		for elem in n.elems {
			member := elem.derived.(^ast.Implicit_Selector_Expr) or_continue
			resolved := lint_symbols(ctx)[uintptr(elem)] or_continue
			if resolved.is_unresolved || resolved.symbol == nil do continue
			if _, ok := resolved.symbol.value.(SymbolBitSetValue); !ok do continue
			if seen == nil do seen = make(map[string]struct{}, len(n.elems), context.temp_allocator)
			name := member.field.name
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
}
