package server

import "core:encoding/json"

import "src:common"

/*
	General types
*/

//TODO(Daniel, move some of the more specific structs to their appropriate place)

RequestId :: union {
	string,
	i64,
}

ResponseParams :: union {
	ResponseInitializeParams,
	rawptr,
	common.Location,
	[]common.Location,
	CompletionList,
	SignatureHelp,
	[]DocumentSymbol,
	SemanticTokensResponseParams,
	Hover,
	[]TextEdit,
	[]InlayHint,
	[]DocumentLink,
	[]WorkspaceSymbol,
	WorkspaceEdit,
	common.Range,
	[]CodeAction,
	[]DocumentHighlight,
	// rols: responses for the fork requests
	[]FoldingRange,
	[]CallHierarchyItem,
	[]CallHierarchyIncomingCall,
	[]CallHierarchyOutgoingCall,
	[]CodeLens,
	json.Value,
}

// rols: server-initiated request payloads
RequestParams :: union {
	RegistrationParams,
	ApplyWorkspaceEditParams,
}

RequestMessage :: struct {
	jsonrpc: string,
	method:  string,
	id:      RequestId,
	// rols: named union so workspace/applyEdit can be sent
	params:  RequestParams,
}

ResponseMessage :: struct {
	jsonrpc: string,
	id:      RequestId,
	result:  ResponseParams,
}

ResponseMessageError :: struct {
	jsonrpc: string,
	id:      RequestId,
	error:   ResponseError,
}

ResponseError :: struct {
	code:    common.Error,
	message: string,
}

NotificationLoggingParams :: struct {
	type:    DiagnosticSeverity,
	message: string,
}

NotificationPublishDiagnosticsParams :: struct {
	uri:         string,
	diagnostics: []Diagnostic,
}

NotificationParams :: union {
	NotificationLoggingParams,
	NotificationPublishDiagnosticsParams,
}

Notification :: struct {
	jsonrpc: string,
	method:  string,
	params:  NotificationParams,
}

ResponseInitializeParams :: struct {
	capabilities: ServerCapabilities,
}

RequestInitializeParams :: struct {
	trace:                 string,
	workspaceFolders:      [dynamic]common.WorkspaceFolder,
	capabilities:          ClientCapabilities,
	rootUri:               string,
	initializationOptions: OlsConfig,
	clientInfo:            ClientInfo,
}

FileChangeType :: enum {
	Created = 1,
	Changed = 2,
	Deleted = 3,
}

FileEvent :: struct {
	uri:  string,
	type: int,
}

DidChangeWatchedFilesParams :: struct {
	changes: [dynamic]FileEvent,
}

Registration :: struct {
	id:              string,
	method:          string,
	registerOptions: union {
		DidChangeWatchedFilesRegistrationOptions,
	},
}

RegistrationParams :: struct {
	registrations: []Registration,
}

ClientInfo :: struct {
	name: string,
}

MarkupContent :: struct {
	kind:  string,
	value: string,
}

ServerCapabilities :: struct {
	textDocumentSync:                TextDocumentSyncOptions,
	definitionProvider:              bool,
	typeDefinitionProvider:          bool,
	completionProvider:              CompletionOptions,
	signatureHelpProvider:           SignatureHelpOptions,
	semanticTokensProvider:          SemanticTokensOptions,
	documentSymbolProvider:          bool,
	hoverProvider:                   bool,
	documentFormattingProvider:      bool,
	// rols: range formatting
	documentRangeFormattingProvider: bool,
	inlayHintProvider:               bool,
	renameProvider:                  RenameOptions,
	referencesProvider:              bool,
	documentHighlightProvider:       bool,
	workspaceSymbolProvider:         bool,
	documentLinkProvider:            DocumentLinkOptions,
	codeActionProvider:              CodeActionOptions,
	// rols: capabilities for the fork requests
	foldingRangeProvider:            bool,
	implementationProvider:          bool,
	callHierarchyProvider:           bool,
	codeLensProvider:                Maybe(CodeLensOptions),
	selectionRangeProvider:          bool,
}

DidChangeWatchedFilesRegistrationOptions :: struct {
	watchers: []FileSystemWatcher,
}

