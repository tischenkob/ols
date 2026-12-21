package server

import "core:fmt"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:strconv"
import "core:strings"

import "src:common"

lint_no_op :: proc(ctx: ^LintContext, node: ^ast.Node, diags: ^[dynamic]Diagnostic) {
	if !ctx.config.enable_lint_no_op do return

	no_op_append(ctx, node, diags)

	#partial switch n in node.derived {
	case ^ast.Binary_Expr:
		no_op_arithmetic(ctx, n, diags)
		no_op_literal_division(ctx, n, diags)
		no_op_address_nil(ctx, n, diags)
	case ^ast.Block_Stmt:
		almost_swapped(ctx, n.stmts, diags)
	case ^ast.Case_Clause:
		almost_swapped(ctx, n.body, diags)
	case ^ast.Assign_Stmt:
		misrefactored_assign_op(ctx, n, diags)
		no_op_compound_assign(ctx, n, diags)
	case ^ast.If_Stmt:
		no_op_empty_body(ctx, n.body, diags)
		no_op_empty_body(ctx, n.else_stmt, diags)
	case ^ast.For_Stmt:
		// `for {}` is a spin loop, and `for step() {}` does its work in the condition. A post statement
		// that assigns to anything the init does not declare, such as `for ; path[i] != '/'; i += 1 {}`
		// or `for i := 0; i < len(xs); n, i = n + 1, i + 1 {}`, changes state that outlives the loop.
		spins := n.init == nil && n.cond == nil && n.post == nil
		scans := n.post != nil && post_outlives_loop(n)
		if !spins && !scans && (n.cond == nil || !calls_procedure(ctx, n.cond)) {
			no_op_empty_body(ctx, n.body, diags)
		}
	case ^ast.Range_Stmt:
		no_op_empty_body(ctx, n.body, diags)
	}
}

// Reports whether the post statement of `loop` writes to something other than a name its init
// declares. A non-identifier target, such as `p^` or `xs[i]`, writes memory and counts as outliving.
// A post statement other than an assignment counts only when the init declares nothing.
@(private = "file")
post_outlives_loop :: proc(loop: ^ast.For_Stmt) -> bool {
	if loop.init == nil do return true
	decl, declares := loop.init.derived.(^ast.Value_Decl)
	if !declares do return true
	assign, assigns := loop.post.derived.(^ast.Assign_Stmt)
	if !assigns do return false
	outer: for lhs in assign.lhs {
		ident, is_ident := lhs.derived.(^ast.Ident)
		if !is_ident do return true
		for name in decl.names {
			if declared, named := name.derived.(^ast.Ident); named && declared.name == ident.name do continue outer
		}
		return true
	}
	return false
}

// The literal operand that leaves the other side unchanged: `x + 0`, `x * 1`, `x << 0`.
@(private = "file")
identity_operand :: proc(op: tokenizer.Token_Kind) -> (value: i64, ok: bool) {
	#partial switch op {
	case .Add, .Sub, .Or, .Xor, .Shl, .Shr:
		return 0, true
	case .Quo:
		// `1 * time.Millisecond` is a unit, so `* 1` is left alone.
		return 1, true
	}
	return
}

@(private = "file")
commutative :: proc(op: tokenizer.Token_Kind) -> bool {
	#partial switch op {
	case .Add, .Mul, .Or, .Xor, .And:
		return true
	}
	return false
}

// The literal operand that pins the result to 0 whatever the other side is.
@(private = "file")
zeroes_result :: proc(op: tokenizer.Token_Kind, value: i64) -> bool {
	#partial switch op {
	case .Mod, .Mod_Mod:
		return value == 1
	case .And, .Mul:
		return value == 0
	}
	return false
}

@(private = "file")
int_literal :: proc(expr: ^ast.Expr) -> (value: i64, ok: bool) {
	lit := expr.derived.(^ast.Basic_Lit) or_return
	if lit.tok.kind != .Integer do return
	return strconv.parse_i64_maybe_prefixed(lit.tok.text)
}

