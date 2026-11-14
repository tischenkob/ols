#+private file
package server

import "core:odin/ast"
import "core:slice"
import "core:strings"

import "src:common"

// Set while overload_references asks get_references for the plain references of the overload.
@(thread_local)
in_overload_references: bool

// References of the procedure that a group call at position picks, or of the procedure at position when a group
// lists it: its own uses plus the group calls that resolve to it. Not handled elsewhere, including on the group
// itself and on a group call whose overload does not resolve to one member.
@(private = "package")
overload_references :: proc(
	document: ^Document,
	position: common.Position,
	include_declaration: bool,
) -> (
	locations: []common.Location,
	handled: bool,
) {
	if !common.config.enable_overload_resolution || in_overload_references do return

	h := Call_Hierarchy{{}, make(map[string]^Document, context.temp_allocator)}
	h.documents[document.uri.uri] = document

	symbol := symbol_at(document, position) or_return
	if .Local in symbol.flags do return
	target := common.Location{symbol.uri, symbol.range}

	if is_group_decl(&h, target) {
		target = picked_overload(document, position, target) or_return
	}

	target_document := hierarchy_document(&h, target.uri)
	if target_document == nil do return
	decl := find_decl(target_document, target.range) or_return
	if len(decl.values) != 1 do return
	if _, is_proc := decl.values[0].derived.(^ast.Proc_Lit); !is_proc do return

	groups := proc_group_locations(&h, target_document, decl, Symbol{uri = target.uri, range = target.range}, {})
	if len(groups) == 0 do return

	in_overload_references = true
	base, base_ok := get_references(target_document, target.range.start, include_declaration = include_declaration)
	in_overload_references = false
	if !base_ok do return

	result := make([dynamic]common.Location, context.temp_allocator)
	append(&result, ..base)
	for group in groups {
		append_group_calls(&h, group, target, &result)
	}
	return result[:], true
}

// Whether the declaration at location has a procedure group as its value.
is_group_decl :: proc(h: ^Call_Hierarchy, location: common.Location) -> bool {
	document := hierarchy_document(h, location.uri)
	if document == nil do return false
	decl, found := find_decl(document, location.range)
	if !found || len(decl.values) != 1 do return false
	_, is_group := decl.values[0].derived.(^ast.Proc_Group)
	return is_group
}

// The one overload that the group call at position resolves to, when it is not the group itself.
picked_overload :: proc(
	document: ^Document,
	position: common.Position,
	group: common.Location,
) -> (
	common.Location,
	bool,
) {
	config := common.config
	config.enable_overload_resolution = true
	picked, ok := resolve_definition_location(document, position, &config)
	if !ok || len(picked) != 1 || same_location(picked[0], group) do return {}, false
	return picked[0], true
}

// The calls of group that resolve to target, appended to result once each.
append_group_calls :: proc(
	h: ^Call_Hierarchy,
	group: common.Location,
	target: common.Location,
	result: ^[dynamic]common.Location,
) {
	document := hierarchy_document(h, group.uri)
	if document == nil do return
	decl, found := find_decl(document, group.range)
	if !found do return
	name, is_ident := decl.names[0].derived.(^ast.Ident)
	if !is_ident do return
	symbol, ok := symbol_at(document, group.range.start)
	if !ok do return

	ast_context := globals_context(document)
	calls, _ := find_symbol_references(
		document,
		&ast_context,
		symbol,
		.Identifier,
		include_declaration = false,
		target_name = name.name,
	)
	for call in calls {
		call_document := hierarchy_document(h, call.uri)
		if call_document == nil do continue
		picked := picked_overload(call_document, call.range.start, group) or_continue
		if same_location(picked, target) && !slice.contains(result[:], call) {
			append(result, call)
		}
	}
}

same_location :: proc(a, b: common.Location) -> bool {
	return a.range == b.range && strings.equal_fold(a.uri, b.uri)
}
