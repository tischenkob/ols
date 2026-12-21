package server

import "core:fmt"
import "core:odin/ast"
import "core:strings"

import "src:common"

lint_allocator :: proc(ctx: ^LintContext, node: ^ast.Node, diags: ^[dynamic]Diagnostic) {
	if !ctx.config.enable_lint_allocator do return

	lit := node.derived.(^ast.Proc_Lit) or_else nil
	if lit == nil || lit.body == nil do return

	// Uses inside a nested proc literal belong to that literal's own visit.
	uses := make([dynamic]IdentUse, context.temp_allocator)
	for use in collect_ident_uses(lit.body) {
		nested := false
		for parent in use.parents {
			if _, is_lit := parent.derived.(^ast.Proc_Lit); is_lit {
				nested = true
				break
			}
		}
		if !nested do append(&uses, use)
	}

	allocator_mismatch(ctx, uses[:], diags)
	make_len_append(ctx, uses[:], diags)

	if ctx.document.ast.syntax_error_count != 0 do return
	for use in uses {
		_, name := called(use)
		if name != "make" && name != "new" && name != "tprintf" do continue
		lifetime := Allocation_Lifetime {
			ctx = ctx,
			diags = diags,
			bindings = make(map[^ast.Ident]Allocation_State, context.temp_allocator),
			visible = make(map[string]^ast.Ident, context.temp_allocator),
			proc_lit = lit,
		}
		if body, ok := lit.body.derived.(^ast.Block_Stmt); ok {
			allocation_scope(&lifetime, body)
		}
		break
	}
}

@(private = "file")
Allocation_State :: enum {
	Unknown,
	Live,
	Released,
	Temp_Live,
	Temp_Reset,
	Temp_Reported,
}

@(private = "file")
Allocation_Lifetime :: struct {
	ctx:      ^LintContext,
	diags:    ^[dynamic]Diagnostic,
	bindings: map[^ast.Ident]Allocation_State,
	visible:  map[string]^ast.Ident,
	proc_lit: ^ast.Proc_Lit,
	in_defer: bool,
}

@(private = "file")
Allocation_Scope :: struct {
	defers:  [dynamic]^ast.Stmt,
	shadows: [dynamic]struct {name, previous: ^ast.Ident},
}

@(private = "file")
allocation_scope :: proc(lifetime: ^Allocation_Lifetime, block: ^ast.Block_Stmt) -> (falls_through: bool) {
	scope: Allocation_Scope
	scope.defers.allocator = context.temp_allocator
	scope.shadows.allocator = context.temp_allocator
	falls_through = allocation_stmts(lifetime, block.stmts, &scope)
	lifetime.in_defer = true
	#reverse for stmt in scope.defers {
		allocation_stmt(lifetime, stmt, &scope)
	}
	lifetime.in_defer = false
	allocation_restore_shadows(lifetime, &scope)
	return
}

@(private = "file")
allocation_restore_shadows :: proc(lifetime: ^Allocation_Lifetime, scope: ^Allocation_Scope) {
	#reverse for shadow in scope.shadows {
		delete_key(&lifetime.bindings, shadow.name)
		if shadow.previous == nil {
			delete_key(&lifetime.visible, shadow.name.name)
		} else {
			lifetime.visible[shadow.name.name] = shadow.previous
		}
	}
}

@(private = "file")
allocation_if :: proc(lifetime: ^Allocation_Lifetime, stmt: ^ast.If_Stmt) {
	scope: Allocation_Scope
	scope.shadows.allocator = context.temp_allocator
	if stmt.init != nil do allocation_stmt(lifetime, stmt.init, &scope)
	allocation_reads(lifetime, stmt.cond)

	// The alternatives share the initializer's bindings, but each starts with their original states.
	before := lifetime.bindings
	separate := stmt.else_stmt != nil && len(before) != 0
	if separate {
		lifetime.bindings = make(map[^ast.Ident]Allocation_State, len(before), context.temp_allocator)
		for binding, state in before do lifetime.bindings[binding] = state
	}
	if body, ok := stmt.body.derived.(^ast.Block_Stmt); ok do allocation_scope(lifetime, body)
	if separate do lifetime.bindings = before

	if stmt.else_stmt != nil {
		#partial switch alternative in stmt.else_stmt.derived {
		case ^ast.Block_Stmt:
			allocation_scope(lifetime, alternative)
		case ^ast.If_Stmt:
			allocation_if(lifetime, alternative)
		}
	}
	allocation_restore_shadows(lifetime, &scope)
}

