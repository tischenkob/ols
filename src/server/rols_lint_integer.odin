package server

import "core:fmt"
import "core:odin/ast"
import "core:odin/tokenizer"
import "core:strconv"

import "src:common"

lint_integer_range :: proc(ctx: ^LintContext, node: ^ast.Node, diags: ^[dynamic]Diagnostic) {
	if !ctx.config.enable_lint_integer_range do return

	#partial switch n in node.derived {
	case ^ast.Binary_Expr:
		#partial switch n.op.kind {
		case .Shl, .Shr:
			shift_overflow(ctx, node, n.left, n.right, diags)
		case .Cmp_Eq, .Not_Eq, .Lt, .Lt_Eq, .Gt, .Gt_Eq:
			unsigned_compare(ctx, n, diags)
			check_integer_comparison(ctx, n, diags)
		}
	case ^ast.Assign_Stmt:
		if (n.op.kind == .Shl_Eq || n.op.kind == .Shr_Eq) && len(n.lhs) == 1 && len(n.rhs) == 1 {
			shift_overflow(ctx, node, n.lhs[0], n.rhs[0], diags)
		}
	case ^ast.Index_Expr:
		index_equals_length(ctx, n, diags)
	case ^ast.Call_Expr, ^ast.Type_Cast:
		if call, ok := node.derived.(^ast.Call_Expr); ok do min_max_constant(ctx, call, diags)
		division_before_conversion(ctx, node, diags)
		widening_after_arithmetic(ctx, node, diags)
	}
}

// Bit width and signedness of a sized integer type name. int, uint and uintptr are 64-bit.
@(private = "package")
int_kind :: proc(name: string) -> (width: int, unsigned: bool, ok: bool) {
	switch name {
	case "i8":
		return 8, false, true
	case "u8":
		return 8, true, true
	case "i16":
		return 16, false, true
	case "u16":
		return 16, true, true
	case "i32":
		return 32, false, true
	case "u32":
		return 32, true, true
	case "i64", "int":
		return 64, false, true
	case "u64", "uint", "uintptr":
		return 64, true, true
	case "i128":
		return 128, false, true
	case "u128":
		return 128, true, true
	}
	return
}

// The integer type name behind an expression. Only identifiers and selectors are in the resolved
// map, so an indexed or called integer is invisible here. A distinct integer still counts.
@(private = "file")
integer_name :: proc(ctx: ^LintContext, expr: ^ast.Expr) -> (name: string, ok: bool) {
	resolved := lint_symbols(ctx)[uintptr(expr)] or_return
	if resolved.is_unresolved || resolved.symbol.pointers != 0 do return
	basic := resolved.symbol.value.(SymbolBasicValue) or_return
	if _, _, is_int := int_kind(basic.ident.name); !is_int do return
	return basic.ident.name, true
}

@(private = "file")
shift_overflow :: proc(ctx: ^LintContext, node: ^ast.Node, left, right: ^ast.Expr, diags: ^[dynamic]Diagnostic) {
	name, is_int := integer_name(ctx, left)
	if !is_int do return
	width, _, _ := int_kind(name)
	amount, is_literal := int_literal(right)
	if !is_literal || amount < width do return

	append(
		diags,
		Diagnostic {
			range = common.get_token_range(node^, ctx.src),
			severity = .Warning,
			code = "shift-overflow",
			message = fmt.tprintf("shifting a %s by %d always yields 0", name, amount),
		},
	)
}

@(private = "file")
unsigned_compare :: proc(ctx: ^LintContext, binary: ^ast.Binary_Expr, diags: ^[dynamic]Diagnostic) {
	name, value, op, ok := unsigned_and_literal(ctx, binary.left, binary.right, binary.op.kind)
	if !ok {
		name, value, op, ok = unsigned_and_literal(ctx, binary.right, binary.left, mirrored(binary.op.kind))
		if !ok do return
	}

	always: bool
	switch {
	case value < 0:
		#partial switch op {
		case .Not_Eq, .Gt, .Gt_Eq:
			always = true
		}
	case value == 0:
		#partial switch op {
		case .Lt:
			always = false
		case .Gt_Eq:
			always = true
		case:
			return
		}
	case:
		return
	}

	append(
		diags,
		Diagnostic {
			range = common.get_token_range(binary^, ctx.src),
			severity = .Warning,
			code = "unsigned-negative-compare",
			message = fmt.tprintf("an unsigned %s is never negative, so this is always %v", name, always),
		},
	)
}