@(private = "file")
no_op_arithmetic :: proc(ctx: ^LintContext, bin: ^ast.Binary_Expr, diags: ^[dynamic]Diagnostic) {
	left, right := unparen(bin.left), unparen(bin.right)
	left_value, left_is_lit := int_literal(left)
	right_value, right_is_lit := int_literal(right)
	// Two literals fold at compile time; that is arithmetic, not a mistake.
	if left_is_lit && right_is_lit do return

	other: ^ast.Expr
	value: i64
	switch {
	case right_is_lit:
		other, value = left, right_value
	case left_is_lit && commutative(bin.op.kind):
		other, value = right, left_value
	case:
		return
	}

	if identity, ok := identity_operand(bin.op.kind); ok && identity == value {
		append(
			diags,
			Diagnostic {
				range = common.get_token_range(bin, ctx.src),
				severity = .Hint,
				code = "no-op-arithmetic",
				message = "this operation leaves the value unchanged",
				tags = unnecessary_tags,
			},
		)
		append(
			&ctx.fixes,
			Lint_Fix {
				bin.pos.offset,
				bin.end.offset,
				"Remove no-op arithmetic",
				node_text(ctx.src, other),
				"no-op-arithmetic",
			},
		)
		return
	}

	if zeroes_result(bin.op.kind, value) {
		append(
			diags,
			Diagnostic {
				range = common.get_token_range(bin, ctx.src),
				severity = .Warning,
				code = "no-op-arithmetic",
				message = "this expression is always 0",
			},
		)
	}
}

// A write to changed must leave the address intact. For example, after p = p.next,
// the expression p.next refers to a different field.
@(private = "file")
stable_location :: proc(ctx: ^LintContext, expr: ^ast.Expr, changed: ^ast.Expr = nil) -> bool {
	if expr == nil do return false
	e := unparen(expr)
	address_part :: proc(ctx: ^LintContext, part, changed: ^ast.Expr) -> bool {
		if part == nil do return false
		if changed != nil {
			if strip_space(node_text(ctx.src, unparen(part))) == strip_space(node_text(ctx.src, changed)) do return false
		}
		return stable_location(ctx, part, changed)
	}
	#partial switch n in e.derived {
	case ^ast.Ident:
		if n.name == "_" || n.name == "" do return false
		r, ok := lint_symbols(ctx)[uintptr(n)]
		return ok && !r.is_unresolved && r.symbol.type == .Variable
	case ^ast.Selector_Expr:
		if n.field == nil do return false
		r, ok := lint_symbols(ctx)[uintptr(n)]
		return ok && !r.is_unresolved && address_part(ctx, n.expr, changed)
	case ^ast.Deref_Expr:
		return address_part(ctx, n.expr, changed)
	case ^ast.Index_Expr:
		if n.index == nil || !address_part(ctx, n.expr, changed) do return false
		if _, literal := int_literal(unparen(n.index)); literal do return true
		if !address_part(ctx, n.index, changed) do return false
		return changed == nil || node_text(ctx.src, location_root(n.index)) != node_text(ctx.src, location_root(changed))
	}
	return false
}

// Two projections from one base may refer to the same storage, as in xs[xs[0]] and xs[0].
@(private = "file")
location_root :: proc(expr: ^ast.Expr) -> ^ast.Expr {
	expr := unparen(expr)
	#partial switch n in expr.derived {
	case ^ast.Index_Expr:
		return location_root(n.expr)
	case ^ast.Selector_Expr:
		if n.expr != nil do return location_root(n.expr)
	case ^ast.Deref_Expr:
		return location_root(n.expr)
	}
	return expr
}

@(private = "file")
almost_swapped :: proc(ctx: ^LintContext, stmts: []^ast.Stmt, diags: ^[dynamic]Diagnostic) {
	previous: ^ast.Assign_Stmt
	for stmt in stmts {
		assign, ok := stmt.derived.(^ast.Assign_Stmt)
		if !ok || assign.op.kind != .Eq || len(assign.lhs) != 1 || len(assign.rhs) != 1 {
			previous = nil
			continue
		}
		first := previous
		previous = assign
		if first == nil do continue
		a, b := unparen(first.lhs[0]), unparen(first.rhs[0])
		left, right := node_text(ctx.src, a), node_text(ctx.src, b)
		if left == right do continue
		if left != node_text(ctx.src, unparen(assign.rhs[0])) do continue
		if right != node_text(ctx.src, unparen(assign.lhs[0])) do continue
		if !stable_location(ctx, a, a) || !stable_location(ctx, b, a) do continue
		append(diags, Diagnostic {
			range = common.get_token_range(assign^, ctx.src),
			severity = .Warning,
			code = "almost-swapped",
			message = "this assignment copies the value back to its source, leaving both locations with the same value",
		})
	}
}