@(private = "file")
allocation_stmts :: proc(
	lifetime: ^Allocation_Lifetime,
	stmts: []^ast.Stmt,
	scope: ^Allocation_Scope,
) -> bool {
	for stmt in stmts {
		#partial switch s in stmt.derived {
		case ^ast.Block_Stmt:
			if !allocation_scope(lifetime, s) do return false
		case ^ast.If_Stmt:
			clear(&lifetime.bindings)
			allocation_if(lifetime, s)
		case ^ast.When_Stmt:
			// A compile-time branch introduces no scope. Its defers run at the surrounding exit.
			for branch in when_branches(lifetime.ctx.when_env, s) {
				if !branch.active do continue
				if block, ok := branch.body.derived.(^ast.Block_Stmt); ok {
					if !allocation_stmts(lifetime, block.stmts, scope) do return false
				}
			}
		case ^ast.Defer_Stmt:
			if s.stmt != nil do append(&scope.defers, s.stmt)
		case ^ast.Return_Stmt:
			allocation_reads(lifetime, stmt)
			return false
		case:
			allocation_stmt(lifetime, stmt, scope)
		}
	}
	return true
}

@(private = "file")
allocation_stmt :: proc(lifetime: ^Allocation_Lifetime, stmt: ^ast.Stmt, scope: ^Allocation_Scope) {
	#partial switch s in stmt.derived {
	case ^ast.Value_Decl:
		for value in s.values do allocation_reads(lifetime, value)
		if s.is_using do clear(&lifetime.bindings)
		for expr in s.names {
			name, ok := expr.derived.(^ast.Ident)
			if !ok || name.name == "_" do continue
			append(&scope.shadows, {name, lifetime.visible[name.name]})
			lifetime.visible[name.name] = name
			if !s.is_mutable || len(s.attributes) > 0 || len(s.names) != 1 do continue
			lifetime.bindings[name] = allocation_state(lifetime.ctx, s.values)
		}
	case ^ast.Assign_Stmt:
		for value in s.rhs do allocation_reads(lifetime, value)
		for lhs in s.lhs {
			if replaces_temp_allocator(lhs) {
				for _, &state in lifetime.bindings {
					if state >= .Temp_Live do state = .Unknown
				}
			}
			if name, ok := unparen(lhs).derived.(^ast.Ident); ok {
				key, tracked := allocation_binding(lifetime, name)
				if !tracked do continue
				state := Allocation_State.Unknown
				if s.op.kind == .Eq && len(s.lhs) == 1 do state = allocation_state(lifetime.ctx, s.rhs)
				lifetime.bindings[key] = state
			} else {
				allocation_reads(lifetime, lhs)
			}
		}
	case ^ast.Expr_Stmt:
		allocation_reads(lifetime, s.expr)
	case ^ast.Empty_Stmt:
	case:
		// A branch, loop or unknown action can release an allocation or change its binding.
		clear(&lifetime.bindings)
	}
}

@(private = "file")
allocation_builtin :: proc(ctx: ^LintContext, call: ^ast.Call_Expr) -> string {
	name, ok := call.expr.derived.(^ast.Ident)
	if !ok do return ""
	switch name.name {
	case "make", "new", "free", "free_all", "delete", "len", "cap", "copy":
		resolved, ok := lint_symbols(ctx)[uintptr(name)]
		if ok && !resolved.is_unresolved && resolved.symbol.pkg == "$builtin" do return name.name
		if ok && !resolved.is_unresolved do return ""

		// The whole-file resolver can omit a call to a builtin procedure group if it cannot pick an overload.
		symbol, found := lookup(name.name, "$builtin", ctx.document.fullpath)
		if !found || .Builtin not_in symbol.flags do return ""
		if _, shadowed := lookup(name.name, ctx.document.package_name, ctx.document.fullpath); shadowed do return ""
		top := top_level_stmt_at(ctx.document.ast.decls[:], name.pos.offset)
		if top == nil do return ""
		decl := visible_declaration(ctx, top, name.name, name.pos.offset)
		if decl.ident == nil && !decl.through_using do return name.name
	}
	return ""
}