// Reads the comparison with `unsigned` on the left; `op` is already mirrored by the caller when it is not.
@(private = "file")
unsigned_and_literal :: proc(
	ctx: ^LintContext,
	unsigned, literal: ^ast.Expr,
	op: tokenizer.Token_Kind,
) -> (
	name: string,
	value: int,
	out_op: tokenizer.Token_Kind,
	ok: bool,
) {
	name = integer_name(ctx, unsigned) or_return
	if _, is_unsigned, _ := int_kind(name); !is_unsigned do return
	value = int_literal(literal) or_return
	return name, value, op, true
}

@(private = "package")
mirrored :: proc(op: tokenizer.Token_Kind) -> tokenizer.Token_Kind {
	#partial switch op {
	case .Lt:
		return .Gt
	case .Lt_Eq:
		return .Gt_Eq
	case .Gt:
		return .Lt
	case .Gt_Eq:
		return .Lt_Eq
	}
	return op
}

@(private = "file")
division_before_conversion :: proc(ctx: ^LintContext, node: ^ast.Node, diags: ^[dynamic]Diagnostic) {
	inner, type, is_conversion := float_conversion(cast(^ast.Expr)node)
	if !is_conversion do return
	for {
		paren := inner.derived.(^ast.Paren_Expr) or_break
		inner = paren.expr
	}
	binary, is_binary := inner.derived.(^ast.Binary_Expr)
	if !is_binary || binary.op.kind != .Quo do return
	if !is_integer_expr(ctx, binary.left) || !is_integer_expr(ctx, binary.right) do return

	append(
		diags,
		Diagnostic {
			range = common.get_token_range(node^, ctx.src),
			severity = .Warning,
			code = "integer-division-float",
			message = fmt.tprintf("integer division happens before the conversion to %s", type),
		},
	)
}

@(private = "file")
is_integer_expr :: proc(ctx: ^LintContext, expr: ^ast.Expr) -> bool {
	if lit, is_lit := expr.derived.(^ast.Basic_Lit); is_lit {
		return lit.tok.kind == .Integer
	}
	_, ok := integer_name(ctx, expr)
	return ok
}

@(private = "file")
widening_after_arithmetic :: proc(ctx: ^LintContext, node: ^ast.Node, diags: ^[dynamic]Diagnostic) {
	inner, target: ^ast.Expr
	close: int
	#partial switch n in node.derived {
	case ^ast.Call_Expr:
		if len(n.args) != 1 do return
		inner, target = n.args[0], n.expr
		close = n.close.offset
	case ^ast.Type_Cast:
		if n.tok.kind != .Cast do return
		inner, target = n.expr, n.type
		close = n.close.offset
	}
	if close < 0 || close >= len(ctx.src) || ctx.src[close] != ')' do return
	for inner != nil {
		paren := inner.derived.(^ast.Paren_Expr) or_break
		close = paren.close.offset
		if close < 0 || close >= len(ctx.src) || ctx.src[close] != ')' do return
		inner = paren.expr
	}
	if inner == nil || target == nil do return
	binary, is_binary := inner.derived.(^ast.Binary_Expr)
	if !is_binary do return
	if binary.op.kind != .Mul && binary.op.kind != .Add && binary.op.kind != .Sub do return
	if binary.left == nil || binary.right == nil do return
	left, right := unparen(binary.left), unparen(binary.right)

	target = unparen(target)
	resolved, is_resolved := lint_symbols(ctx)[uintptr(target)]
	if !is_resolved do return
	if resolved.is_unresolved || .Variable in resolved.symbol.flags do return
	target_name, is_target := integer_name(ctx, target)
	if !is_target do return
	target_width, _, _ := int_kind(target_name)
	source_name, is_source := widening_source(ctx, binary.op.kind, left, right)
	if !is_source do return
	source_width, _, _ := int_kind(source_name)
	if source_width >= target_width do return
	// Type resolution recognizes primitive names before checking whether a declaration shadows them.
	if id, is_ident := target.derived.(^ast.Ident);
	   is_ident && id.name == target_name && resolved.symbol.type == .Keyword {
		position := common.get_relative_token_position(id.pos.offset, ctx.document.text, 0)
		position_context, found := get_document_position_context(ctx.document, position, .Definition)
		if !found do return
		ast_context := ctx.ast_context^
		ast_context.current_package = ast_context.document_package
		get_locals(&ast_context, &position_context)
		if symbol, shadowed := resolve_location_identifier(&ast_context, id^);
		   shadowed && .Builtin not_in symbol.flags do return
	}

	append(diags, Diagnostic {
		range = common.get_token_range(node^, ctx.src),
		severity = .Warning,
		code = "misplaced-widening-cast",
		message = fmt.tprintf("arithmetic can overflow in %s before conversion to %s", source_name, target_name),
	})
}

