#+private file

package server

import "core:odin/ast"
import "core:strings"

Type_Info_Walker :: struct {
	symbols: SymbolAndNodeMap,
	// The top-level declaration being walked, which holds every use of a local.
	decl:    ^ast.Node,
	out:     [dynamic]Modernize_Fix,
}

// `Type_Info.variant` holds pointers since Odin dev-2026-12, and the compiler warns about the value forms
// `case runtime.Type_Info_X:` and `.(runtime.Type_Info_X)`. A `^` before the type is the whole change where the value is
// only read through its fields. Where it is copied, passed on or bound by reference, its type would change, so the
// form stays and the warning too.
@(private = "package")
type_info_pointer_fixes :: proc(document: ^Document) -> []Modernize_Fix {
	if !strings.contains(document.ast.src, "Type_Info_") do return nil
	w := Type_Info_Walker {
		symbols = resolve_entire_file(document),
		out     = make([dynamic]Modernize_Fix, context.temp_allocator),
	}
	visitor := ast.Visitor {
		data = &w,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil do return nil
			visit((^Type_Info_Walker)(visitor.data), node)
			return visitor
		},
	}
	for decl in document.ast.decls {
		w.decl = decl
		ast.walk(&visitor, decl)
	}
	return w.out[:]
}

visit :: proc(w: ^Type_Info_Walker, node: ^ast.Node) {
	#partial switch n in node.derived {
	case ^ast.Type_Switch_Stmt:
		tag, is_assign := n.tag.derived.(^ast.Assign_Stmt)
		if !is_assign || len(tag.lhs) != 1 || len(tag.rhs) != 1 || n.body == nil do return
		// `&info` binds a pointer already.
		if !reads_fields_only(w, tag.lhs[0]) do return
		body, is_block := n.body.derived.(^ast.Block_Stmt)
		if !is_block do return
		subject := tag.rhs[0]
		// `in &ti.variant` binds a pointer to the value, so without the `&` the binding keeps its type. That takes
		// every case.
		address, is_address := subject.derived.(^ast.Unary_Expr)
		if is_address && address.op.kind == .And {
			subject = address.expr
			for stmt in body.stmts {
				clause := stmt.derived.(^ast.Case_Clause) or_continue
				for type in clause.list {
					ident, is_ident := type.derived.(^ast.Ident)
					if !(is_ident && ident.name == "nil") && !holds_pointer_to(w, subject, type) do return
				}
			}
			add_fix(w, address.pos.offset, address.expr.pos.offset, "")
		}
		for stmt in body.stmts {
			clause := stmt.derived.(^ast.Case_Clause) or_continue
			for type in clause.list do point_at(w, subject, type)
		}
	case ^ast.Selector_Expr:
		if assertion, ok := unparen(n.expr).derived.(^ast.Type_Assertion); ok do point_at(w, assertion.expr, assertion.type)
	case ^ast.Value_Decl:
		if len(n.values) != 1 || len(n.names) == 0 || n.type != nil do return
		value := unparen(n.values[0])
		if checked, ok := value.derived.(^ast.Or_Return_Expr); ok do value = unparen(checked.expr)
		if checked, ok := value.derived.(^ast.Or_Branch_Expr); ok do value = unparen(checked.expr)
		assertion, ok := value.derived.(^ast.Type_Assertion)
		if ok && reads_fields_only(w, n.names[0]) do point_at(w, assertion.expr, assertion.type)
	}
}

// Adds `^` before type when the union that subject resolves to holds a pointer to it.
point_at :: proc(w: ^Type_Info_Walker, subject, type: ^ast.Expr) {
	if holds_pointer_to(w, subject, type) do add_fix(w, type.pos.offset, type.pos.offset, "^")
}

add_fix :: proc(w: ^Type_Info_Walker, start, end: int, text: string) {
	append(
		&w.out,
		Modernize_Fix {
			rule = "type-info-pointer",
			title = "Use the pointer that Type_Info.variant holds",
			start = start,
			end = end,
			text = text,
		},
	)
}

// Whether type is a `Type_Info_X` and the union that subject resolves to holds `^Type_Info_X`.
holds_pointer_to :: proc(w: ^Type_Info_Walker, subject, type: ^ast.Expr) -> bool {
	if type == nil do return false
	name := type_info_name(type)
	if name == "" do return false
	resolved, found := w.symbols[uintptr(subject)]
	if !found || resolved.is_unresolved || resolved.symbol == nil do return false
	variants := resolved.symbol.value.(SymbolUnionValue) or_else {}
	for variant in variants.types {
		pointer := variant.derived.(^ast.Pointer_Type) or_continue
		if type_info_name(pointer.elem) == name do return true
	}
	return false
}

// The name of `Type_Info_X` or `pkg.Type_Info_X`, or empty.
type_info_name :: proc(type: ^ast.Expr) -> string {
	name := ""
	#partial switch n in type.derived {
	case ^ast.Ident:
		name = n.name
	case ^ast.Selector_Expr:
		if n.field != nil do name = n.field.name
	}
	return name if strings.has_prefix(name, "Type_Info_") else ""
}

Name_Uses :: struct {
	name:    string,
	// Identifiers that declare the name, select a field from it or are a field themselves.
	allowed: map[^ast.Node]struct{},
	other:   bool,
}

// Whether every use of the name that binding declares selects a field. It goes by name over the whole top-level
// declaration, so a use of another local with that name counts too.
reads_fields_only :: proc(w: ^Type_Info_Walker, binding: ^ast.Expr) -> bool {
	ident, is_ident := binding.derived.(^ast.Ident)
	if !is_ident do return false
	if ident.name == "_" do return true
	uses := Name_Uses {
		name    = ident.name,
		allowed = make(map[^ast.Node]struct{}, context.temp_allocator),
	}
	visitor := ast.Visitor {
		data = &uses,
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil do return nil
			uses := (^Name_Uses)(visitor.data)
			#partial switch n in node.derived {
			case ^ast.Ident:
				if n.name == uses.name && node not_in uses.allowed do uses.other = true
			case ^ast.Selector_Expr:
				uses.allowed[n.expr] = {}
				uses.allowed[n.field] = {}
			case ^ast.Implicit_Selector_Expr:
				uses.allowed[n.field] = {}
			case ^ast.Field_Value:
				uses.allowed[n.field] = {}
			case ^ast.Field:
				for name in n.names do uses.allowed[name] = {}
			case ^ast.Value_Decl:
				for name in n.names do uses.allowed[name] = {}
			case ^ast.Type_Switch_Stmt:
				if tag, ok := n.tag.derived.(^ast.Assign_Stmt); ok do for name in tag.lhs do uses.allowed[name] = {}
			}
			return visitor
		},
	}
	ast.walk(&visitor, w.decl)
	return !uses.other
}
