package tests

import "core:reflect"
import "core:strings"
import "core:testing"

import "src:common"
import "src:server"

@(test)
lint_rules_codes_unique :: proc(t: ^testing.T) {
	seen := make(map[string]struct{}, context.temp_allocator)
	for rule in server.lint_rules {
		testing.expectf(t, rule.code not_in seen, "duplicate lint code %q", rule.code)
		seen[rule.code] = {}
	}
}

@(test)
lint_rules_config_keys :: proc(t: ^testing.T) {
	for rule in server.lint_rules {
		field := reflect.struct_field_by_name(common.Config, rule.config_key)
		testing.expectf(
			t,
			field.type != nil && field.type.id == bool,
			"%q: config key %q is not a bool field of common.Config",
			rule.code,
			rule.config_key,
		)
		if rule.family == "unused_imports" {
			testing.expect_value(t, rule.config_key, "enable_unused_imports_reporting")
			continue
		}
		testing.expectf(
			t,
			strings.has_prefix(rule.config_key, "enable_lint_") &&
			strings.trim_prefix(rule.config_key, "enable_lint_") == rule.family,
			"%q: family %q does not match config key %q",
			rule.code,
			rule.family,
			rule.config_key,
		)
	}
}

@(test)
lint_rules_matches :: proc(t: ^testing.T) {
	rule, ok := server.lint_rule("range-map-lookup")
	testing.expect(t, ok)
	testing.expect_value(t, rule.family, "loops")
	testing.expect(t, server.lint_rule_matches(rule, "range-map-lookup"))
	testing.expect(t, server.lint_rule_matches(rule, "loops"))
	testing.expect(t, server.lint_rule_matches(rule, "all"))
	testing.expect(t, !server.lint_rule_matches(rule, "naming"))
	testing.expect(t, !server.lint_rule_matches(rule, "no-such-rule"))

	_, unknown := server.lint_rule("no-such-rule")
	testing.expect(t, !unknown)
	testing.expect(t, server.lint_family_exists("loops"))
	testing.expect(t, !server.lint_family_exists("no-such-family"))
}