@(private = "file")
widening_source :: proc(ctx: ^LintContext, op: tokenizer.Token_Kind, left, right: ^ast.Expr) -> (source: string, ok: bool) {
	other := right
	literal_on_left: bool
	name, known := runtime_integer_name(ctx, left)
	if !known {
		other = left
		literal_on_left = true
		name, known = runtime_integer_name(ctx, right)
		if !known do return "", false
	}
	if other_name, runtime_operand := runtime_integer_name(ctx, other); runtime_operand {
		if op == .Sub && node_text(ctx.src, left) == node_text(ctx.src, right) do return "", false
		return name, name == other_name
	}

	value := int_literal(other) or_return
	width, unsigned, _ := int_kind(name)
	if unsigned {
		if value < 0 || u128(value) > max(u128) >> uint(128 - width) do return "", false
	} else if width < 64 {
		limit: int = 1 << uint(width - 1)
		if value < -limit || value >= limit do return "", false
	}
	if op == .Mul && (value == 0 || value == 1) do return "", false
	if value == 0 && (op == .Add || !literal_on_left) do return "", false
	return name, true
}

@(private = "file")
runtime_integer_name :: proc(ctx: ^LintContext, expr: ^ast.Expr) -> (name: string, ok: bool) {
	resolved := lint_symbols(ctx)[uintptr(expr)] or_return
	if resolved.is_unresolved || resolved.symbol.pointers != 0 do return "", false
	if resolved.symbol.type != .Variable && resolved.symbol.type != .Field do return "", false
	if v, inferred := resolved.symbol.value.(SymbolUntypedValue); inferred && v.type == .Integer {
		return "int", true
	}
	return integer_name(ctx, expr)
}

@(private = "file")
builtin_name :: proc(ctx: ^LintContext, call: ^ast.Call_Expr) -> string {
	id, ok := call.expr.derived.(^ast.Ident)
	if !ok || call.close.offset < 0 || call.close.offset >= len(ctx.src) || ctx.src[call.close.offset] != ')' do return ""
	resolved, found := lint_symbols(ctx)[uintptr(id)]
	if !found || resolved.is_unresolved || .Builtin not_in resolved.symbol.flags do return ""
	return id.name
}

@(private = "file")
collection_builtin :: proc(ctx: ^LintContext, call: ^ast.Call_Expr, indexing: bool) -> bool {
	if len(call.args) != 1 do return false
	name := builtin_name(ctx, call)
	if name != "len" && (indexing || name != "cap") do return false
	arg := unparen(call.args[0])
	r, ok := lint_symbols(ctx)[uintptr(arg)]
	if !ok || r.is_unresolved || r.symbol.pointers != 0 do return false
	#partial switch v in r.symbol.value {
	case SymbolSliceValue, SymbolDynamicArrayValue:
		return true
	case SymbolFixedArrayValue:
		return name == "len"
	case SymbolMapValue:
		return !indexing
	case SymbolBasicValue:
		return v.ident.name == "string" && name == "len"
	}
	return false
}

@(private = "file")
index_equals_length :: proc(ctx: ^LintContext, index: ^ast.Index_Expr, diags: ^[dynamic]Diagnostic) {
	if index.index == nil || index.end.offset > len(ctx.src) || index.end.offset <= 0 do return
	if ctx.src[index.end.offset-1] != ']' do return
	call, ok := unparen(index.index).derived.(^ast.Call_Expr)
	if !ok || !collection_builtin(ctx, call, true) do return
	if node_text(ctx.src, unparen(index.expr)) != node_text(ctx.src, unparen(call.args[0])) do return
	if contains_call(index.expr) do return
	append(diags, Diagnostic {
		range = common.get_token_range(index^, ctx.src),
		severity = .Warning,
		code = "index-equals-length",
		message = "the index equals the collection length and is out of bounds",
	})
}

