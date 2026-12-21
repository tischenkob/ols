package server

import "core:fmt"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:slice"

import "src:common"

// Operators for which `x op x` is a mistake rather than an idiom.
@(private = "file")
identical_ops := [?]tokenizer.Token_Kind {
	.Cmp_Eq,
	.Not_Eq,
	.Lt,
	.Lt_Eq,
	.Gt,
	.Gt_Eq,
	.Cmp_And,
	.Cmp_Or,
	.Sub,
	.Quo,
	.Mod,
	.Xor,
	.Or,
	.And,
}

lint_bool_logic :: proc(ctx: ^LintContext, node: ^ast.Node, diags: ^[dynamic]Diagnostic) {
	if !ctx.config.enable_lint_bool_logic do return
	if node in ctx.skip do return

	#partial switch n in node.derived {
	case ^ast.Binary_Expr:
		if n.op.kind == .Cmp_And || n.op.kind == .Cmp_Or {
			members := bool_chain(ctx, n)
			bool_duplicate_member(ctx, n, members, diags)
			bool_tautology(ctx, n, members, diags)
		} else {
			bool_identical_operands(ctx, n, diags)
		}
	case ^ast.Proc_Lit:
		if ctx.document.ast.syntax_error_count == 0 {
			facts: Branch_Facts
			branch_statements(ctx, n.body, &facts, diags, 0)
		}
	case ^ast.If_Stmt:
		bool_duplicate_condition(ctx, n, diags)
	case ^ast.Switch_Stmt:
		bool_duplicate_case(ctx, n, diags)
	}
}

// Operands of a chain of the same operator. The nested binaries are marked skipped so the
// walker's later visit of them does not report the same chain again.
@(private = "file")
bool_chain :: proc(ctx: ^LintContext, root: ^ast.Binary_Expr) -> []^ast.Expr {
	collect :: proc(ctx: ^LintContext, expr: ^ast.Expr, op: tokenizer.Token_Kind, out: ^[dynamic]^ast.Expr) {
		e := unparen(expr)
		if bin, ok := e.derived.(^ast.Binary_Expr); ok && bin.op.kind == op {
			ctx.skip[bin] = {}
			collect(ctx, bin.left, op, out)
			collect(ctx, bin.right, op, out)
			return
		}
		append(out, e)
	}
	out := make([dynamic]^ast.Expr, context.temp_allocator)
	collect(ctx, root.left, root.op.kind, &out)
	collect(ctx, root.right, root.op.kind, &out)
	return out[:]
}

@(private = "file")
bool_identical_operands :: proc(ctx: ^LintContext, bin: ^ast.Binary_Expr, diags: ^[dynamic]Diagnostic) {
	if !slice.contains(identical_ops[:], bin.op.kind) do return
	left, right := unparen(bin.left), unparen(bin.right)
	if !side_effect_free(left) || !side_effect_free(right) do return
	if !same_text(ctx.src, left, right) do return

	#partial switch bin.op.kind {
	case .Sub, .Quo, .Xor:
		// `1 - 1`, `x ~ x`: literal folding, not a typo.
		if _, is_lit := left.derived.(^ast.Basic_Lit); is_lit do return
	case .Cmp_Eq, .Not_Eq:
		// `x != x` is the NaN test.
		if is_float_operand(ctx, left) do return
	}

	append(diags, identical_operands_diagnostic(ctx, bin))
}

@(private = "file")
bool_duplicate_member :: proc(
	ctx: ^LintContext,
	root: ^ast.Binary_Expr,
	members: []^ast.Expr,
	diags: ^[dynamic]Diagnostic,
) {
	for i in 1 ..< len(members) {
		if !side_effect_free(members[i]) do continue
		for j in 0 ..< i {
			if !same_text(ctx.src, members[i], members[j]) do continue
			append(diags, identical_operands_diagnostic(ctx, root))
			return
		}
	}
}

@(private = "file")
identical_operands_diagnostic :: proc(ctx: ^LintContext, bin: ^ast.Binary_Expr) -> Diagnostic {
	return Diagnostic {
		range = common.get_token_range(bin, ctx.src),
		severity = .Warning,
		code = "identical-operands",
		message = fmt.tprintf("both sides of '%s' are the same expression", bin.op.text),
	}
}