@(private = "file")
allocation_state :: proc(ctx: ^LintContext, values: []^ast.Expr) -> Allocation_State {
	if len(values) != 1 do return .Unknown
	call := unparen(values[0]).derived.(^ast.Call_Expr) or_else nil
	if call == nil || len(call.args) == 0 do return .Unknown
	if sel, ok := call.expr.derived.(^ast.Selector_Expr); ok && sel.field != nil {
		if field, ok := sel.field.derived.(^ast.Ident); ok && field.name == "tprintf" {
			if core_allocation_callee(ctx, call, "core:fmt") == "tprintf" do return .Temp_Live
		}
	}
	name := allocation_builtin(ctx, call)
	if name != "make" && name != "new" do return .Unknown
	if arg, ok := allocator_arg(ctx.src, call); ok && temp_allocator_expr(arg) do return .Temp_Live
	if temp_allocator_expr(call.args[len(call.args) - 1]) do return .Temp_Live
	return .Live
}

@(private = "file")
core_allocation_callee :: proc(ctx: ^LintContext, call: ^ast.Call_Expr, import_path: string) -> string {
	pkg, name, ok := core_callee(ctx, call)
	if !ok do return ""
	for imp in ctx.document.imports {
		if imp.name == pkg && len(imp.original) == len(import_path) + 2 {
			if imp.original[1:len(imp.original) - 1] == import_path do return name
		}
	}
	return ""
}

@(private = "file")
temp_allocator_expr :: proc(expr: ^ast.Expr) -> bool {
	if expr == nil do return false
	sel := unparen(expr).derived.(^ast.Selector_Expr) or_else nil
	if sel == nil || sel.expr == nil || sel.field == nil do return false
	base := unparen(sel.expr).derived.(^ast.Implicit) or_else nil
	field := sel.field.derived.(^ast.Ident) or_else nil
	return base != nil && base.tok.kind == .Context && field != nil && field.name == "temp_allocator"
}

@(private = "file")
replaces_temp_allocator :: proc(expr: ^ast.Expr) -> bool {
	expr := unparen(expr)
	if implicit, ok := expr.derived.(^ast.Implicit); ok do return implicit.tok.kind == .Context
	for sel := expr.derived.(^ast.Selector_Expr) or_else nil; sel != nil; {
		if temp_allocator_expr(sel) do return true
		if sel.expr == nil do return false
		sel = unparen(sel.expr).derived.(^ast.Selector_Expr) or_else nil
	}
	return false
}

@(private = "file")
allocation_binding :: proc(lifetime: ^Allocation_Lifetime, name: ^ast.Ident) -> (^ast.Ident, bool) {
	if len(lifetime.bindings) == 0 do return nil, false
	key := lifetime.visible[name.name]
	if lifetime.in_defer {
		// The deferred statement keeps its lexical binding even when a later declaration shadows it.
		decl := visible_declaration(lifetime.ctx, lifetime.proc_lit, name.name, name.pos.offset)
		if decl.through_using do return nil, false
		key = decl.ident
	}
	return key, key in lifetime.bindings
}

@(private = "file")
allocation_release :: proc(lifetime: ^Allocation_Lifetime, call: ^ast.Call_Expr, target: ^ast.Ident) {
	key, tracked := allocation_binding(lifetime, target)
	if !tracked do return
	switch lifetime.bindings[key] {
	case .Unknown, .Temp_Reset, .Temp_Reported:
	case .Live, .Temp_Live:
		lifetime.bindings[key] = .Released
	case .Released:
		append(
			lifetime.diags,
			Diagnostic {
				range = common.get_token_range(call, lifetime.ctx.src),
				severity = .Warning,
				code = "double-free",
				message = fmt.tprintf("'%s' is released again", target.name),
			},
		)
	}
}