RenameOptions :: struct {
	prepareProvider: bool,
}

CompletionOptions :: struct {
	resolveProvider:   bool,
	triggerCharacters: []string,
	completionItem:    struct {
		labelDetailsSupport: bool,
	},
}

CompletionContext :: struct {
	triggerCharacter: string,
}

SaveOptions :: struct {
	includeText: bool,
}

HoverClientCapabilities :: struct {
	dynamicRegistration: bool,
	contentFormat:       [dynamic]string,
}

DocumentSymbolClientCapabilities :: struct {
	symbolKind:                        struct {
		valueSet: [dynamic]SymbolKind,
	},
	hierarchicalDocumentSymbolSupport: bool,
}

TextDocumentClientCapabilities :: struct {
	completion:     CompletionClientCapabilities,
	hover:          HoverClientCapabilities,
	signatureHelp:  SignatureHelpClientCapabilities,
	documentSymbol: DocumentSymbolClientCapabilities,
	codeAction:     CodeActionClientCapabilities,
	semanticTokens: SemanticTokensClientCapabilities,
}

StaleRequestSupport :: struct {
	cancel: bool,
}

GeneralClientCapabilities :: struct {
	staleRequestSupport: StaleRequestSupport,
}

CompletionItemCapabilities :: struct {
	snippetSupport:       bool,
	labelDetailsSupport:  bool,
	insertReplaceSupport: bool,
}

CompletionClientCapabilities :: struct {
	documentationFormat: [dynamic]string,
	completionItem:      CompletionItemCapabilities,
}

ParameterInformationCapabilities :: struct {
	labelOffsetSupport: bool,
}

ClientCapabilities :: struct {
	textDocument: TextDocumentClientCapabilities,
	general:      GeneralClientCapabilities,
	workspace:    WorkspaceCapabilities,
}

WorkspaceCapabilities :: struct {
	// rols: the server asks the client to apply edits
	applyEdit:             bool,
	workspaceEdit:         WorkspaceEditClientCapabilities,
	didChangeWatchedFiles: DidChangeWatchedFilesClientCapabilities,
}

DidChangeWatchedFilesClientCapabilities :: struct {
	dynamicRegistration: bool,
}

// rols: tells us whether the client can create files
WorkspaceEditClientCapabilities :: struct {
	documentChanges:    bool,
	resourceOperations: [dynamic]string,
}

RangeOptional :: union {
	common.Range,
}

TextDocumentContentChangeEvent :: struct {
	range: RangeOptional,
	text:  string,
}

Version :: union {
	int,
	json.Null,
}

VersionedTextDocumentIdentifier :: struct {
	uri:     string,
	version: int,
}

TextDocumentIdentifier :: struct {
	uri: string,
}

TextDocumentItem :: struct {
	uri:     string,
	text:    string,
	version: int,
}

TextEdit :: struct {
	range:   common.Range,
	newText: string,
}

InsertReplaceEdit :: struct {
	insert:  common.Range,
	newText: string,
	replace: common.Range,
}

CompletionTextEdit :: union {
	TextEdit,
	InsertReplaceEdit,
}

DiagnosticSeverity :: enum {
	Error       = 1,
	Warning     = 2,
	Information = 3,
	Hint        = 4,
}

DiagnosticTag :: enum int {
	Unnecessary = 1,
	Deprecated  = 2,
}

Diagnostic :: struct {
	range:    common.Range,
	severity: DiagnosticSeverity,
	code:     string,
	message:  string,
	tags:     []DiagnosticTag,
}

DidOpenTextDocumentParams :: struct {
	textDocument: TextDocumentItem,
}

DocumentSymbolParams :: struct {
	textDocument: TextDocumentIdentifier,
}

DidChangeTextDocumentParams :: struct {
	textDocument:   VersionedTextDocumentIdentifier,
	contentChanges: [dynamic]TextDocumentContentChangeEvent,
}

DidCloseTextDocumentParams :: struct {
	textDocument: TextDocumentIdentifier,
}

DidSaveTextDocumentParams :: struct {
	textDocument: TextDocumentIdentifier,
	text:         string,
}

TextDocumentPositionParams :: struct {
	textDocument: TextDocumentIdentifier,
	position:     common.Position,
}