@(private = "file")
bool_tautology :: proc(ctx: ^LintContext, root: ^ast.Binary_Expr, members: []^ast.Expr, diags: ^[dynamic]Diagnostic) {
	any_branch := root.op.kind == .Cmp_Or
	// `x != A || x != B` cannot be false; `x == A && x == B` cannot be true.
	cmp := tokenizer.Token_Kind.Not_Eq if any_branch else tokenizer.Token_Kind.Cmp_Eq

	for i in 1 ..< len(members) {
		for j in 0 ..< i {
			if !negates(ctx.src, members[i], members[j]) && !excludes(ctx.src, cmp, members[i], members[j]) {
				continue
			}
			append(
				diags,
				Diagnostic {
					range = common.get_token_range(root, ctx.src),
					severity = .Warning,
					code = "bool-tautology",
					message = "this expression is always true" if any_branch else "this expression is always false",
				},
			)
			return
		}
	}
}

// Two comparisons of the same expression against literals that cannot both hold.
@(private = "file")
excludes :: proc(src: string, op: tokenizer.Token_Kind, a, b: ^ast.Expr) -> bool {
	a_expr, a_lit, a_ok := comparison_to_literal(a, op)
	b_expr, b_lit, b_ok := comparison_to_literal(b, op)
	if !a_ok || !b_ok do return false
	return same_text(src, a_expr, b_expr) && !same_text(src, a_lit, b_lit)
}

@(private = "file")
comparison_to_literal :: proc(
	expr: ^ast.Expr,
	op: tokenizer.Token_Kind,
) -> (
	operand: ^ast.Expr,
	literal: ^ast.Expr,
	ok: bool,
) {
	bin := expr.derived.(^ast.Binary_Expr) or_return
	if bin.op.kind != op do return
	left, right := unparen(bin.left), unparen(bin.right)
	if _, is_lit := right.derived.(^ast.Basic_Lit); is_lit {
		return left, right, side_effect_free(left)
	}
	if _, is_lit := left.derived.(^ast.Basic_Lit); is_lit {
		return right, left, side_effect_free(right)
	}
	return
}

// One expression is the negation of the other.
@(private = "file")
negates :: proc(src: string, a, b: ^ast.Expr) -> bool {
	inverts :: proc(src: string, a, b: ^ast.Expr) -> bool {
		unary, is_unary := a.derived.(^ast.Unary_Expr)
		if !is_unary || unary.op.kind != .Not do return false
		inner := unparen(unary.expr)
		return side_effect_free(inner) && same_text(src, inner, b)
	}
	return inverts(src, a, b) || inverts(src, b, a)
}

@(private = "file")
bool_duplicate_condition :: proc(ctx: ^LintContext, root: ^ast.If_Stmt, diags: ^[dynamic]Diagnostic) {
	conds := make([dynamic]^ast.Expr, context.temp_allocator)
	stmt := root
	for {
		if stmt.cond != nil && stmt.init == nil do append(&conds, unparen(stmt.cond))
		if stmt.else_stmt == nil do break
		next, is_if := stmt.else_stmt.derived.(^ast.If_Stmt)
		if !is_if do break
		ctx.skip[next] = {}
		stmt = next
	}

	for i in 1 ..< len(conds) {
		if !side_effect_free(conds[i]) do continue
		for j in 0 ..< i {
			if !same_text(ctx.src, conds[i], conds[j]) do continue
			append(
				diags,
				Diagnostic {
					range = common.get_token_range(conds[i], ctx.src),
					severity = .Warning,
					code = "duplicate-condition",
					message = "condition repeats an earlier branch and can never run",
				},
			)
			break
		}
	}
}

@(private = "file")
bool_duplicate_case :: proc(ctx: ^LintContext, switch_stmt: ^ast.Switch_Stmt, diags: ^[dynamic]Diagnostic) {
	block, is_block := switch_stmt.body.derived.(^ast.Block_Stmt)
	if !is_block do return

	seen := make(map[string]struct{}, context.temp_allocator)
	for stmt in block.stmts {
		clause, is_clause := stmt.derived.(^ast.Case_Clause)
		if !is_clause do continue
		for expr in clause.list {
			text := strip_space(node_text(ctx.src, expr))
			if text not_in seen {
				seen[text] = {}
				continue
			}
			// The compiler already rejects duplicate constant cases.
			if is_constant_expr(ctx, expr) do continue
			append(
				diags,
				Diagnostic {
					range = common.get_token_range(expr, ctx.src),
					severity = .Warning,
					code = "duplicate-condition",
					message = "case repeats an earlier case and can never run",
				},
			)
		}
	}
}