@(private = "file")
misrefactored_assign_op :: proc(ctx: ^LintContext, assign: ^ast.Assign_Stmt, diags: ^[dynamic]Diagnostic) {
	if len(assign.lhs) != 1 || len(assign.rhs) != 1 do return
	op := compound_base(assign.op.kind)
	if op == .Invalid do return
	bin, ok := unparen(assign.rhs[0]).derived.(^ast.Binary_Expr)
	if !ok || bin.op.kind != op || bin.right == nil do return
	if _, bad := bin.right.derived.(^ast.Bad_Expr); bad do return
	target := unparen(assign.lhs[0])
	name := node_text(ctx.src, target)
	if name != node_text(ctx.src, unparen(bin.left)) || !stable_location(ctx, target) do return
	append(diags, Diagnostic {
		range = common.get_token_range(assign^, ctx.src),
		severity = .Warning,
		code = "misrefactored-assign-op",
		message = fmt.tprintf("this applies %s twice and uses %s as the left operand both times", bin.op.text, name),
	})
}

@(private = "file")
no_op_compound_assign :: proc(ctx: ^LintContext, assign: ^ast.Assign_Stmt, diags: ^[dynamic]Diagnostic) {
	if len(assign.lhs) != 1 || len(assign.rhs) != 1 do return

	identity, ok := identity_operand(compound_base(assign.op.kind))
	if !ok do return
	value, is_lit := int_literal(unparen(assign.rhs[0]))
	if !is_lit || value != identity do return

	append(
		diags,
		Diagnostic {
			range = common.get_token_range(assign, ctx.src),
			severity = .Hint,
			code = "no-op-arithmetic",
			message = "this assignment leaves the value unchanged",
			tags = unnecessary_tags,
		},
	)
	start, end := whole_lines(ctx.src, assign.pos.offset, assign.end.offset)
	append(&ctx.fixes, Lint_Fix{start, end, "Remove no-op arithmetic", "", "no-op-arithmetic"})
}

@(private = "file")
compound_base :: proc(op: tokenizer.Token_Kind) -> tokenizer.Token_Kind {
	#partial switch op {
	case .Add_Eq:
		return .Add
	case .Sub_Eq:
		return .Sub
	case .Mul_Eq:
		return .Mul
	case .Quo_Eq:
		return .Quo
	case .Mod_Eq:
		return .Mod
	case .Mod_Mod_Eq:
		return .Mod_Mod
	case .And_Eq:
		return .And
	case .And_Not_Eq:
		return .And_Not
	case .Or_Eq:
		return .Or
	case .Xor_Eq:
		return .Xor
	case .Shl_Eq:
		return .Shl
	case .Shr_Eq:
		return .Shr
	}
	return .Invalid
}

@(private = "file")
no_op_literal_division :: proc(ctx: ^LintContext, bin: ^ast.Binary_Expr, diags: ^[dynamic]Diagnostic) {
	if bin.op.kind != .Quo do return
	left_value, left_ok := int_literal(unparen(bin.left))
	right_value, right_ok := int_literal(unparen(bin.right))
	if !left_ok || !right_ok || left_value >= right_value do return

	append(
		diags,
		Diagnostic {
			range = common.get_token_range(bin, ctx.src),
			severity = .Warning,
			code = "literal-division-zero",
			message = "integer division of literals is 0; add a decimal point for float division",
		},
	)
}

