package cli

import "core:fmt"
import "core:log"
import "core:os"
import path "core:path/slashpath"
import "core:strings"

import "src:common"
import "src:server"

ODINLINT_USAGE :: `usage: odinlint <command> [options]
  check [DIR...]       odin check errors plus lints. Without DIR: the cwd package, else the packages below
                       the root that an ols.json defines
  lint  FILE|DIR...    lints only, works on code that does not compile; a DIR with every package below it
  fix   [PATH...] [--rule ID,...] [--diff] [--dry-run] [--list] [--no-check]
                       applies the modernize rules, or the rules and families --rule names, after odin check
                       on each touched package; --diff prints a unified diff instead, --dry-run prints
                       FILE:LINE:COL: [rule] title, --list prints the rules. PATH defaults to the workspace
  version              prints the version
  --list-rules         code, family, default severity, fixable and summary of every lint
  --explain CODE       description, example and config key of one lint
Options of check and lint:
  --root DIR           the workspace root; defaults to the nearest directory with an ols.json above the first
                       path, else the cwd
  --select X,...       report only the named findings
  --ignore X,...       drop the named findings
  --error X,...        raise the named findings to error severity
  --format FORMAT      text prints FILE:LINE:COL: severity: message [code]; json prints the LSP objects;
                       sarif prints a SARIF 2.1.0 log; github prints GitHub Actions annotations
  --exit-zero          exit 1 only on an error-severity finding
  --help, -h           print this text
X is a lint code, a family (the suffix of an enable_lint_* key in ols.json, such as naming) or all.
Compiler diagnostics of check have no lint code; --select and --ignore keep them.
ols.json configures odinlint as it configures the editor. // ols:ignore CODE silences a finding on its line,
or on the next line when the comment stands alone.
Exit codes of check and lint: 0 nothing reported, 1 a finding (with --exit-zero: an error-severity finding),
2 usage error, unknown rule, or the tool could not run. fix: 0 fixed or previewed, 1 refused, 2 usage,
3 nothing to change, 4 rolled back after odin check reported new errors.
`

// Runs the odinlint command line args, without the program name, and returns the exit code.
odinlint_main :: proc(args: []string, version: string) -> int {
	// As in run: the commands report what matters to them on stderr themselves.
	context.logger = log.nil_logger()

	root, explain, format := "", "", "text"
	select_names, ignore_names, error_names: []string
	exit_zero, list_rules := false, false
	fix_options := Modernize_Options {
		check = true,
	}
	diff, dry_run, fix_flag := false, false, false
	// collect_lint frees temp memory after each package, so what outlives it lives on the heap.
	rest := make([dynamic]string)

	for i := 0; i < len(args); i += 1 {
		arg := args[i]
		switch arg {
		case "--help", "-h":
			fmt.print(ODINLINT_USAGE)
			return 0
		case "--exit-zero":
			exit_zero = true
		case "--list-rules":
			list_rules = true
		case "--diff":
			diff, fix_flag = true, true
		case "--dry-run":
			dry_run, fix_flag = true, true
		case "--list":
			fix_options.list, fix_flag = true, true
		case "--no-check":
			fix_options.check, fix_flag = false, true
		case "--root", "--select", "--ignore", "--error", "--format", "--explain", "--rule":
			i += 1
			if i == len(args) {
				return odinlint_usage()
			}
			value := args[i]
			switch arg {
			case "--root":
				// A relative root would make the workspace folder a relative uri, as in run.
				root = absolute(value)
			case "--select":
				select_names = strings.split(value, ",")
			case "--ignore":
				ignore_names = strings.split(value, ",")
			case "--error":
				error_names = strings.split(value, ",")
			case "--format":
				format = value
			case "--explain":
				explain = value
			case "--rule":
				fix_options.rules, fix_flag = value, true
			}
		case:
			if strings.has_prefix(arg, "-") {
				return odinlint_usage()
			}
			append(&rest, arg)
		}
	}

	if format != "text" && format != "json" && format != "sarif" && format != "github" {
		return odinlint_usage()
	}
	// Only check and lint print sarif and github.
	ci_format := format == "sarif" || format == "github"
	json_output = format == "json"

	for names in ([][]string{select_names, ignore_names, error_names}) {
		for name in names {
			_, known := server.lint_rule(name)
			if !known && name != "all" && !server.lint_family_exists(name) {
				fmt.eprintfln("error: unknown rule %s", name)
				return 2
			}
		}
	}
	selection := select_names != nil || ignore_names != nil || error_names != nil || exit_zero

	if list_rules || explain != "" {
		if len(rest) > 0 || selection || fix_flag || ci_format || (list_rules && explain != "") {
			return odinlint_usage()
		}
		return list_lint_rules() if list_rules else explain_lint_rule(explain)
	}
	if len(rest) == 0 {
		return odinlint_usage()
	}

	command, paths := rest[0], rest[1:]
	switch command {
	case "version":
		if len(paths) > 0 || selection || fix_flag {
			return odinlint_usage()
		}
		fmt.println("odinlint version", version)
		return 0
	case "fix":
		if selection || ci_format || (diff && dry_run) {
			return odinlint_usage()
		}
		fix_options.diff = diff
		fix_options.apply = !diff && !dry_run
		fix_options.json = json_output
		return modernize(paths, root, fix_options)
	case "check", "lint":
		if fix_flag || (command == "lint" && len(paths) == 0) {
			return odinlint_usage()
		}
	case:
		return odinlint_usage()
	}

	targets: []string
	root_dir := root
	if len(paths) == 0 {
		// check without DIR: the cwd package, else the packages of the root.
		cwd := absolute(os.get_working_directory(context.temp_allocator) or_else ".")
		if root_dir == "" do root_dir = find_root(cwd)
		setup(root_dir)
		defined := root != "" || os.exists(path.join({root_dir, "ols.json"}, context.temp_allocator))
		found: bool
		targets, found = default_packages(cwd, defined)
		if !found {
			return 2
		}
	} else {
		targets = make([]string, len(paths), context.temp_allocator)
		for p, i in paths {
			targets[i] = absolute(p)
		}
		first := targets[0]
		if root_dir == "" {
			root_dir = find_root(first if os.is_directory(first) else path.dir(first, context.temp_allocator))
		}
		setup(root_dir)
	}
	// find_root may return temp memory, and the sarif and github output read the root after collect_lint.
	root_dir = strings.clone(root_dir)

	entries: []Entry
	ran: bool
	if command == "check" {
		entries, ran = collect_check(targets)
	} else {
		entries, ran = collect_lint(targets, root_dir)
	}
	if !ran {
		return 2
	}

	kept := make([dynamic]Entry, context.temp_allocator)
	for entry in entries {
		entry := entry
		// A code outside the registry is a compiler diagnostic, which the selection never drops.
		if rule, registered := server.lint_rule(entry.diagnostic.code); registered {
			if select_names != nil && !rule_matches_any(rule, select_names) do continue
			if rule_matches_any(rule, ignore_names) do continue
			if rule_matches_any(rule, error_names) do entry.diagnostic.severity = .Error
		}
		append(&kept, entry)
	}
	// lint returns its entries sorted within each target, in target order; check sorts them here.
	if command == "check" do sort_entries(kept[:])
	switch format {
	case "sarif":
		print_sarif(kept[:], root_dir, version)
	case "github":
		print_github(kept[:], root_dir)
	case:
		print_entries(kept[:], sorted = true)
	}

	if len(kept) == 0 {
		return 0
	}
	if !exit_zero {
		return 1
	}
	for entry in kept {
		if entry.diagnostic.severity == .Error {
			return 1
		}
	}
	return 0
}