@(private = "file")
is_constant_expr :: proc(ctx: ^LintContext, expr: ^ast.Expr) -> bool {
	#partial switch e in expr.derived {
	case ^ast.Basic_Lit, ^ast.Implicit_Selector_Expr:
		return true
	case ^ast.Paren_Expr:
		return is_constant_expr(ctx, e.expr)
	case ^ast.Unary_Expr:
		return is_constant_expr(ctx, e.expr)
	case ^ast.Binary_Expr:
		return is_constant_expr(ctx, e.left) && is_constant_expr(ctx, e.right)
	case ^ast.Ident, ^ast.Selector_Expr:
		resolved, is_resolved := lint_symbols(ctx)[uintptr(expr)]
		// A name that resolves only to an inactive `when` branch's declaration is judged by that declaration.
		if !is_resolved {
			if fallback, is_fallback := lint_fallback(ctx, expr); is_fallback {
				return fallback.type == .Constant || fallback.type == .EnumMember
			}
		}
		if !is_resolved || resolved.is_unresolved do return true
		return resolved.symbol.type == .Constant || resolved.symbol.type == .EnumMember
	}
	return false
}

@(private = "file")
same_text :: proc(src: string, a, b: ^ast.Expr) -> bool {
	return strip_space(node_text(src, a)) == strip_space(node_text(src, b))
}

// Evaluating the expression twice cannot change anything: no calls, no `or_return`, no dereference.
@(private = "file")
side_effect_free :: proc(expr: ^ast.Expr) -> bool {
	if expr == nil do return false
	#partial switch e in expr.derived {
	case ^ast.Ident, ^ast.Basic_Lit, ^ast.Implicit_Selector_Expr:
		return true
	case ^ast.Selector_Expr:
		return side_effect_free(e.expr)
	case ^ast.Paren_Expr:
		return side_effect_free(e.expr)
	case ^ast.Unary_Expr:
		return side_effect_free(e.expr)
	case ^ast.Binary_Expr:
		return side_effect_free(e.left) && side_effect_free(e.right)
	case ^ast.Index_Expr:
		return side_effect_free(e.expr) && side_effect_free(e.index)
	}
	return false
}

// A small set of facts per path keeps the cost of copying and joining branches bounded.
@(private = "file")
Branch_Interval :: struct {
	lo, hi:   i128,
	excluded: Maybe(i128),
}

@(private = "file")
Branch_Fact :: struct {
	name:     string,
	binding:  common.Range,
	interval: Branch_Interval,
}

@(private = "file")
Branch_Facts :: [8]Branch_Fact

@(private = "file")
Earlier_Branch :: struct {
	expr: ^ast.Expr,
	prev: ^Earlier_Branch,
}

