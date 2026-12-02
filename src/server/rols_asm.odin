package server

import "core:odin/ast"
import "core:slice"

// Resolves what an `asm` template names outside itself: the types of its signature and specs, and the operands that
// are no name of the template, such as `foo` and `pkg.foo` in `call foo` and `call pkg.foo` (Odin dev-2026-12). So an
// import or a procedure used only there counts as used.
resolve_asm_template :: proc(template: ^ast.Asm_Template, data: ^FileResolveData) {
	own := make([dynamic]string, context.temp_allocator)
	for list in ([]^ast.Field_List{template.type.params, template.type.results} if template.type != nil else nil) {
		if list == nil do continue
		for field in list.list {
			// The names declare the operands, so only the types are uses.
			for name in field.names do if ident, is_ident := name.derived.(^ast.Ident); is_ident do append(&own, ident.name)
			resolve_node(field.type, data)
		}
	}
	for spec in template.specs {
		if spec.name != nil do append(&own, spec.name.name)
		resolve_node(spec.type, data)
	}
	for instruction in template.instructions {
		#partial switch n in instruction.derived {
		case ^ast.Asm_Instruction:
			for operand in n.operands do resolve_asm_operand(operand, own[:], data)
		case ^ast.Asm_Directive:
			for operand in n.operands do resolve_asm_operand(operand, own[:], data)
		}
	}
}

@(private = "file")
resolve_asm_operand :: proc(operand: ^ast.Expr, own: []string, data: ^FileResolveData) {
	if operand == nil {
		return
	}
	#partial switch n in operand.derived {
	case ^ast.Ident:
		if !slice.contains(own, n.name) do resolve_node(n, data)
	case ^ast.Selector_Expr:
		resolve_node(n, data)
	case ^ast.Asm_Memory_Operand:
		for part in ([]^ast.Expr{n.base, n.index, n.scale, n.disp}) do resolve_asm_operand(part, own, data)
		resolve_node(n.type, data)
	}
}