SignatureHelpParams :: struct {
	textDocument: TextDocumentIdentifier,
	position:     common.Position,
}

CompletionParams :: struct {
	textDocument: TextDocumentIdentifier,
	position:     common.Position,
	context_:     CompletionContext,
}

CompletionItemKind :: enum {
	Text          = 1,
	Method        = 2,
	Function      = 3,
	Constructor   = 4,
	Field         = 5,
	Variable      = 6,
	Class         = 7,
	Interface     = 8,
	Module        = 9,
	Property      = 10,
	Unit          = 11,
	Value         = 12,
	Enum          = 13,
	Keyword       = 14,
	Snippet       = 15,
	Color         = 16,
	File          = 17,
	Reference     = 18,
	Folder        = 19,
	EnumMember    = 20,
	Constant      = 21,
	Struct        = 22,
	Event         = 23,
	Operator      = 24,
	TypeParameter = 25,
}

InsertTextFormat :: enum {
	PlainText = 1,
	Snippet   = 2,
}

InsertTextMode :: enum {
	asIs              = 1,
	adjustIndentation = 2,
}

CompletionDocumention :: union {
	MarkupContent,
	string,
}

CompletionItem :: struct {
	label:               string,
	kind:                CompletionItemKind,
	detail:              string,
	documentation:       CompletionDocumention,
	insertTextFormat:    Maybe(InsertTextFormat),
	insertText:          Maybe(string),
	InsertTextMode:      Maybe(InsertTextMode),
	textEdit:            CompletionTextEdit,
	additionalTextEdits: Maybe([]TextEdit),
	tags:                []CompletionItemTag,
	deprecated:          bool,
	command:             Maybe(Command),
	labelDetails:        Maybe(CompletionItemLabelDetails),
	sortText:            Maybe(string),
}

CompletionItemLabelDetails :: struct {
	detail:      string,
	description: string,
}

CompletionItemTag :: enum {
	Deprecated = 1,
}

CompletionList :: struct {
	isIncomplete: bool,
	items:        []CompletionItem,
}

TextDocumentSyncOptions :: struct {
	openClose: bool,
	change:    int,
	save:      SaveOptions,
}

FileSystemWatcher :: struct {
	globPattern: string,
}