@(private = "file")
branch_statements :: proc(
	ctx: ^LintContext,
	stmt: ^ast.Stmt,
	facts: ^Branch_Facts,
	diags: ^[dynamic]Diagnostic,
	depth: int,
	earlier: ^Earlier_Branch = nil,
) -> (continues: bool) {
	if stmt == nil do return true
	if depth == 128 {
		facts^ = {}
		return true
	}

	#partial switch s in stmt.derived {
	case ^ast.Block_Stmt:
		for item in s.stmts {
			if !branch_statements(ctx, item, facts, diags, depth + 1) do return false
		}
	case ^ast.If_Stmt:
		if s.cond == nil || s.init != nil {
			facts^ = {}
			return true
		}
		if ident, ok := unparen(s.cond).derived.(^ast.Ident); ok && (ident.name == "true" || ident.name == "false") {
			// The type resolver reports these names as keywords even when a local shadows them.
			facts^ = {}
			return true
		}
		branch_read(ctx, {s.cond}, facts, diags)
		yes, no := facts^, facts^
		yes_possible, no_possible := branch_refine(ctx, s.cond, &yes, &no)
		if yes_possible != no_possible && !branch_repeats(ctx, s.cond, earlier) {
			append(diags, Diagnostic {
				range = common.get_token_range(unparen(s.cond), ctx.src),
				severity = .Hint,
				code = "redundant-condition",
				message = "enclosing branches make this condition always true" if yes_possible else
				          "enclosing branches make this condition always false",
			})
		}
		seen := Earlier_Branch{unparen(s.cond), earlier}
		yes_continues := yes_possible && branch_statements(ctx, s.body, &yes, diags, depth + 1)
		no_continues := no_possible && branch_statements(ctx, s.else_stmt, &no, diags, depth + 1, &seen)
		// Keep an incoming fact only if it still holds on every path that reaches the next statement.
		for &fact, i in facts^ {
			if (yes_continues && !branch_preserves(yes[i], fact)) ||
			   (no_continues && !branch_preserves(no[i], fact)) {
				fact = {}
			}
		}
		return yes_continues || no_continues
	case ^ast.Assign_Stmt:
		for lhs in s.lhs {
			if _, simple := unparen(lhs).derived.(^ast.Ident); !simple {
				facts^ = {}
				return true
			}
		}
		branch_read(ctx, s.rhs, facts, diags)
		for lhs in s.lhs do branch_forget(facts, unparen(lhs))
	case ^ast.Value_Decl:
		if s.is_using || len(s.attributes) > 0 {
			facts^ = {}
			return true
		}
		branch_read(ctx, s.values, facts, diags)
		for name in s.names do branch_forget(facts, name)
	case ^ast.Return_Stmt:
		branch_read(ctx, s.results, facts, diags)
		return false
	case ^ast.Branch_Stmt:
		return false
	case:
		// A call, loop, switch, when, defer or other unsupported statement may write a local.
		facts^ = {}
	}
	return true
}

@(private = "file")
branch_forget :: proc(facts: ^Branch_Facts, expr: ^ast.Expr) {
	if name, ok := expr.derived.(^ast.Ident); ok {
		for &fact in facts^ {
			if fact.name == name.name do fact = {}
		}
	}
}

// Visit only eager, side-effect-free expressions. An unsupported operand invalidates the
// statement's reads and facts, since another operand may write through an alias first.
@(private = "file")
branch_read :: proc(
	ctx: ^LintContext,
	exprs: []^ast.Expr,
	facts: ^Branch_Facts,
	diags: ^[dynamic]Diagnostic,
) {
	if facts^ == {} do return
	start := len(diags)
	for expr in exprs {
		if !branch_expression(ctx, expr, facts, diags, 0) {
			resize(diags, start)
			facts^ = {}
			return
		}
	}
}

@(private = "file")
branch_expression :: proc(
	ctx: ^LintContext,
	expr: ^ast.Expr,
	facts: ^Branch_Facts,
	diags: ^[dynamic]Diagnostic,
	depth: int,
) -> bool {
	if expr == nil || depth == 128 do return false
	#partial switch e in expr.derived {
	case ^ast.Basic_Lit, ^ast.Ident:
		return true
	case ^ast.Paren_Expr:
		return branch_expression(ctx, e.expr, facts, diags, depth + 1)
	case ^ast.Unary_Expr:
		return e.op.kind != .And && branch_expression(ctx, e.expr, facts, diags, depth + 1)
	case ^ast.Binary_Expr:
		right_facts := facts
		if e.op.kind == .Cmp_And || e.op.kind == .Cmp_Or do right_facts = nil
		if !branch_expression(ctx, e.left, facts, diags, depth + 1) ||
		   !branch_expression(ctx, e.right, right_facts, diags, depth + 1) {
			return false
		}
		if facts == nil || e.op.kind != .Quo do return true
		name := unparen(e.right).derived.(^ast.Ident) or_else nil
		if name == nil do return true
		for fact in facts^ {
			if fact.name != name.name || fact.interval.lo != 0 || fact.interval.hi != 0 do continue
			binding, _, _, ok := branch_binding(ctx, name)
			if !ok || binding != fact.binding do break
			append(diags, Diagnostic {
				range = common.get_token_range(name, ctx.src),
				severity = .Warning,
				code = "division-by-known-zero",
				message = "enclosing branches establish that this divisor is zero",
			})
			break
		}
		return true
	}
	return false
}