@(private = "file")
no_op_address_nil :: proc(ctx: ^LintContext, bin: ^ast.Binary_Expr, diags: ^[dynamic]Diagnostic) {
	if bin.op.kind != .Cmp_Eq && bin.op.kind != .Not_Eq do return
	left, right := unparen(bin.left), unparen(bin.right)
	if !(is_address_of(left) && is_nil(right)) && !(is_nil(left) && is_address_of(right)) do return

	append(
		diags,
		Diagnostic {
			range = common.get_token_range(bin, ctx.src),
			severity = .Warning,
			code = "address-nil-compare",
			message = "address of a variable is never nil",
		},
	)
}

@(private = "file")
is_address_of :: proc(expr: ^ast.Expr) -> bool {
	unary, is_unary := expr.derived.(^ast.Unary_Expr)
	return is_unary && unary.op.kind == .And
}

@(private = "file")
is_nil :: proc(expr: ^ast.Expr) -> bool {
	ident, is_ident := expr.derived.(^ast.Ident)
	return is_ident && ident.name == "nil"
}

// A procedure call other than a pure builtin such as `len(path)`, which cannot do the loop's work.
// A conversion like `int(x)` is no call. A callee that does not resolve counts as one.
@(private = "file")
calls_procedure :: proc(ctx: ^LintContext, expr: ^ast.Expr) -> bool {
	Data :: struct {
		ctx:   ^LintContext,
		found: bool,
	}
	data := Data {
		ctx = ctx,
	}
	visitor := ast.Visitor {
		data = &data,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil do return nil
			data := (^Data)(visitor.data)
			#partial switch call in node.derived {
			case ^ast.Selector_Call_Expr:
				data.found = true
				return nil
			case ^ast.Call_Expr:
				if ident, is_ident := call.expr.derived.(^ast.Ident); is_ident {
					switch ident.name {
					case "len", "cap", "size_of", "align_of", "type_of", "min", "max", "abs":
						return visitor
					}
				}
				if resolved, ok := lint_symbols(data.ctx)[uintptr(call.expr)]; ok && !resolved.is_unresolved {
					#partial switch _ in resolved.symbol.value {
					case SymbolProcedureValue, SymbolProcedureGroupValue:
					case:
						return visitor
					}
				}
				data.found = true
				return nil
			}
			return visitor
		},
	}
	ast.walk(&visitor, expr)
	return data.found
}

@(private = "file")
no_op_empty_body :: proc(ctx: ^LintContext, stmt: ^ast.Stmt, diags: ^[dynamic]Diagnostic) {
	if stmt == nil do return
	block, is_block := stmt.derived.(^ast.Block_Stmt)
	if !is_block || len(block.stmts) > 0 do return
	// A block kept only for a comment is deliberate.
	inner := ctx.src[block.open.offset + 1:block.close.offset]
	if strings.contains(inner, "//") || strings.contains(inner, "/*") do return

	append(
		diags,
		Diagnostic {
			range = common.get_token_range(block, ctx.src),
			severity = .Warning,
			code = "empty-body",
			message = "this body is empty",
		},
	)
}

@(private = "file")
append_without_values :: proc(call: ^ast.Call_Expr) -> bool {
	if len(call.args) != 1 do return false
	callee, is_ident := call.expr.derived.(^ast.Ident)
	if !is_ident do return false
	return callee.name == "append" || callee.name == "append_elem" || callee.name == "append_elems"
}

// The diagnostic hangs off the call and the fix off the enclosing statement, so the walker
// reaches each exactly once.
@(private = "file")
no_op_append :: proc(ctx: ^LintContext, node: ^ast.Node, diags: ^[dynamic]Diagnostic) {
	#partial switch n in node.derived {
	case ^ast.Call_Expr:
		if !append_without_values(n) do return
		append(
			diags,
			Diagnostic {
				range = common.get_token_range(n, ctx.src),
				severity = .Hint,
				code = "append-no-values",
				message = "append without values does nothing",
				tags = unnecessary_tags,
			},
		)
	case ^ast.Expr_Stmt:
		call, is_call := n.expr.derived.(^ast.Call_Expr)
		if !is_call || !append_without_values(call) do return
		start, end := whole_lines(ctx.src, node.pos.offset, node.end.offset)
		append(&ctx.fixes, Lint_Fix{start, end, "Remove append without values", "", "append-no-values"})
	}
}
