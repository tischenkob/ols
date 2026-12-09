#+private file
package cli

import "core:fmt"
import "core:slice"
import "core:strings"

import "src:common"
import "src:server"

// The rule id of a compiler diagnostic, which has no registry code.
COMPILER_RULE :: "odin-check"

Sarif_Text :: struct {
	text: string,
}

Sarif_Rule :: struct {
	id:                   string,
	shortDescription:     Sarif_Text,
	fullDescription:      Sarif_Text,
	help:                 Sarif_Text,
	defaultConfiguration: struct {
		level: string,
	},
	properties:           struct {
		family: string,
	},
}

Sarif_Region :: struct {
	startLine, startColumn, endLine, endColumn: int,
}

Sarif_Location :: struct {
	physicalLocation: struct {
		// The marshaller skips a nil Maybe, so a file outside the root keeps an absolute uri without a base.
		artifactLocation: struct {
			uri:       string,
			uriBaseId: Maybe(string),
		},
		region:           Sarif_Region,
	},
}

Sarif_Result :: struct {
	ruleId:    string,
	level:     string,
	message:   Sarif_Text,
	locations: []Sarif_Location,
}

Sarif_Log :: struct {
	schema:  string `json:"$schema"`,
	version: string,
	runs:    []struct {
		tool:               struct {
			driver: struct {
				name, version, informationUri: string,
				rules:                         []Sarif_Rule,
			},
		},
		originalUriBaseIds: struct {
			SRCROOT: struct {
				uri: string,
			},
		},
		results:            []Sarif_Result,
	},
}

// Prints the entries as one SARIF 2.1.0 log. Columns are byte columns, as in the text output.
@(private = "package")
print_sarif :: proc(entries: []Entry, root, version: string) {
	rules := make([dynamic]Sarif_Rule, context.temp_allocator)
	for rule in server.lint_rules {
		append(&rules, sarif_rule(rule.code, rule.family, rule.summary, rule.example, rule.severity))
	}
	compiler_summary :: "An error or vet warning of odin check."
	append(&rules, sarif_rule(COMPILER_RULE, "compiler", compiler_summary, compiler_summary, .Error))

	results := make([]Sarif_Result, len(entries), context.temp_allocator)
	for entry, i in entries {
		file, region := entry_region(entry)
		location: Sarif_Location
		artifact := &location.physicalLocation.artifactLocation
		if rel, inside := relative_inside(root, file); inside {
			artifact.uri = common.encode_percent(slash_path(rel), context.temp_allocator)
			artifact.uriBaseId = "SRCROOT"
		} else {
			artifact.uri = common.create_uri(file, context.temp_allocator).uri
		}
		location.physicalLocation.region = region
		results[i] = Sarif_Result {
			ruleId    = rule_id(entry.diagnostic.code),
			level     = sarif_level(entry.diagnostic.severity),
			message   = {entry.diagnostic.message},
			locations = slice.clone([]Sarif_Location{location}, context.temp_allocator),
		}
	}

	sarif := Sarif_Log {
		schema  = "https://json.schemastore.org/sarif-2.1.0.json",
		version = "2.1.0",
	}
	sarif.runs = make(type_of(sarif.runs), 1, context.temp_allocator)
	run := &sarif.runs[0]
	run.tool.driver.name = "odinlint"
	run.tool.driver.version = version
	run.tool.driver.informationUri = "https://github.com/DanielGavin/ols"
	run.tool.driver.rules = rules[:]
	root_uri := common.create_uri(root, context.temp_allocator).uri
	run.originalUriBaseIds.SRCROOT.uri =
		root_uri if strings.has_suffix(root_uri, "/") else strings.concatenate({root_uri, "/"}, context.temp_allocator)
	run.results = results
	print(sarif)
}

// Prints one GitHub Actions workflow command per entry, which the runner shows as an annotation.
@(private = "package")
print_github :: proc(entries: []Entry, root: string) {
	for entry in entries {
		file, region := entry_region(entry)
		rel, inside := relative_inside(root, file)
		if !inside do rel = file
		command: string
		switch entry.diagnostic.severity {
		case .Error:
			command = "error"
		case .Warning:
			command = "warning"
		case .Information, .Hint:
			command = "notice"
		}
		fmt.printfln(
			"::%s file=%s,line=%d,col=%d,endLine=%d,endColumn=%d,title=%s::%s",
			command,
			github_escape(slash_path(rel), property = true),
			region.startLine,
			region.startColumn,
			region.endLine,
			region.endColumn,
			github_escape(rule_id(entry.diagnostic.code), property = true),
			github_escape(entry.diagnostic.message, property = false),
		)
	}
}

sarif_rule :: proc(id, family, summary, example: string, severity: server.DiagnosticSeverity) -> Sarif_Rule {
	rule := Sarif_Rule {
		id               = id,
		shortDescription = {summary},
		fullDescription  = {summary},
		help             = {example},
	}
	rule.defaultConfiguration.level = sarif_level(severity)
	rule.properties.family = family
	return rule
}

sarif_level :: proc(severity: server.DiagnosticSeverity) -> string {
	#partial switch severity {
	case .Error:
		return "error"
	case .Warning:
		return "warning"
	}
	return "note"
}

rule_id :: proc(code: string) -> string {
	_, registered := server.lint_rule(code)
	return code if registered else COMPILER_RULE
}

// The entry's file and its 1-based range in byte columns.
entry_region :: proc(entry: Entry) -> (string, Sarif_Region) {
	file := common.uri_to_path(entry.uri, context.temp_allocator)
	region: Sarif_Region
	region.startLine, region.startColumn = line_col(file, entry.diagnostic.range.start)
	region.endLine, region.endColumn = line_col(file, entry.diagnostic.range.end)
	return file, region
}

slash_path :: proc(p: string) -> string {
	result, _ := strings.replace_all(p, "\\", "/", context.temp_allocator)
	return result
}

// Escapes a workflow command value: data escapes `%`, CR and LF, and a property also escapes `:` and `,`.
github_escape :: proc(value: string, property: bool) -> string {
	b := strings.builder_make(context.temp_allocator)
	for i in 0 ..< len(value) {
		c := value[i]
		switch {
		case c == '%':
			strings.write_string(&b, "%25")
		case c == '\r':
			strings.write_string(&b, "%0D")
		case c == '\n':
			strings.write_string(&b, "%0A")
		case property && c == ':':
			strings.write_string(&b, "%3A")
		case property && c == ',':
			strings.write_string(&b, "%2C")
		case:
			strings.write_byte(&b, c)
		}
	}
	return strings.to_string(b)
}
