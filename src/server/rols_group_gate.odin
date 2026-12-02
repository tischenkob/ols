package server

import "core:odin/ast"
import "core:slice"
import "core:strings"

// The values of ODIN_OPTIMIZATION_MODE in order, as the -o: flag spells them in lower case.
@(private = "file")
OPTIMIZATION_MODE_NAMES := [?]string{"None", "Minimal", "Size", "Speed", "Aggressive"}

@(private = "file")
Gate :: enum {
	Unknown,
	False,
	True,
}

// Whether the build leaves out the member of a procedure group whose `where` condition is cond, as
// `sort_by_constant where ODIN_OPTIMIZATION_MODE >= .Speed` in `core:slice`. Only comparisons with the optimization
// mode fold, which checker_args sets as for `odin check`. Any other condition is unknown, and an unknown gate keeps its
// member.
group_member_is_gated_off :: proc(cond: ^ast.Expr, checker_args: string) -> bool {
	return fold_gate(cond, checker_args) == .False
}

@(private = "file")
fold_gate :: proc(cond: ^ast.Expr, checker_args: string) -> Gate {
	if cond == nil {
		return .Unknown
	}
	#partial switch n in cond.derived {
	case ^ast.Paren_Expr:
		return fold_gate(n.expr, checker_args)
	case ^ast.Unary_Expr:
		if n.op.kind == .Not {
			#partial switch fold_gate(n.expr, checker_args) {
			case .True:
				return .False
			case .False:
				return .True
			}
		}
	case ^ast.Binary_Expr:
		if n.op.kind == .Cmp_And || n.op.kind == .Cmp_Or {
			left, right := fold_gate(n.left, checker_args), fold_gate(n.right, checker_args)
			decides: Gate = .False if n.op.kind == .Cmp_And else .True
			if left == decides || right == decides do return decides
			return left if left == right else .Unknown
		}
		left, left_ok := optimization_mode_value(n.left, checker_args)
		right, right_ok := optimization_mode_value(n.right, checker_args)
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

// The rank of `.Speed` and its like, or of the mode that odin checks with: the last -o: flag of checker_args, else
// odin's default.
@(private = "file")
optimization_mode_value :: proc(expr: ^ast.Expr, checker_args: string) -> (rank: int, ok: bool) {
	#partial switch n in expr.derived {
	case ^ast.Paren_Expr:
		return optimization_mode_value(n.expr, checker_args)
	case ^ast.Implicit_Selector_Expr:
		return slice.linear_search(OPTIMIZATION_MODE_NAMES[:], n.field.name)
	case ^ast.Ident:
		if n.name != "ODIN_OPTIMIZATION_MODE" do return 0, false
		mode := "minimal"
		for word in split_checker_args(checker_args) {
			if strings.has_prefix(word, "-o:") do mode = word[len("-o:"):]
		}
		for name, i in OPTIMIZATION_MODE_NAMES {
			if strings.equal_fold(name, mode) do return i, true
		}
	}
	return 0, false
}