@(private = "file")
allocation_reset :: proc(lifetime: ^Allocation_Lifetime, node: ^ast.Node) {
	call := node.derived.(^ast.Call_Expr) or_else nil
	if call == nil || len(call.args) == 0 do return
	arg := call.args[0]
	if named, ok := arg.derived.(^ast.Field_Value); ok {
		field := named.field.derived.(^ast.Ident) or_else nil
		if field == nil || field.name != "allocator" do return
		arg = named.value
	}
	if !temp_allocator_expr(arg) || allocation_builtin(lifetime.ctx, call) != "free_all" do return

	// Values already invalidated by an earlier reset retain their state.
	for _, &state in lifetime.bindings {
		if state == .Temp_Live do state = .Temp_Reset
	}
}

@(private = "file")
allocation_release_target :: proc(name: string, args: []^ast.Expr) -> (target: ^ast.Ident, index: int) {
	for arg, i in args {
		expr := arg
		if named, ok := arg.derived.(^ast.Field_Value); ok {
			field := named.field.derived.(^ast.Ident) or_continue
			switch name {
			case "delete":
				if field.name != "array" && field.name != "str" && field.name != "m" do continue
			case "free":
				if field.name != "ptr" do continue
			}
			expr = named.value
		} else if i != 0 {
			continue
		}
		return unparen(expr).derived.(^ast.Ident) or_else nil, i
	}
	return
}

@(private = "file")
allocation_reads :: proc(lifetime: ^Allocation_Lifetime, node: ^ast.Node) {
	if len(lifetime.bindings) == 0 do return
	node := node
	if paren, ok := node.derived.(^ast.Paren_Expr); ok do node = unparen(paren.expr)
	if call, ok := node.derived.(^ast.Call_Expr); ok && len(call.args) > 0 {
		name := allocation_builtin(lifetime.ctx, call)
		if name == "delete" || name == "free" {
			if target, index := allocation_release_target(name, call.args); target != nil {
				for arg, i in call.args {
					if i != index do allocation_reads(lifetime, arg)
				}
				allocation_release(lifetime, call, target)
				return
			}
		}
	}
	allocation_reset(lifetime, node)
	uses: for use in collect_ident_uses(node) {
		if is_member_name(use) do continue
		key, tracked := allocation_binding(lifetime, use.ident)
		if !tracked do continue
		for parent in use.parents {
			if _, nested := parent.derived.(^ast.Proc_Lit); nested do continue uses
		}

		child: ^ast.Node = use.ident
		accessed := false
		#reverse for parent in use.parents {
			through := false
			#partial switch p in parent.derived {
			case ^ast.Paren_Expr:
				child = parent
				continue
			case ^ast.Index_Expr:
				through = p.expr == child
			case ^ast.Selector_Expr:
				through = p.expr == child
			case ^ast.Deref_Expr:
				through = true
			case ^ast.Slice_Expr:
				if p.expr == child {
					if !accessed do allocation_access(lifetime, use.ident, key)
					lifetime.bindings[key] = .Unknown
					continue uses
				}
			case ^ast.Unary_Expr:
				if p.op.kind == .And {
					if accessed {
						lifetime.bindings[key] = .Unknown
					} else {
						// An alias to the binding itself can change even a later allocation.
						delete_key(&lifetime.bindings, key)
					}
					continue uses
				}
			case ^ast.Call_Expr:
				name := allocation_builtin(lifetime.ctx, p)
				if name == "len" || name == "cap" do continue uses
				state := lifetime.bindings[key]
				if !accessed && child != p.expr && state >= .Temp_Live {
					allocation_temp_access(lifetime, use.ident, key)
					// Printing and owned copies consume the value without retaining an alias.
					if name == "copy" ||
					   core_allocation_callee(lifetime.ctx, p, "core:fmt") != "" ||
					   core_allocation_callee(lifetime.ctx, p, "core:strings") == "clone" {
						continue uses
					}
				}
			case ^ast.Field_Value:
				if p.value == child {
					child = parent
					continue
				}
			case ^ast.Return_Stmt:
				allocation_temp_access(lifetime, use.ident, key)
			}
			if !through do break
			if !accessed do allocation_access(lifetime, use.ident, key)
			accessed = true
			child = parent
		}
		if !accessed {
			// A copy or unknown call can retain the value, so stop tracking that allocation.
			lifetime.bindings[key] = .Unknown
		}
	}
}

