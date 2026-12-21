package server

import "core:fmt"
import "core:odin/ast"

import "src:common"

lint_simplify_hints :: proc(ctx: ^LintContext, node: ^ast.Node, diags: ^[dynamic]Diagnostic) {
	if !ctx.config.enable_lint_simplify && !ctx.config.enable_lint_use_stdlib do return
	if ctx.document.ast.syntax_error_count != 0 do return

	#partial switch n in node.derived {
	case ^ast.Block_Stmt:
		for i in 1 ..< len(n.stmts) {
			decl, is_decl := n.stmts[i - 1].derived.(^ast.Value_Decl)
			if !is_decl || !decl.is_mutable || decl.is_using || len(decl.names) != 1 do continue
			name, is_name := decl.names[0].derived.(^ast.Ident)
			if !is_name || name.name == "_" do continue
			stmt := n.stmts[i]
			if ctx.config.enable_lint_simplify do redundant_address_deref(ctx, decl, name, stmt, diags)
			if ctx.config.enable_lint_use_stdlib {
				if loop, is_range := stmt.derived.(^ast.Range_Stmt); is_range {
					append_loop(ctx, decl, name, loop, diags)
				}
			}
		}
	case ^ast.If_Stmt:
		if ctx.config.enable_lint_simplify do redundant_nil_loop_guard(ctx, n, diags)
	}
}

// A pointer initialized from a variable's address is non-nil in the next statement,
// provided nothing else runs before the address expression.
@(private = "file")
redundant_address_deref :: proc(
	ctx: ^LintContext,
	decl: ^ast.Value_Decl,
	name: ^ast.Ident,
	stmt: ^ast.Stmt,
	diags: ^[dynamic]Diagnostic,
) {
	if len(decl.values) != 1 do return
	if decl.type != nil {
		if _, is_pointer := decl.type.derived.(^ast.Pointer_Type); !is_pointer do return
	}
	initial, is_unary := ast.unparen_expr(decl.values[0]).derived.(^ast.Unary_Expr)
	if !is_unary || initial.op.kind != .And do return
	target, is_target := ast.unparen_expr(initial.expr).derived.(^ast.Ident)
	if !is_target do return

	values: []^ast.Expr
	#partial switch s in stmt.derived {
	case ^ast.Value_Decl:
		values = s.values
	case ^ast.Return_Stmt:
		values = s.results
	case ^ast.Assign_Stmt:
		if s.op.kind != .Eq || len(s.lhs) != 1 do return
		if _, is_ident := s.lhs[0].derived.(^ast.Ident); !is_ident do return
		values = s.rhs
	}
	if len(values) != 1 do return
	address, is_address := ast.unparen_expr(values[0]).derived.(^ast.Unary_Expr)
	if !is_address || address.op.kind != .And do return
	deref, is_deref := ast.unparen_expr(address.expr).derived.(^ast.Deref_Expr)
	if !is_deref do return
	pointer, is_ident := ast.unparen_expr(deref.expr).derived.(^ast.Ident)
	if !is_ident || pointer.name != name.name do return

	p := simplify_hint_symbol(ctx, pointer)
	t := simplify_hint_symbol(ctx, target)
	if p == nil || t == nil || p.type != .Variable || t.type != .Variable || p.pointers <= 0 do return
	if .Mutable not_in t.flags || t.flags & {.Soa, .SoaPointer} != {} do return
	if hint_local_declaration(ctx, pointer).ident != name || hint_local_declaration(ctx, target).through_using do return

	append(diags, Diagnostic {
		range = common.get_token_range(address, ctx.src),
		severity = .Hint,
		code = "redundant-address-deref",
		message = fmt.tprintf("use %s directly", pointer.name),
		tags = unnecessary_tags,
	})
}