OlsConfig :: struct {
	collections:                             [dynamic]OlsConfigCollection,
	thread_pool_count:                       Maybe(int),
	enable_format:                           Maybe(bool),
	enable_completions:                      Maybe(bool),
	// rols: range formatting flag
	enable_range_format:                     Maybe(bool),
	enable_hover:                            Maybe(bool),
	enable_hover_layout:                     Maybe(bool),
	enable_document_symbols:                 Maybe(bool),
	enable_fake_methods:                     Maybe(bool),
	enable_overload_resolution:              Maybe(bool),
	enable_references:                       Maybe(bool),
	enable_document_highlights:              Maybe(bool),
	enable_document_links:                   Maybe(bool),
	enable_comp_lit_signature_help:          Maybe(bool),
	enable_comp_lit_signature_help_use_docs: Maybe(bool),
	enable_completion_matching:              Maybe(bool),
	enable_inlay_hints_params:               Maybe(bool),
	enable_inlay_hints_default_params:       Maybe(bool),
	enable_inlay_hints_implicit_return:      Maybe(bool),
	enable_inlay_hints_optional_result:      Maybe(bool),
	// rols: extra inlay hint kinds
	enable_inlay_hints_variable_types:       Maybe(bool),
	enable_inlay_hints_comp_lit_fields:      Maybe(bool),
	enable_inlay_hints_range_types:          Maybe(bool),
	enable_inlay_hints_constant_values:      Maybe(bool),
	enable_semantic_tokens:                  Maybe(bool),
	enable_unused_imports_reporting:         Maybe(bool),
	enable_unused_imports_on_change:         Maybe(bool),
	enable_procedure_context:                Maybe(bool),
	enable_snippets:                         Maybe(bool),
	enable_procedure_snippet:                Maybe(bool),
	enable_checker_only_saved:               Maybe(bool),
	enable_checker_workspace_diagnostics:    Maybe(bool),
	enable_checker_on_change:                Maybe(bool),
	checker_on_change_delay:                 Maybe(int),
	enable_compiler_semantics:               Maybe(bool),
	enable_fade_untaken_when_branches:       Maybe(bool),
	enable_auto_import:                      Maybe(bool),
	enable_auto_import_skip_hidden_paths:    Maybe(bool),
	enable_add_import_to_bottom:             Maybe(bool),
	enable_code_action_invert_if:            Maybe(bool),
	// rols: fork code action, lint, lens and checker flags
	enable_code_action_extract_variable:     Maybe(bool),
	enable_code_action_inline_variable:      Maybe(bool),
	enable_code_action_extract_procedure:    Maybe(bool),
	enable_code_action_split_merge_if:       Maybe(bool),
	enable_code_action_rewrite_expression:   Maybe(bool),
	enable_code_action_add_explicit_type:    Maybe(bool),
	enable_code_action_ternary:              Maybe(bool),
	enable_code_action_unwrap:               Maybe(bool),
	enable_code_action_do_block:             Maybe(bool),
	enable_code_action_fill_struct:          Maybe(bool),
	enable_code_action_if_to_switch:         Maybe(bool),
	enable_code_action_result_handling:      Maybe(bool),
	enable_code_action_generate_proc:        Maybe(bool),
	enable_code_action_named_results:        Maybe(bool),
	enable_code_action_add_ok_result:        Maybe(bool),
	enable_code_action_result_union:         Maybe(bool),
	enable_code_action_defer_delete:         Maybe(bool),
	enable_code_action_extract_constant:     Maybe(bool),
	enable_code_action_inline_proc:          Maybe(bool),
	enable_code_action_introduce_param:      Maybe(bool),
	enable_code_action_remove_param:         Maybe(bool),
	enable_code_action_move_decl:            Maybe(bool),
	enable_code_action_generate_test:        Maybe(bool),
	enable_code_action_expand:               Maybe(bool),
	enable_code_action_checker_fix:          Maybe(bool),
	enable_code_action_lift_using:           Maybe(bool),
	enable_code_action_attr:                 Maybe(bool),
	enable_code_action_swap_param:           Maybe(bool),
	enable_code_action_init_move:            Maybe(bool),
	enable_code_action_split_decl:           Maybe(bool),
	enable_code_action_const_var:            Maybe(bool),
	enable_code_action_range_loop:           Maybe(bool),
	enable_code_action_surround:             Maybe(bool),
	enable_code_action_expand_using:         Maybe(bool),
	enable_code_action_named_form:           Maybe(bool),
	enable_code_action_qualify:              Maybe(bool),
	enable_code_action_type_switch:          Maybe(bool),
	enable_code_action_cast:                 Maybe(bool),
	enable_code_action_bit_set:              Maybe(bool),
	enable_code_action_evaluate:             Maybe(bool),
	enable_code_action_create_member:        Maybe(bool),
	enable_code_action_create_decl:          Maybe(bool),
	enable_code_action_generate_lifetime:    Maybe(bool),
	enable_code_action_generate_enum:        Maybe(bool),
	enable_code_action_add_allocator:        Maybe(bool),
	enable_code_action_param_pointer:        Maybe(bool),
	enable_code_action_param_object:         Maybe(bool),
	enable_code_action_proc_group:           Maybe(bool),
	enable_code_action_extract_type:         Maybe(bool),
	enable_code_action_reorder_fields:       Maybe(bool),
	enable_code_action_proc_tags:            Maybe(bool),
	enable_code_action_merge_cases:          Maybe(bool),
	enable_code_action_loop_label:           Maybe(bool),
	enable_code_action_literal:              Maybe(bool),
	enable_code_action_comment:              Maybe(bool),
	enable_organize_imports_on_save:         Maybe(bool),
	enable_lint_self_assignment:             Maybe(bool),
	enable_lint_identical_branches:          Maybe(bool),
	enable_lint_unreachable_code:            Maybe(bool),
	enable_lint_simplify:                    Maybe(bool),
	enable_lint_float_equality:              Maybe(bool),
	enable_lint_printf:                      Maybe(bool),
	enable_lint_ignored_result:              Maybe(bool),
	enable_lint_unused_parameter:            Maybe(bool),
	enable_lint_unused_variable:             Maybe(bool),
	enable_lint_naming:                      Maybe(bool),
	enable_lint_bool_logic:                  Maybe(bool),
	enable_lint_no_op:                       Maybe(bool),
	enable_lint_loops:                       Maybe(bool),
	enable_lint_dead_store:                  Maybe(bool),
	enable_lint_allocator:                   Maybe(bool),
	enable_lint_sync:                        Maybe(bool),
	enable_lint_deprecated:                  Maybe(bool),
	enable_lint_core_misuse:                 Maybe(bool),
	enable_lint_integer_range:               Maybe(bool),
	enable_lint_recursion:                   Maybe(bool),
	enable_lint_test_attribute:              Maybe(bool),
	enable_lint_unused_declaration:          Maybe(bool),
	enable_lint_imports:                     Maybe(bool),
	enable_lint_invisible_characters:        Maybe(bool),
	enable_lint_triple_quote:                Maybe(bool),
	enable_lint_result_order:                Maybe(bool),
	enable_lint_switch:                      Maybe(bool),
	enable_lint_duplicate_values:            Maybe(bool),
	enable_lint_suppression:                 Maybe(bool),
	enable_lint_redundant_type_assertion:    Maybe(bool),
	enable_lint_call_arity:                  Maybe(bool),
	enable_lint_struct_literal:              Maybe(bool),
	enable_lint_pure_call:                   Maybe(bool),
	enable_lint_use_stdlib:                  Maybe(bool),
	enable_code_lens_references:             Maybe(bool),
	enable_selection_range:                  Maybe(bool),
	enable_checker_vet_shadowing:            Maybe(bool),
	enable_checker_vet_unused_variables:     Maybe(bool),
	enable_checker_vet_cast:                 Maybe(bool),
	enable_checker_vet_style:                Maybe(bool),
	enable_checker_vet_semicolon:            Maybe(bool),
	enable_checker_vet_tabs:                 Maybe(bool),
	enable_checker_strict_style:             Maybe(bool),
	enable_workspace_gitignore:              Maybe(bool),
	enable_excluded_file_targets:            Maybe(bool),
	enable_postfix_completions:              Maybe(bool),
	workspace_exclude:                       []string,
	workspace_include:                       []string,
	modernize_recipes:                       []common.Modernize_Recipe,
	struct_fields_underscore_visibility:     string,
	enable_parser_errors:                    Maybe(bool),
	disable_parser_errors:                   Maybe(bool),
	enable_diagnostics:                      Maybe(bool),
	verbose:                                 Maybe(bool),
	file_log:                                Maybe(bool),
	odin_command:                            string,
	odin_root_override:                      string,
	checker_args:                            string,
	checker_targets:                         []string,
	// rols: extra checker args, one more compile gate check each
	checker_variants:                        []string,
	checker_skip_packages:                   []string,
	completion_exclude_attributes:           []string,
	profiles:                                [dynamic]common.ConfigProfile,
	profile:                                 string,
}