@(private = "file")
branch_binding :: proc(ctx: ^LintContext, name: ^ast.Ident) -> (
	binding: common.Range,
	width: int,
	unsigned, ok: bool,
) {
	entry := lint_symbols(ctx)[uintptr(name)] or_return
	s := entry.symbol
	if entry.is_unresolved || s.type != .Variable || .Local not_in s.flags || s.pointers != 0 do return
	binding = s.range
	#partial switch v in s.value {
	case SymbolBasicValue:
		width, unsigned, ok = int_kind(v.ident.name)
	case SymbolUntypedValue:
		width, ok = size_of(int) * 8, v.type == .Integer
	}
	return
}

@(private = "file")
branch_refine :: proc(ctx: ^LintContext, cond: ^ast.Expr, yes, no: ^Branch_Facts) -> (bool, bool) {
	bin, is_bin := unparen(cond).derived.(^ast.Binary_Expr)
	if !is_bin do return true, true

	op := bin.op.kind
	#partial switch op {
	case .Cmp_Eq, .Not_Eq, .Lt, .Lt_Eq, .Gt, .Gt_Eq:
	case:
		return true, true
	}
	left, right := unparen(bin.left), unparen(bin.right)
	name, named := left.derived.(^ast.Ident)
	if !named {
		name, named = right.derived.(^ast.Ident)
		right, op = left, mirrored(op)
	}
	if !named do return true, true
	value, is_int := int_literal(right)
	if !is_int do return true, true
	binding, width, unsigned, ok := branch_binding(ctx, name)
	if !ok do return true, true
	x := i128(value)
	// Avoid guessing how an out-of-range literal would be typed while editing.
	if unsigned && value < 0 do return true, true
	if width < 128 {
		limit := i128(1) << uint(width if unsigned else width - 1)
		if x < -limit || x >= limit do return true, true
	}

	slot := -1
	for fact, i in yes^ {
		if fact.name == name.name && fact.binding == binding {
			slot = i
			break
		}
		if fact.name == "" && slot == -1 do slot = i
	}
	if slot < 0 do return true, true
	fact := yes[slot]
	if fact.name == "" {
		fact = {name.name, binding, {min(i128), max(i128), nil}}
	}
	yes[slot], no[slot] = fact, fact
	#partial switch op {
	case .Cmp_Eq, .Not_Eq:
		equal, unequal := &yes[slot].interval, &no[slot].interval
		if op == .Not_Eq do equal, unequal = unequal, equal
		equal.lo, equal.hi = max(equal.lo, x), min(equal.hi, x)
		if unequal.excluded == nil || unequal.lo == unequal.hi do unequal.excluded = x
	case .Lt, .Lt_Eq:
		bound := x + (1 if op == .Lt_Eq else 0)
		yes[slot].interval.hi = min(fact.interval.hi, bound - 1)
		no[slot].interval.lo = max(fact.interval.lo, bound)
	case .Gt, .Gt_Eq:
		bound := x + (1 if op == .Gt else 0)
		yes[slot].interval.lo = max(fact.interval.lo, bound)
		no[slot].interval.hi = min(fact.interval.hi, bound - 1)
	}
	return branch_possible(yes[slot].interval), branch_possible(no[slot].interval)
}

@(private = "file")
branch_possible :: proc(i: Branch_Interval) -> bool {
	return i.lo < i.hi || (i.lo == i.hi && i.excluded != i.lo)
}

@(private = "file")
branch_preserves :: proc(current, original: Branch_Fact) -> bool {
	if current.name != original.name || current.binding != original.binding do return false
	now, before := current.interval, original.interval
	if now.lo < before.lo || now.hi > before.hi do return false
	excluded, has_excluded := before.excluded.?
	if !has_excluded do return true
	return now.excluded == excluded || excluded < now.lo || excluded > now.hi
}

// The else-if rule already reports an identical earlier condition in this chain.
@(private = "file")
branch_repeats :: proc(ctx: ^LintContext, expr: ^ast.Expr, earlier: ^Earlier_Branch) -> bool {
	for at := earlier; at != nil; at = at.prev {
		if same_text(ctx.src, unparen(expr), at.expr) do return true
	}
	return false
}