@(private = "file")
allocation_access :: proc(lifetime: ^Allocation_Lifetime, target: ^ast.Ident, key: ^ast.Ident) {
	if lifetime.bindings[key] != .Released {
		allocation_temp_access(lifetime, target, key)
		return
	}
	append(
		lifetime.diags,
		Diagnostic {
			range = common.get_token_range(target, lifetime.ctx.src),
			severity = .Warning,
			code = "use-after-free",
			message = fmt.tprintf("'%s' is accessed after release", target.name),
		},
	)
}

@(private = "file")
allocation_temp_access :: proc(lifetime: ^Allocation_Lifetime, target: ^ast.Ident, key: ^ast.Ident) {
	if lifetime.bindings[key] != .Temp_Reset do return
	lifetime.bindings[key] = .Temp_Reported
	append(
		lifetime.diags,
		Diagnostic {
			range = common.get_token_range(target, lifetime.ctx.src),
			severity = .Warning,
			code = "temp-use-after-reset",
			message = fmt.tprintf("'%s' is accessed after its temporary allocator is reset", target.name),
		},
	)
}

@(private = "file")
Alloc :: struct {
	name:      string,
	allocator: string,
	offset:    int,
}

@(private = "file")
allocator_mismatch :: proc(ctx: ^LintContext, uses: []IdentUse, diags: ^[dynamic]Diagnostic) {
	allocs := make([dynamic]Alloc, context.temp_allocator)

	for use in uses {
		call, callee := called(use)
		if call == nil do continue

		if allocates(callee) {
			// A dynamic array or a map stores its allocator, so `delete` frees with the right one.
			if callee == "make" && len(call.args) > 0 {
				#partial switch _ in call.args[0].derived {
				case ^ast.Dynamic_Array_Type, ^ast.Map_Type:
					continue
				}
				#partial switch _ in named_type_value(ctx, call.args[0]) {
				case SymbolDynamicArrayValue, SymbolMapValue:
					continue
				}
			}
			arg, has_allocator := allocator_arg(ctx.src, call)
			if !has_allocator do continue
			name, has_name := assigned_name(use.parents, call)
			if !has_name do continue
			append(&allocs, Alloc{name, strip_space(node_text(ctx.src, arg)), call.pos.offset})
			continue
		}

		if !frees(callee) || len(call.args) == 0 do continue
		target := call.args[0].derived.(^ast.Ident) or_else nil
		if target == nil do continue
		alloc, allocated := last_alloc(allocs[:], target.name, call.pos.offset)
		if !allocated || alloc.allocator == "context.allocator" do continue

		arg, has_allocator := free_allocator(ctx.src, call)
		if has_allocator && strip_space(node_text(ctx.src, arg)) == alloc.allocator do continue

		append(
			diags,
			Diagnostic {
				range = common.get_token_range(call, ctx.src),
				severity = .Warning,
				code = "allocator-mismatch",
				message = fmt.tprintf(
					"'%s' was allocated with %s but freed with the context allocator",
					target.name,
					alloc.allocator,
				),
			},
		)

		start, end, text := call.close.offset, call.close.offset, fmt.tprintf(", %s", alloc.allocator)
		if has_allocator {
			start, end, text = arg.pos.offset, arg.end.offset, alloc.allocator
		}
		append(
			&ctx.fixes,
			Lint_Fix{start, end, fmt.tprintf("Free with %s", alloc.allocator), text, "allocator-mismatch"},
		)
	}
}