OlsConfigCollection :: struct {
	name: string,
	path: string,
}

SymbolKind :: enum {
	File          = 1,
	Module        = 2,
	Namespace     = 3,
	Package       = 4,
	Class         = 5,
	Method        = 6,
	Property      = 7,
	Field         = 8,
	Constructor   = 9,
	Enum          = 10,
	Interface     = 11,
	Function      = 12,
	Variable      = 13,
	Constant      = 14,
	String        = 15,
	Number        = 16,
	Boolean       = 17,
	Array         = 18,
	Object        = 19,
	Key           = 20,
	Null          = 21,
	EnumMember    = 22,
	Struct        = 23,
	Event         = 24,
	Operator      = 25,
	TypeParameter = 26,
}

DocumentSymbol :: struct {
	name:           string,
	kind:           SymbolKind,
	range:          common.Range,
	selectionRange: common.Range,
	children:       []DocumentSymbol,
}

// rols: payloads for the fork requests
CallHierarchyItem :: struct {
	name:           string,
	kind:           SymbolKind,
	detail:         string,
	uri:            string,
	range:          common.Range,
	selectionRange: common.Range,
}

CallHierarchyIncomingCall :: struct {
	from:       CallHierarchyItem,
	fromRanges: []common.Range,
}

CallHierarchyOutgoingCall :: struct {
	to:         CallHierarchyItem,
	fromRanges: []common.Range,
}

