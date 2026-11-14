package server

import "base:runtime"

import "core:log"
import "core:mem"
import "core:odin/ast"
import "core:odin/parser"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"

import "src:common"
import "src:spall"

prepare_references :: proc(
	document: ^Document,
	ast_context: ^AstContext,
	position_context: ^DocumentPositionContext,
) -> (
	symbol: Symbol,
	resolve_flag: ResolveReferenceFlag,
	ok: bool,
) {
	spall.trace(#procedure, document.fullpath)

	pkg := ""

	if position_context.label != nil && position_in_node(position_context.label, position_context.position) {
		if symbol, ok := resolve_label(ast_context, position_context.label.name); ok {
			return symbol, .Identifier, true
		}
	}

	if position_context.enum_type != nil {
		found := false
		done_enum: for field in position_context.enum_type.fields {
			if ident, ok := field.derived.(^ast.Ident); ok {
				if position_in_node(ident, position_context.position) {
					symbol = Symbol {
						pkg   = ast_context.current_package,
						range = common.get_token_range(ident, ast_context.file.src),
					}
					found = true
					resolve_flag = .Field
					break done_enum
				}
			} else if value, ok := field.derived.(^ast.Field_Value); ok {
				if position_in_node(value.field, position_context.position) {
					symbol = Symbol {
						range = common.get_token_range(value.field, ast_context.file.src),
						pkg   = ast_context.current_package,
					}
					found = true
					resolve_flag = .Field
					break done_enum
				} else if position_in_node(value.value, position_context.position) {
					if ident, ok := value.value.derived.(^ast.Ident); ok {
						symbol, ok = resolve_location_identifier(ast_context, ident^)
						if !ok {
							return
						}

						found = true
						resolve_flag = .Identifier
						break done_enum
					}
				}
			}
		}
		if !found {
			return
		}
	} else if position_context.bitset_type != nil {
		if position_in_node(position_context.bitset_type.elem, position_context.position) {
			symbol, ok = resolve_location_type_expression(ast_context, position_context.bitset_type.elem)
			if !ok {
				return
			}
			resolve_flag = .Identifier
		}
		return
	} else if position_context.union_type != nil {
		found := false
		for variant in position_context.union_type.variants {
			if position_in_node(variant, position_context.position) {
				if ident, _, ok := unwrap_pointer_ident(variant); ok {
					symbol, ok = resolve_location_identifier(ast_context, ident)
					resolve_flag = .Identifier

					if !ok {
						return
					}

					found = true

					break
				} else {
					return
				}
			}
		}
		if !found {
			return
		}

	} else if position_context.field_value != nil &&
	   !is_expr_basic_lit(position_context.field_value.field) &&
	   position_in_node(position_context.field_value.field, position_context.position) {
		if position_context.comp_lit != nil {
			symbol, ok = resolve_location_comp_lit_field(ast_context, position_context)
			if !ok {
				return
			}
		} else if position_context.call != nil {
			symbol, ok = resolve_location_proc_param_name(ast_context, position_context)
			if !ok {
				return
			}
		}

		resolve_flag = .Field
	} else if position_context.selector_expr != nil {
		if position_in_node(position_context.selector, position_context.position) &&
		   position_context.identifier != nil {
			ident := position_context.identifier.derived.(^ast.Ident)

			symbol, ok = resolve_location_identifier(ast_context, ident^)

			if !ok {
				return
			}

			resolve_flag = .Identifier
		} else {
			symbol, ok = resolve_location_selector(ast_context, position_context.selector_expr)
			symbol.flags -= {.Local}

			resolve_flag = .Field
		}
	} else if position_context.implicit {
		resolve_flag = .Field

		symbol, ok = resolve_location_implicit_selector(
			ast_context,
			position_context,
			position_context.implicit_selector_expr,
		)
		symbol.flags -= {.Local}

		if !ok {
			return
		}
	} else {
		// The order of these is important as a lot of the above can be defined within a struct so we
		// need to make sure we resolve that last
		if position_context.bit_field_type != nil {
			for field in position_context.bit_field_type.fields {
				if position_in_node(field.name, position_context.position) {
					symbol = Symbol {
						range = common.get_token_range(field.name, ast_context.file.src),
						pkg   = ast_context.current_package,
						uri   = document.uri.uri,
					}
					return symbol, .Field, true
				}
				if position_in_node(field.type, position_context.position) {
					node := get_desired_expr(field.type, position_context.position)
					if symbol, ok = resolve_location_type_expression(ast_context, node); ok {
						return symbol, .Identifier, true
					}
				}
			}
		}

		if position_context.struct_type != nil {
			for field in position_context.struct_type.fields.list {
				for name in field.names {
					if position_in_node(name, position_context.position) {
						symbol = Symbol {
							range = common.get_token_range(name, ast_context.file.src),
							pkg   = ast_context.current_package,
							uri   = document.uri.uri,
						}
						return symbol, .Field, true
					}
				}
				if position_in_node(field.type, position_context.position) {
					node := get_desired_expr(field.type, position_context.position)
					if symbol, ok = resolve_location_type_expression(ast_context, node); ok {
						return symbol, .Identifier, true
					}
				}
			}
		}

		// rols: the member of `offset_of(T, member)` is the field of T, and nothing when T lacks the field
		if _, _, is_member := offset_of_member_at_cursor(ast_context, position_context); is_member {
			symbol = resolve_location_offset_of_member(ast_context, position_context) or_return
			resolve_flag = .Field
		} else if position_context.identifier != nil {
			ident := position_context.identifier.derived.(^ast.Ident)
			symbol, ok = resolve_location_identifier(ast_context, ident^)

			resolve_flag = .Identifier

			if !ok {
				return
			}
		} else {
			return
		}
	}
	if symbol.uri == "" {
		symbol.uri = document.uri.uri
	}

	return symbol, resolve_flag, true
}

get_target_name :: proc(position_context: ^DocumentPositionContext, resolve_flag: ResolveReferenceFlag) -> string {
	if resolve_flag == .Field {
		if position_context.field != nil {
			if ident, ok := position_context.field.derived.(^ast.Ident); ok {
				return ident.name
			}
		}

		if position_context.implicit_selector_expr != nil {
			return position_context.implicit_selector_expr.field.name
		}
	}

	if position_context.identifier != nil {
		if ident, ok := position_context.identifier.derived.(^ast.Ident); ok {
			return ident.name
		}
	}

	return ""
}

resolve_references :: proc(
	document: ^Document,
	ast_context: ^AstContext,
	position_context: ^DocumentPositionContext,
	current_file_only := false,
	include_declaration := true,
	// rols: files stand in for the workspace walk
	files: []Package_File = {},
) -> (
	[]common.Location,
	bool,
) {
	spall.trace(#procedure, document.fullpath)

	symbol, resolve_flag, ok := prepare_references(document, ast_context, position_context)
	if !ok {
		return {}, true
	}

	// rols: delegates to the reusable search, with the platform variants of a declaration or of a member's type
	variants: []Symbol
	if (resolve_flag == .Identifier || resolve_flag == .Field) && !current_file_only {
		h := Call_Hierarchy{files, make(map[string]^Document, context.temp_allocator)}
		h.documents[document.uri.uri] = document
		if resolve_flag == .Identifier {
			variants = variant_symbols(declaration_variants(&h, symbol))
		} else {
			// The variants the rename cannot reach are check_rename's to report; references list the rest.
			variants, _ = field_variants(&h, symbol)
		}
	}
	return find_symbol_references(
		document,
		ast_context,
		symbol,
		resolve_flag,
		current_file_only,
		include_declaration,
		get_target_name(position_context, resolve_flag),
		files = files,
		variants = variants,
	)
}

// rols: reference search callable without a cursor position
// References to symbol in document and then across the workspace. When files is given it replaces the
// workspace walk and its texts are used instead of the disk. target_name, when known, skips files that
// do not contain it.
find_symbol_references :: proc(
	document: ^Document,
	ast_context: ^AstContext,
	symbol: Symbol,
	resolve_flag: ResolveReferenceFlag,
	current_file_only := false,
	include_declaration := true,
	target_name := "",
	files: []Package_File = {},
	// rols: a file must hold a `proc{` group literal that lists target_name, else the search skips it unparsed
	require_proc_group := false,
	// rols: platform variants of symbol (declaration_variants) count as symbol, and their declarations are added
	variants: []Symbol = {},
) -> (
	[]common.Location,
	bool,
) {
	spall.trace(#procedure, document.fullpath)

	locations := make([dynamic]common.Location, 0, ast_context.allocator)

	symbols_and_nodes := resolve_entire_file_for_references(document, ast_context.allocator, resolve_flag, target_name)

	for k, v in symbols_and_nodes {
		// rols: match a variant too, and skip the declaration of the one matched
		if matched, is_match := reference_target(v.symbol^, symbol, variants); is_match {
			node_uri := common.create_uri(v.node.pos.file, ast_context.allocator)
			range := common.get_token_range(v.node^, ast_context.file.src)

			if !include_declaration && matched.range == range && strings.equal_fold(node_uri.uri, matched.uri) {
				// This is the declaration and so we skip it
				continue
			}

			//We don't have to have the `.` with, otherwise it renames the dot.
			if _, ok := v.node.derived.(^ast.Implicit_Selector_Expr); ok {
				range.start.character += 1
			}

			location := common.Location {
				range = range,
				uri   = strings.clone(node_uri.uri, ast_context.allocator),
			}

			append(&locations, location)
		}
	}

	if .Local in symbol.flags || current_file_only {
		return locations[:], true
	}

	sources := workspace_odin_files(document.fullpath, files, ast_context.allocator)

	reset_ast_context(ast_context)


	arena: runtime.Arena
	_ = runtime.arena_init(&arena, mem.Megabyte * 40, context.allocator)
	defer runtime.arena_destroy(&arena)

	for source in sources {

		context.allocator = runtime.arena_allocator(&arena)
		defer runtime.arena_free_all(&arena)

		fullpath := source.fullpath
		when ODIN_OS == .Windows {
			path := common.get_case_sensitive_path(fullpath, context.temp_allocator)
			fullpath, _ = filepath.replace_separators(path, '/', context.allocator)
		}
		dir := filepath.dir(fullpath)
		base := filepath.base(dir)

		text := source.text

		if text == "" {
			data, err := os.read_entire_file(fullpath, context.allocator)

			if err != nil {
				log.errorf("failed to read entire file for indexing %v: %v", fullpath, err)
				continue
			}

			text = string(data)
		}

		if target_name != "" && !strings.contains(text, target_name) {
			continue
		}
		// rols: skip a file without a procedure group
		if require_proc_group && !mentions_proc_group(text, target_name) {
			continue
		}

		p := parser.Parser {
			flags = {.Optional_Semicolons},
		}
		if !is_ols_builtin_file(fullpath) {
			p.err = log_error_handler
			p.warn = log_warning_handler
		}

		pkg := new(ast.Package)
		pkg.kind = .Normal
		pkg.fullpath = fullpath
		pkg.name = base

		if base == "runtime" {
			pkg.kind = .Runtime
		}

		file := ast.File {
			fullpath = fullpath,
			src      = text,
			pkg      = pkg,
		}

		ok := parse_file(&p, &file)

		if !ok {
			if !is_ols_builtin_file(fullpath) {
				log.errorf("error in parse file for indexing %v", fullpath)
			}
			continue
		}

		uri := common.create_uri(fullpath, context.allocator)

		document := Document {
			ast = file,
		}

		document.uri = uri
		document.text = transmute([]u8)file.src
		document.used_text = len(file.src)

		document_setup(&document)

		parse_imports(&document, &common.config)

		in_pkg := false

		for pkg in document.imports {
			if pkg.name == symbol.pkg {
				in_pkg = true
				continue
			}
		}

		if in_pkg || symbol.pkg == document.package_name {
			symbols_and_nodes := resolve_entire_file_for_references(&document, context.allocator, resolve_flag, target_name)
			for k, v in symbols_and_nodes {
				// rols: match a variant too, and skip the declaration of the one matched
				if matched, is_match := reference_target(v.symbol^, symbol, variants); is_match {
					node_uri := common.create_uri(v.node.pos.file, ast_context.allocator)
					range := common.get_token_range(v.node^, string(document.text))

					if !include_declaration &&
					   matched.range == range &&
					   strings.equal_fold(node_uri.uri, matched.uri) {
						// This is the declaration and so we skip it
						continue
					}
					//We don't have to have the `.` with, otherwise it renames the dot.
					if _, ok := v.node.derived.(^ast.Implicit_Selector_Expr); ok {
						range.start.character += 1
					}
					location := common.Location {
						range = range,
						uri   = strings.clone(node_uri.uri, ast_context.allocator),
					}
					append(&locations, location)
				}
			}
		}
	}

	// rols: the declared names of the variants, once each
	if include_declaration do add_variant_declarations(&locations, variants)

	return locations[:], true
}

// rols: shared file list, also used by the code lens
// Every .odin file in the workspace folders except exclude. files, when given, replaces the walk,
// which is compiled out under ODIN_TEST; their texts stand in for the disk.
workspace_odin_files :: proc(
	exclude: string,
	files: []Package_File,
	allocator := context.temp_allocator,
) -> []Package_File {
	sources := make([dynamic]Package_File, 0, allocator)

	if len(files) > 0 {
		for file in files {
			if file.fullpath != exclude {
				append(&sources, file)
			}
		}
		return sources[:]
	}

	fullpaths := make([dynamic]string, 0, allocator)

	when !ODIN_TEST {
		for workspace in common.config.workspace_folders {
			uri, _ := common.parse_uri(workspace.uri, context.temp_allocator)
			filter := common.workspace_filter_make(uri.path, &common.config, context.temp_allocator)
			common.search_for_odin_files(uri.path, exclude, dir_blacklist, &fullpaths, &filter)
		}
	}

	slice.sort(fullpaths[:])
	for fullpath in slice.unique(fullpaths[:]) {
		append(&sources, Package_File{fullpath = fullpath})
	}
	return sources[:]
}

get_references :: proc(
	document: ^Document,
	position: common.Position,
	current_file_only := false,
	include_declaration := true,
) -> (
	[]common.Location,
	bool,
) {
	if common.config.enable_compiler_semantics {
		if locations, ok := semantics_references(document, position, current_file_only, include_declaration); ok {
			return locations, true
		}
	}

	// rols: a call of a procedure group answers with the uses of the overload it picks
	if !current_file_only {
		if locations, handled := overload_references(document, position, include_declaration); handled {
			return locations, true
		}
	}

	ast_context := make_ast_context(
		document.ast,
		document.imports,
		document.package_name,
		document.uri.uri,
		document.fullpath,
		context.temp_allocator,
	)

	position_context, ok := get_document_position_context(document, position, .Hover)
	if !ok {
		log.warn("Failed to get position context")
		return {}, false
	}

	ast_context.position_hint = position_context.hint
	ast_context.current_package = ast_context.document_package

	get_globals(document.ast, &ast_context)
	get_locals(&ast_context, &position_context)

	locations, ok2 := resolve_references(
		document,
		&ast_context,
		&position_context,
		current_file_only,
		include_declaration = include_declaration,
	)

	temp_locations := make([dynamic]common.Location, 0, context.temp_allocator)

	for location in locations {
		temp_location := common.Location {
			range = location.range,
			uri   = strings.clone(location.uri, context.temp_allocator),
		}
		append(&temp_locations, temp_location)
	}

	return temp_locations[:], ok2
}