// The value of the type a name such as `Array :: [dynamic]int` declares, `distinct` or not; nil for
// anything but a resolved identifier or selector.
@(private = "file")
named_type_value :: proc(ctx: ^LintContext, expr: ^ast.Expr) -> SymbolValue {
	#partial switch _ in expr.derived {
	case ^ast.Ident, ^ast.Selector_Expr:
		if resolved, ok := lint_symbols(ctx)[uintptr(expr)]; ok && resolved.symbol != nil do return resolved.symbol.value
	}
	return nil
}

@(private = "file")
make_len_append :: proc(ctx: ^LintContext, uses: []IdentUse, diags: ^[dynamic]Diagnostic) {
	for use, i in uses {
		if len(use.parents) == 0 do continue
		decl := use.parents[len(use.parents) - 1].derived.(^ast.Value_Decl) or_else nil
		if decl == nil || !decl.is_mutable || len(decl.names) != 1 || len(decl.values) != 1 do continue
		if (decl.names[0].derived.(^ast.Ident) or_else nil) != use.ident do continue

		call := decl.values[0].derived.(^ast.Call_Expr) or_else nil
		if call == nil || len(call.args) != 2 do continue
		callee := call.expr.derived.(^ast.Ident) or_else nil
		if callee == nil || callee.name != "make" do continue
		_, is_dynamic := call.args[0].derived.(^ast.Dynamic_Array_Type)
		_, is_named_dynamic := named_type_value(ctx, call.args[0]).(SymbolDynamicArrayValue)
		if !is_dynamic && !is_named_dynamic do continue

		// The second argument is a length only when it is a number or len(); otherwise it is the allocator.
		length := call.args[1]
		if lit, is_lit := length.derived.(^ast.Basic_Lit); is_lit {
			if lit.tok.text == "0" do continue
		} else if len_call, is_call := length.derived.(^ast.Call_Expr);
		   !is_call ||
		   (len_call.expr.derived.(^ast.Ident) or_else nil) == nil ||
		   len_call.expr.derived.(^ast.Ident).name != "len" {
			continue
		}
		if !grown_by_append(uses[i + 1:], use.ident.name) do continue

		text := strip_space(node_text(ctx.src, length))
		append(
			diags,
			Diagnostic {
				range = common.get_token_range(call, ctx.src),
				severity = .Warning,
				code = "make-len-append",
				message = fmt.tprintf(
					"'%s' starts with %s elements and append adds after them; use make([dynamic]T, 0, %s) for capacity",
					use.ident.name,
					text,
					text,
				),
			},
		)
		append(
			&ctx.fixes,
			Lint_Fix {
				length.pos.offset,
				length.end.offset,
				"Make with capacity instead of length",
				fmt.tprintf("0, %s", text),
				"make-len-append",
			},
		)
	}
}

// The call this identifier names, either `f(…)` or `pkg.f(…)`.
@(private = "file")
called :: proc(use: IdentUse) -> (call: ^ast.Call_Expr, name: string) {
	n := len(use.parents)
	if n == 0 do return

	if c, is_call := use.parents[n - 1].derived.(^ast.Call_Expr); is_call {
		if (c.expr.derived.(^ast.Ident) or_else nil) == use.ident {
			return c, use.ident.name
		}
		return
	}
	if sel, is_sel := use.parents[n - 1].derived.(^ast.Selector_Expr); is_sel && n >= 2 {
		if (sel.field.derived.(^ast.Ident) or_else nil) != use.ident do return
		if c, is_call := use.parents[n - 2].derived.(^ast.Call_Expr); is_call {
			if (c.expr.derived.(^ast.Selector_Expr) or_else nil) == sel {
				return c, use.ident.name
			}
		}
	}
	return
}

@(private = "file")
allocates :: proc(name: string) -> bool {
	switch name {
	case "make",
	     "new",
	     "new_clone",
	     "clone",
	     "to_string",
	     "concatenate",
	     "join",
	     "aprintf",
	     "aprintfln",
	     "aprint",
	     "aprintln":
		return true
	}
	return strings.has_prefix(name, "clone_") || strings.has_suffix(name, "_clone")
}

