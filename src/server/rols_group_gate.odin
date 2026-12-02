package server

import "core:odin/ast"
import "core:slice"

// The values of ODIN_OPTIMIZATION_MODE in order.
@(private = "file")
OPTIMIZATION_MODE_NAMES := [?]string{"None", "Minimal", "Size", "Speed", "Aggressive"}

// The mode of `odin check`, which takes no -o: flag, so the server picks the members that the checker does.
@(private = "file")
CHECK_MODE :: 1

@(private = "file")
Gate :: enum {
	Unknown,
	False,
	True,
}

// Whether the build leaves out the member of a procedure group whose `where` condition is cond, as
// `sort_by_constant where ODIN_OPTIMIZATION_MODE >= .Speed` in `core:slice`. Only comparisons with the optimization
// mode fold. Any other condition is unknown, and an unknown gate keeps its member.
group_member_is_gated_off :: proc(cond: ^ast.Expr) -> bool {
	return fold_gate(cond) == .False
}

@(private = "file")
fold_gate :: proc(cond: ^ast.Expr) -> Gate {
	if cond == nil {
		return .Unknown
	}
	#partial switch n in cond.derived {
	case ^ast.Paren_Expr:
		return fold_gate(n.expr)
	case ^ast.Unary_Expr:
		if n.op.kind == .Not {
			#partial switch fold_gate(n.expr) {
			case .True:
				return .False
			case .False:
				return .True
			}
		}
	case ^ast.Binary_Expr:
		if n.op.kind == .Cmp_And || n.op.kind == .Cmp_Or {
			left, right := fold_gate(n.left), fold_gate(n.right)
			decides: Gate = .False if n.op.kind == .Cmp_And else .True
			if left == decides || right == decides do return decides
			return left if left == right else .Unknown
		}
		left, left_ok := optimization_mode_value(n.left)
		right, right_ok := optimization_mode_value(n.right)
		if !left_ok || !right_ok do return .Unknown
		result: bool
		#partial switch n.op.kind {
		case .Cmp_Eq:
			result = left == right
		case .Not_Eq:
			result = left != right
		case .Lt:
			result = left < right
		case .Lt_Eq:
			result = left <= right
		case .Gt:
			result = left > right
		case .Gt_Eq:
			result = left >= right
		case:
			return .Unknown
		}
		return .True if result else .False
	}
	return .Unknown
}

// The rank of `.Speed` and its like, or of ODIN_OPTIMIZATION_MODE.
@(private = "file")
optimization_mode_value :: proc(expr: ^ast.Expr) -> (rank: int, ok: bool) {
	#partial switch n in expr.derived {
	case ^ast.Paren_Expr:
		return optimization_mode_value(n.expr)
	case ^ast.Implicit_Selector_Expr:
		return slice.linear_search(OPTIMIZATION_MODE_NAMES[:], n.field.name)
	case ^ast.Ident:
		return CHECK_MODE, n.name == "ODIN_OPTIMIZATION_MODE"
	}
	return 0, false
}