CallHierarchyPrepareParams :: struct {
	textDocument: TextDocumentIdentifier,
	position:     common.Position,
}

CallHierarchyCallsParams :: struct {
	item: CallHierarchyItem,
}

FoldingRangeParams :: struct {
	textDocument: TextDocumentIdentifier,
}

SelectionRangeParams :: struct {
	textDocument: TextDocumentIdentifier,
	positions:    []common.Position,
}

FoldingRange :: struct {
	startLine: int,
	endLine:   int,
	kind:      string,
}

HoverParams :: struct {
	textDocument: TextDocumentIdentifier,
	position:     common.Position,
}


InlayParams :: struct {
	textDocument: TextDocumentIdentifier,
	range:        common.Range,
}

Hover :: struct {
	contents: MarkupContent,
	range:    common.Range,
}

Command :: struct {
	title:     string,
	command:   string,
	arguments: []string,
}

InlayHintKind :: enum {
	Type      = 1,
	Parameter = 2,
}

InlayHint :: struct {
	position: common.Position,
	kind:     InlayHintKind,
	label:    string,
}

DocumentLinkClientCapabilities :: struct {
	tooltipSupport: bool,
}

DocumentLinkParams :: struct {
	textDocument: TextDocumentIdentifier,
}

DocumentLink :: struct {
	range:   common.Range,
	target:  string,
	tooltip: string,
}

DocumentLinkOptions :: struct {
	resolveProvider: bool,
}

PrepareSupportDefaultBehavior :: enum {
	Identifier = 1,
}

RenameClientCapabilities :: struct {
	prepareSupport:                bool,
	prepareSupportDefaultBehavior: PrepareSupportDefaultBehavior,
	honorsChangeAnnotations:       bool,
}

RenameParams :: struct {
	newName:      string,
	textDocument: TextDocumentIdentifier,
	position:     common.Position,
}

PrepareRenameParams :: struct {
	textDocument: TextDocumentIdentifier,
	position:     common.Position,
}

ReferenceContext :: struct {
	includeDeclaration: bool,
}

ReferenceParams :: struct {
	textDocument: TextDocumentIdentifier,
	position:     common.Position,
	ctx:          ReferenceContext `json:"context"`,
}

HighlightParams :: struct {
	textDocument: TextDocumentIdentifier,
	position:     common.Position,
}

OptionalVersionedTextDocumentIdentifier :: struct {
	uri:     string,
	version: Maybe(int),
}

TextDocumentEdit :: struct {
	textDocument: OptionalVersionedTextDocumentIdentifier,
	edits:        []TextEdit,
}

// rols: workspace edits that also create or rename files
CreateFile :: struct {
	kind:    string,
	uri:     string,
	options: CreateFileOptions,
}

CreateFileOptions :: struct {
	ignoreIfExists: bool,
}

// kind is "rename". A directory renames with everything in it.
RenameFile :: struct {
	kind:   string,
	oldUri: string,
	newUri: string,
}

DocumentChange :: union {
	CreateFile,
	TextDocumentEdit,
	RenameFile,
}

// Clients apply documentChanges instead of changes when both are present, and a nil union is not
// marshalled, so an edit that creates a file puts every edit in documentChanges.
WorkspaceEdit :: struct {
	changes:         map[string][]TextEdit,
	documentChanges: Maybe([]DocumentChange),
}

ApplyWorkspaceEditParams :: struct {
	label: string,
	edit:  WorkspaceEdit,
}

WorkspaceSymbolParams :: struct {
	query: string,
}

WorkspaceSymbol :: struct {
	name:     string,
	kind:     SymbolKind,
	location: common.Location,
}

DidChangeConfigurationParams :: struct {
	settings: OlsConfig,
}

DocumentHighlight :: struct {
	range: common.Range,
	kind:  DocumentHighlightKind,
}

DocumentHighlightKind :: enum {
	Text  = 1,
	Read  = 2,
	Write = 3,
}