@(private = "file")
odinlint_usage :: proc() -> int {
	fmt.eprint(ODINLINT_USAGE)
	return 2
}

@(private = "file")
rule_matches_any :: proc(rule: server.Lint_Rule, names: []string) -> bool {
	for name in names do if server.lint_rule_matches(rule, name) do return true
	return false
}

@(private = "file")
severity_name :: proc(severity: server.DiagnosticSeverity) -> string {
	return strings.to_lower(fmt.tprint(severity), context.temp_allocator)
}

// One aligned line per rule: code, family, severity, fixable and summary; the array with --format json.
@(private = "file")
list_lint_rules :: proc() -> int {
	if json_output {
		print(server.lint_rules[:])
		return 0
	}
	widths: [3]int
	for rule in server.lint_rules {
		widths[0] = max(widths[0], len(rule.code))
		widths[1] = max(widths[1], len(rule.family))
		widths[2] = max(widths[2], len(severity_name(rule.severity)))
	}
	for rule in server.lint_rules {
		columns := [3]string{rule.code, rule.family, severity_name(rule.severity)}
		for column, i in columns {
			fmt.print(column, strings.repeat(" ", widths[i] - len(column) + 2, context.temp_allocator), sep = "")
		}
		fmt.printfln("%-7s  %s", "fixable" if rule.fixable else "-", rule.summary)
	}
	return 0
}

@(private = "file")
explain_lint_rule :: proc(code: string) -> int {
	rule, known := server.lint_rule(code)
	if !known {
		fmt.eprintfln("error: unknown rule %s", code)
		return 2
	}
	if json_output {
		print(rule)
		return 0
	}
	fmt.println(rule.code)
	fmt.println(rule.summary)
	fmt.println()
	fmt.printfln("family:   %s", rule.family)
	fmt.printfln("config:   %s in ols.json", rule.config_key)
	fmt.printfln("severity: %s", severity_name(rule.severity))
	fmt.printfln("fixable:  %s", "yes, the editor offers a quick fix" if rule.fixable else "no")
	fmt.println()
	fmt.println("example:")
	for line in strings.split_lines(rule.example, context.temp_allocator) {
		fmt.printfln("\t%s", line)
	}
	fmt.println()
	fmt.printfln(
		"Silence one finding with `// ols:ignore %s reason` on its line, or alone on the line above.",
		rule.code,
	)
	return 0
}