// A just-declared, zero-initialized dynamic array has no backing storage to overlap the source.
@(private = "file")
append_loop :: proc(
	ctx: ^LintContext,
	decl: ^ast.Value_Decl,
	name: ^ast.Ident,
	loop: ^ast.Range_Stmt,
	diags: ^[dynamic]Diagnostic,
) {
	if decl.type == nil || len(decl.values) != 0 || len(decl.attributes) != 0 do return
	array, is_array := decl.type.derived.(^ast.Dynamic_Array_Type)
	if !is_array || array.tag != nil do return
	if loop.init != nil || loop.label != nil || loop.reverse || len(loop.vals) != 1 do return
	if loop.expr == nil || loop.body == nil do return
	value, is_value := loop.vals[0].derived.(^ast.Ident)
	if !is_value || value.name == "_" || value.name == name.name do return
	source, is_source := ast.unparen_expr(loop.expr).derived.(^ast.Ident)
	if !is_source || source.name == name.name do return

	body, is_block := loop.body.derived.(^ast.Block_Stmt)
	if !is_block || len(body.stmts) != 1 do return
	expr, is_expr := body.stmts[0].derived.(^ast.Expr_Stmt)
	if !is_expr do return
	call, is_call := expr.expr.derived.(^ast.Call_Expr)
	if !is_call || len(call.args) != 2 || call.ellipsis.kind == .Ellipsis do return
	callee, is_callee := call.expr.derived.(^ast.Ident)
	if !is_callee || callee.name != "append" do return
	address, is_address := ast.unparen_expr(call.args[0]).derived.(^ast.Unary_Expr)
	if !is_address || address.op.kind != .And do return
	destination, is_destination := ast.unparen_expr(address.expr).derived.(^ast.Ident)
	arg, is_arg := ast.unparen_expr(call.args[1]).derived.(^ast.Ident)
	if !is_destination || destination.name != name.name || !is_arg || arg.name != value.name do return

	target := simplify_hint_symbol(ctx, callee)
	if target == nil || target.pkg != "$builtin" do return
	if shadow := hint_local_declaration(ctx, callee); shadow.ident != nil || shadow.through_using do return
	if _, shadowed := lookup(callee.name, ctx.document.package_name, ctx.document.fullpath); shadowed do return

	src := simplify_hint_symbol(ctx, source)
	if src == nil || src.type != .Variable || src.pointers != 0 || .Mutable not_in src.flags do return
	if src.flags & {.Soa, .Simd, .Parameter} != {} do return
	if _, is_fixed := src.value.(SymbolFixedArrayValue); !is_fixed do return
	if hint_local_declaration(ctx, source).through_using do return

	element := simplify_hint_symbol(ctx, arg)
	destination_element := simplify_hint_symbol(ctx, array.elem)
	if !same_append_element(element, destination_element) do return

	append(diags, Diagnostic {
		range = common.get_token_range(loop, ctx.src),
		severity = .Hint,
		code = "append-loop",
		message = fmt.tprintf(
			"consider append(&%s, ..%s[:]); allocation failure can leave different results",
			destination.name, source.name,
		),
		tags = unnecessary_tags,
	})
}

@(private = "file")
same_append_element :: proc(src, dst: ^Symbol) -> bool {
	if src == nil || dst == nil || src.pointers != 0 || dst.pointers != 0 do return false
	if .Distinct in src.flags || .Distinct in dst.flags do return false
	a, is_a := src.value.(SymbolBasicValue)
	b, is_b := dst.value.(SymbolBasicValue)
	return is_a && is_b && a.ident != nil && b.ident != nil && a.ident.name == b.ident.name
}

@(private = "file")
redundant_nil_loop_guard :: proc(ctx: ^LintContext, stmt: ^ast.If_Stmt, diags: ^[dynamic]Diagnostic) {
	if stmt.init != nil || stmt.label != nil || stmt.else_stmt != nil || stmt.cond == nil || stmt.body == nil do return
	cmp, is_cmp := ast.unparen_expr(stmt.cond).derived.(^ast.Binary_Expr)
	if !is_cmp || cmp.op.kind != .Not_Eq do return
	left, is_left := ast.unparen_expr(cmp.left).derived.(^ast.Ident)
	right, is_right := ast.unparen_expr(cmp.right).derived.(^ast.Ident)
	if !is_left || !is_right do return
	if left.name == "nil" do left, right = right, left
	if right.name != "nil" do return
	if shadow := hint_local_declaration(ctx, right); shadow.ident != nil || shadow.through_using do return

	body, is_block := stmt.body.derived.(^ast.Block_Stmt)
	if !is_block || len(body.stmts) != 1 do return
	loop, is_range := body.stmts[0].derived.(^ast.Range_Stmt)
	if !is_range || loop.init != nil || loop.expr == nil || loop.body == nil do return
	iterated, is_ident := ast.unparen_expr(loop.expr).derived.(^ast.Ident)
	if !is_ident || iterated.name != left.name do return

	checked := simplify_hint_symbol(ctx, left)
	slice := simplify_hint_symbol(ctx, iterated)
	if checked == nil || slice == nil || checked.type != .Variable || checked.pointers != 0 do return
	if .Local not_in checked.flags do return
	check_decl := hint_local_declaration(ctx, left)
	range_decl := hint_local_declaration(ctx, iterated)
	if check_decl.ident == nil || check_decl.through_using || range_decl.through_using do return
	if check_decl.ident != range_decl.ident do return
	if _, is_slice := checked.value.(SymbolSliceValue); !is_slice do return

	append(diags, Diagnostic {
		range = common.get_token_range(stmt.cond, ctx.src),
		severity = .Hint,
		code = "redundant-nil-loop-guard",
		message = "a range over a nil slice has no iterations",
		tags = unnecessary_tags,
	})
}

@(private = "file")
simplify_hint_symbol :: proc(ctx: ^LintContext, node: ^ast.Node) -> ^Symbol {
	entry, found := lint_symbols(ctx)[uintptr(node)]
	if !found || entry.is_unresolved do return nil
	return entry.symbol
}

@(private = "file")
hint_local_declaration :: proc(ctx: ^LintContext, ident: ^ast.Ident) -> Visible_Decl {
	top := top_level_stmt_at(ctx.document.ast.decls[:], ident.pos.offset)
	if top == nil do return {}
	return visible_declaration(ctx, top, ident.name, ident.pos.offset)
}