@(private = "file")
frees :: proc(name: string) -> bool {
	switch name {
	case "delete", "free", "delete_string", "delete_slice", "delete_map", "delete_dynamic_array":
		return true
	}
	return false
}

// ponytail: an allocator argument is recognised by its source text, so two different
// allocators spelled the same way compare equal.
@(private = "file")
allocator_arg :: proc(src: string, call: ^ast.Call_Expr) -> (arg: ^ast.Expr, ok: bool) {
	for a in call.args {
		field_value := a.derived.(^ast.Field_Value) or_else nil
		if field_value == nil do continue
		field := field_value.field.derived.(^ast.Ident) or_else nil
		if field != nil && field.name == "allocator" do return field_value.value, true
	}
	if len(call.args) == 0 do return

	last := call.args[len(call.args) - 1]
	text := strip_space(node_text(src, last))
	if strings.has_prefix(text, "context.temp_allocator") do return last, true
	_, is_ident := last.derived.(^ast.Ident)
	_, is_selector := last.derived.(^ast.Selector_Expr)
	if (is_ident || is_selector) && strings.contains(text, "allocator") do return last, true
	return
}

// A free takes its allocator by position, whatever the argument is called.
@(private = "file")
free_allocator :: proc(src: string, call: ^ast.Call_Expr) -> (arg: ^ast.Expr, ok: bool) {
	if a, found := allocator_arg(src, call); found do return a, true
	if len(call.args) >= 2 do return call.args[len(call.args) - 1], true
	return
}

@(private = "file")
assigned_name :: proc(parents: []^ast.Node, call: ^ast.Call_Expr) -> (name: string, ok: bool) {
	#reverse for parent in parents {
		names, values, is_store := store_parts(parent)
		if !is_store do continue
		if len(names) != 1 || len(values) != 1 do return
		if (values[0].derived.(^ast.Call_Expr) or_else nil) != call do return
		ident := names[0].derived.(^ast.Ident) or_else nil
		if ident == nil do return
		return ident.name, true
	}
	return
}

@(private = "file")
store_parts :: proc(node: ^ast.Node) -> (names: []^ast.Expr, values: []^ast.Expr, ok: bool) {
	#partial switch n in node.derived {
	case ^ast.Value_Decl:
		if !n.is_mutable do return
		return n.names, n.values, true
	case ^ast.Assign_Stmt:
		return n.lhs, n.rhs, true
	}
	return
}

@(private = "file")
last_alloc :: proc(allocs: []Alloc, name: string, before: int) -> (found: Alloc, ok: bool) {
	for alloc in allocs {
		if alloc.name == name && alloc.offset < before {
			found, ok = alloc, true
		}
	}
	return
}

// The first use of `name` that is not `len(x)` or `cap(x)` appends to it.
@(private = "file")
grown_by_append :: proc(uses: []IdentUse, name: string) -> bool {
	for use in uses {
		if use.ident.name != name do continue
		if measured(use) do continue
		return appended(use)
	}
	return false
}

@(private = "file")
measured :: proc(use: IdentUse) -> bool {
	n := len(use.parents)
	if n == 0 do return false
	call := use.parents[n - 1].derived.(^ast.Call_Expr) or_else nil
	if call == nil do return false
	callee := call.expr.derived.(^ast.Ident) or_else nil
	return callee != nil && (callee.name == "len" || callee.name == "cap")
}

@(private = "file")
appended :: proc(use: IdentUse) -> bool {
	n := len(use.parents)
	if n < 2 do return false
	unary := use.parents[n - 1].derived.(^ast.Unary_Expr) or_else nil
	if unary == nil || unary.op.kind != .And do return false
	call := use.parents[n - 2].derived.(^ast.Call_Expr) or_else nil
	if call == nil || len(call.args) == 0 do return false
	if (call.args[0].derived.(^ast.Unary_Expr) or_else nil) != unary do return false
	callee := call.expr.derived.(^ast.Ident) or_else nil
	if callee == nil do return false

	switch callee.name {
	case "append", "append_elem", "append_elems", "append_elem_string":
		return true
	}
	return false
}
