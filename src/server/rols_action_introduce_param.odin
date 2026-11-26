#+private file

package server

import "core:odin/ast"
import "core:slice"
import "core:strings"

// A constant expression in a top-level procedure becomes a new last parameter, and every caller
// passes it. Constants only: an expression over locals would need rewriting per caller.
@(private = "package")
add_introduce_param_action :: proc(ctx: ^ActionContext) {
	if !ctx.config.enable_code_action_introduce_param {
		return
	}
	function := ctx.position_context.function
	if function == nil || function.body == nil {
		return
	}
	decl, is_top := proc_decl_of(ctx.document, function)
	if !is_top || signature_problem(decl, function) != "" {
		return
	}

	src := ctx.document.ast.src
	start, end := trim_selection(src, ctx.range.start, ctx.range.end)

	list, found := find_stmt_list_at(function.body, start, end)
	if !found || list.first != list.last {
		return
	}
	stmt := list.stmts[list.first]
	if stmt.pos.offset > start || end > stmt.end.offset {
		return
	}
	if value_decl, is_decl := stmt.derived.(^ast.Value_Decl); is_decl && !value_decl.is_mutable {
		return
	}

	candidates := constants_at(ctx, stmt, start, end)
	if len(candidates) == 0 {
		return
	}

	params := function.type.params
	// The parser leaves Field_List.close unset; with no fields the first `)` after `proc` closes the list.
	close := function.type.pos.offset + strings.index_byte(src[function.type.pos.offset:], ')')
	// The action edits one declaration, so the targets that build a platform variant would break.
	h := Call_Hierarchy{ctx.files, make(map[string]^Document, context.temp_allocator)}
	if len(top_level_variants(&h, ctx.document, decl)) > 0 {
		return
	}
	sites, _, sites_ok := find_call_sites(ctx.document, decl, len(param_names(function)), ctx.files)
	if !sites_ok {
		return
	}

	for candidate in candidates {
		// A caller in another package may not be able to name what a selector or a call refers to.
		if holds_selector_or_call(candidate.node) {
			continue
		}
		expr, parent := cast(^ast.Expr)candidate.node, candidate.parent
		if ident, is_ident := expr.derived.(^ast.Ident); is_ident && !names_value(ctx, ident) {
			continue
		}

		base := strings.to_lower(const_name(ctx, expr, parent), context.temp_allocator)
		if base == "constant" {
			base = "value"
		}
		name := fresh_name(ctx, base, expr.pos)

		type, type_ok := argument_param_type(ctx, expr, parent)
		if !type_ok {
			symbol, resolved := resolve_type_expression(ctx.ast_context, expr)
			if !resolved {
				continue
			}
			// Untyped literals print as their default types only when marked mutable.
			symbol.flags += {.Mutable}
			type, type_ok = symbol_type_text(ctx.ast_context, symbol, name, require_import = true)
			if !type_ok {
				continue
			}
		}

		changes := make(Changes, context.temp_allocator)
		param := strings.concatenate({name, ": ", type}, context.temp_allocator)
		append_list_item(&changes, ctx.document, params.list, close, param)
		append_edit(&changes, ctx.document, expr.pos.offset, expr.end.offset, name)
		value := node_text(src, expr)
		for site in sites {
			append_list_item(&changes, site.document, site.call.args, site.call.close.offset, value)
		}
		append(
			ctx.actions,
			CodeAction{title = "Introduce parameter", kind = "refactor.rewrite", edit = workspace_edit(changes)},
		)
	}
}

// A type, a package or a procedure, builtin or declared, is no value a caller can pass: `copy` as a parameter
// would shadow the builtin in every call of it.
names_value :: proc(ctx: ^ActionContext, ident: ^ast.Ident) -> bool {
	reset_ast_context(ctx.ast_context)
	symbol, ok := resolve_type_identifier(ctx.ast_context, ident^)
	if !ok {
		return false
	}
	#partial switch _ in symbol.value {
	// A group that the call leaves ambiguous resolves to the aggregate of its candidates.
	case SymbolPackageValue, SymbolProcedureValue, SymbolProcedureGroupValue, SymbolAggregateValue:
		return false
	}
	return !declares_type(ctx, ident, symbol)
}

holds_selector_or_call :: proc(root: ^ast.Node) -> bool {
	found := false
	visitor := ast.Visitor {
		data = &found,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			#partial switch _ in node.derived {
			case ^ast.Selector_Expr, ^ast.Call_Expr, ^ast.Type_Cast:
				(^bool)(visitor.data)^ = true
				return nil
			}
			return visitor
		},
	}
	ast.walk(&visitor, root)
	return found
}

// The declared type of the parameter the expression is passed to. An untyped literal otherwise
// takes its own default type, which the callee then refuses.
argument_param_type :: proc(ctx: ^ActionContext, expr: ^ast.Expr, parent: ^ast.Node) -> (string, bool) {
	call, is_call := parent.derived.(^ast.Call_Expr)
	if !is_call {
		return "", false
	}
	index, is_arg := slice.linear_search(call.args, expr)
	if !is_arg {
		return "", false
	}
	symbol, resolved := resolve_type_expression(ctx.ast_context, call.expr)
	if !resolved {
		return "", false
	}
	callee, is_proc := symbol.value.(SymbolProcedureValue)
	if !is_proc {
		return "", false
	}
	params := field_types(callee.arg_types)
	if index >= len(params) || params[index] == nil {
		return "", false
	}
	set_ast_package_set_scoped(ctx.ast_context, symbol.pkg)
	param, param_ok := resolve_type_expression(ctx.ast_context, params[index])
	if !param_ok {
		return "", false
	}
	return symbol_type_text(ctx.ast_context, param, "", require_import = true)
}