@(private = "file")
mask_literal :: proc(expr: ^ast.Expr) -> (value: u128, ok: bool) {
	lit := unparen(expr).derived.(^ast.Basic_Lit) or_return
	if lit.tok.kind != .Integer do return
	return strconv.parse_u128(lit.tok.text)
}

@(private = "file")
check_integer_comparison :: proc(ctx: ^LintContext, cmp: ^ast.Binary_Expr, diags: ^[dynamic]Diagnostic) {
	left, right, op := unparen(cmp.left), unparen(cmp.right), cmp.op.kind
	if _, literal := left.derived.(^ast.Basic_Lit); literal {
		left, right, op = right, left, mirrored(op)
	}
	#partial switch e in left.derived {
	case ^ast.Call_Expr:
		if op != .Lt && op != .Gt_Eq do return
		value, ok := int_literal(right)
		if !ok || value != 0 || !collection_builtin(ctx, e, false) do return
		append(diags, Diagnostic {
			range = common.get_token_range(cmp^, ctx.src),
			severity = .Warning,
			code = "impossible-builtin-comparison",
			message = fmt.tprintf("length and capacity are never negative, so this is always %v", op == .Gt_Eq),
		})
	case ^ast.Binary_Expr:
		if e.op.kind != .And || (op != .Cmp_Eq && op != .Not_Eq) do return
		value, ok := mask_literal(right)
		if !ok do return
		operand := e.left
		mask, found := mask_literal(e.right)
		if !found {
			operand = e.right
			mask, found = mask_literal(e.left)
			if !found do return
		}
		name, known := integer_name(ctx, unparen(operand))
		if !known do return
		width, unsigned, _ := int_kind(name)
		if !unsigned || (value | mask) > max(u128) >> uint(128 - width) || value & ~mask == 0 do return
		append(diags, Diagnostic {
			range = common.get_token_range(cmp^, ctx.src),
			severity = .Warning,
			code = "bad-bit-mask",
			message = fmt.tprintf("the mask clears a required bit, so this is always %v", op == .Not_Eq),
		})
	}
}

@(private = "file")
bound_args :: proc(call: ^ast.Call_Expr) -> (bound: int, other: ^ast.Expr, ok: bool) {
	if len(call.args) != 2 do return
	for arg, i in call.args {
		if n, literal := int_literal(unparen(arg)); literal {
			return n, unparen(call.args[1-i]), true
		}
	}
	return
}

@(private = "file")
min_max_constant :: proc(ctx: ^LintContext, call: ^ast.Call_Expr, diags: ^[dynamic]Diagnostic) {
	if len(call.args) != 2 do return
	id, direct := call.expr.derived.(^ast.Ident)
	if !direct || (id.name != "min" && id.name != "max") do return
	outer, expr, ok := bound_args(call)
	if !ok do return
	inner, nested := expr.derived.(^ast.Call_Expr)
	if !nested || builtin_name(ctx, call) == "" do return
	if builtin_name(ctx, inner) != (id.name == "min" ? "max" : "min") do return
	bound, operand, found := bound_args(inner)
	if !found || (id.name == "min" ? outer > bound : outer < bound) do return
	name, known := integer_name(ctx, operand)
	if !known {
		// Inferred integer variables retain their literal type in the resolver.
		r, ok := lint_symbols(ctx)[uintptr(operand)]
		if !ok || r.is_unresolved || r.symbol.type != .Variable || r.symbol.pointers != 0 do return
		v, inferred := r.symbol.value.(SymbolUntypedValue)
		if !inferred || v.type != .Integer do return
		name = "int"
	}
	width, unsigned, _ := int_kind(name)
	for n in ([2]int{outer, bound}) {
		if unsigned {
			if n < 0 || u128(n) > max(u128) >> uint(128 - width) do return
		} else if width < 64 {
			limit: int = 1 << uint(width - 1)
			if n < -limit || n >= limit do return
		}
	}
	append(diags, Diagnostic {
		range = common.get_token_range(call^, ctx.src),
		severity = .Warning,
		code = "min-max-constant",
		message = fmt.tprintf("the nested bounds always return %d", outer),
	})
}
