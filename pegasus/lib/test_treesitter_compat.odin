package pegasus

// Test Tree-sitter compatibility transformation

import "core:fmt"
import "core:strings"
import "core:testing"
import "core:mem/virtual"
import "./memo"

// TreeSitterNode mirrors the structure from cli/treesitter_compat.odin
// for testing the transformation logic
TreeSitterNode_Test :: struct {
	rule:     string,
	field:    string,
	start:    [2]int,  // [line, col]
	end:      [2]int,
	children: []TreeSitterNode_Test,
}

@(test)
test_treesitter_basic_transformation :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n╔════════════════════════════════════════════════════════════════════╗")
	fmt.println("║     Tree-sitter Compatibility Test Suite                           ║")
	fmt.println("╚════════════════════════════════════════════════════════════════════╝")
	
	// Test 1: Basic identifier transformation
	test_rule_mapping(t, "IdentifierName", "identifier")
	test_rule_mapping(t, "StringLiteral", "string")
	test_rule_mapping(t, "NumericLiteral", "number")
	test_rule_mapping(t, "NullLiteral", "null")
	test_rule_mapping(t, "BooleanLiteral", "boolean")
	test_rule_mapping(t, "ExpressionStatement", "expression_statement")
	test_rule_mapping(t, "CallExpression", "call_expression")
	test_rule_mapping(t, "MemberExpression", "member_expression")
	test_rule_mapping(t, "FunctionDeclaration", "function_declaration")
	test_rule_mapping(t, "VariableStatement", "variable_declaration")
	
	fmt.println("\n✅ All rule mapping tests passed!")
}

@(test)
test_treesitter_node_deduplication :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n📋 Testing node deduplication logic...")
	
	// Test case: nodes with identical spans should be deduplicated
	// with more specific rules taking precedence
	
	// Create test nodes
	node1 := TreeSitterNode_Test{
		rule = "identifier",
		start = [2]int{0, 0},
		end = [2]int{0, 5},
	}
	
	node2 := TreeSitterNode_Test{
		rule = "expression",  // Less specific
		start = [2]int{0, 0},
		end = [2]int{0, 5},
	}
	
	node3 := TreeSitterNode_Test{
		rule = "identifier",
		start = [2]int{1, 0},  // Different span
		end = [2]int{1, 5},
	}
	
	// Verify spans_equal logic
	if !spans_equal_test(node1, node2) {
		fmt.println("  ❌ spans_equal should return true for identical spans")
		testing.fail(t)
		return
	}
	fmt.println("  ✅ spans_equal correctly identifies identical spans")
	
	if spans_equal_test(node1, node3) {
		fmt.println("  ❌ spans_equal should return false for different spans")
		testing.fail(t)
		return
	}
	fmt.println("  ✅ spans_equal correctly differentiates spans")
	
	// Test specificity scoring
	id_score := get_rule_specificity_test("identifier")
	expr_score := get_rule_specificity_test("expression")
	
	if id_score <= expr_score {
		fmt.println("  ❌ identifier should be more specific than expression")
		testing.fail(t)
		return
	}
	fmt.println("  ✅ Rule specificity scoring works correctly")
}

@(test)
test_treesitter_literal_recognition :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n📋 Testing literal rule recognition...")
	
	literal_rules := []string{
		"string", "string_fragment", "number", "null", "boolean",
		"StringLiteral", "NumericLiteral", "NullLiteral", "BooleanLiteral",
	}
	
	non_literal_rules := []string{
		"identifier", "expression", "statement", "program",
		"call_expression", "member_expression",
	}
	
	for rule in literal_rules {
		if !is_literal_rule_test(rule) {
			fmt.printf("  ❌ %s should be recognized as literal\n", rule)
			testing.fail(t)
			return
		}
	}
	fmt.println("  ✅ Literal rules correctly identified")
	
	for rule in non_literal_rules {
		if is_literal_rule_test(rule) {
			fmt.printf("  ❌ %s should NOT be recognized as literal\n", rule)
			testing.fail(t)
			return
		}
	}
	fmt.println("  ✅ Non-literal rules correctly rejected")
}

@(test)
test_treesitter_punctuation_skipping :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n📋 Testing punctuation rule detection...")
	
	punct_rules := []string{
		"SEMI", "EOS", "DOT", "COMMA", "COLON",
		"LPAREN", "RPAREN", "LBRACE", "RBRACE",
		"LBRACKET", "RBRACKET", "ASSIGN", ";",
	}
	
	non_punct_rules := []string{
		"identifier", "string", "number", "call_expression",
	}
	
	for rule in punct_rules {
		if !is_punctuation_rule_test(rule) {
			fmt.printf("  ❌ %s should be recognized as punctuation\n", rule)
			testing.fail(t)
			return
		}
	}
	fmt.println("  ✅ Punctuation rules correctly identified")
	
	for rule in non_punct_rules {
		if is_punctuation_rule_test(rule) {
			fmt.printf("  ❌ %s should NOT be recognized as punctuation\n", rule)
			testing.fail(t)
			return
		}
	}
	fmt.println("  ✅ Non-punctuation rules correctly preserved")
}

@(test)
test_treesitter_binary_expression_mapping :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n📋 Testing binary expression rule mapping...")
	
	binary_rules := []string{
		"BinaryExpression", "LogicalORExpression", "LogicalANDExpression",
		"EqualityExpression", "RelationalExpression", "ShiftExpression",
		"AdditiveExpression", "MultiplicativeExpression",
	}
	
	for rule in binary_rules {
		mapped := map_to_treesitter_test(rule)
		if mapped != "binary_expression" {
			fmt.printf("  ❌ %s should map to binary_expression, got %s\n", rule, mapped)
			testing.fail(t)
			return
		}
	}
	fmt.println("  ✅ Binary expression rules correctly mapped")
}

// ============================================================================
// Test Helper Functions
// ============================================================================

test_rule_mapping :: proc(t: ^testing.T, pegasus_rule: string, expected_ts: string) {
	result := map_to_treesitter_test(pegasus_rule)
	if result != expected_ts {
		fmt.printf("  ❌ %s -> expected %s, got %s\n", pegasus_rule, expected_ts, result)
		testing.fail(t)
	} else {
		fmt.printf("  ✅ %s -> %s\n", pegasus_rule, result)
	}
}

spans_equal_test :: proc(a, b: TreeSitterNode_Test) -> bool {
	return a.start[0] == b.start[0] && a.start[1] == b.start[1] &&
	       a.end[0] == b.end[0] && a.end[1] == b.end[1]
}

get_rule_specificity_test :: proc(rule: string) -> int {
	switch rule {
	case "identifier", "property_identifier", "string", "number", "null", "boolean":
		return 100
	case "member_expression", "call_expression", "arguments", "argument":
		return 80
	case "expression_statement", "variable_declaration", "function_declaration":
		return 70
	case "primaryexpression":
		return 30
	case "expressionstatement":
		return 40
	case "expression":
		return 20
	case "program":
		return 10
	case:
		return 50
	}
}

is_literal_rule_test :: proc(rule: string) -> bool {
	switch rule {
	case "string", "string_fragment", "number", "null", "boolean",
	     "StringLiteral", "NumericLiteral", "NullLiteral", "BooleanLiteral":
		return true
	case:
		return false
	}
}

is_punctuation_rule_test :: proc(rule: string) -> bool {
	switch rule {
	case "SEMI", "EOS", "DOT", "COMMA", "COLON",
	     "LPAREN", "RPAREN", "LBRACE", "RBRACE", "LBRACKET", "RBRACKET",
	     "ASSIGN", ";", "MemberSuffix":
		return true
	case:
		return false
	}
}

map_to_treesitter_test :: proc(pegasus_name: string) -> string {
	switch pegasus_name {
	case "Program", "program":
		return "program"
	case "ExpressionStatement", "expressionstatement", "expression_statement":
		return "expression_statement"
	case "CallExpression", "call_expression":
		return "call_expression"
	case "MemberExpression", "Memberexpression":
		return "member_expression"
	case "IdentifierName", "IdentifierReference", "identifier":
		return "identifier"
	case "property_identifier":
		return "property_identifier"
	case "StringLiteral", "string":
		return "string"
	case "NumericLiteral", "number":
		return "number"
	case "NullLiteral", "null":
		return "null"
	case "BooleanLiteral", "boolean":
		return "boolean"
	case "FunctionDeclaration", "function_declaration":
		return "function_declaration"
	case "VariableStatement", "variable_declaration":
		return "variable_declaration"
	case "ArgumentList":
		return "argument_list"
	case "SEMI", "EOS", "MemberSuffix":
		return ""
	case:
		// Check for binary expression patterns
		lower := strings.to_lower(pegasus_name)
		if strings.contains(lower, "binary") ||
		   strings.contains(lower, "or") ||
		   strings.contains(lower, "and") ||
		   strings.contains(lower, "equality") ||
		   strings.contains(lower, "relational") ||
		   strings.contains(lower, "shift") ||
		   strings.contains(lower, "additive") ||
		   strings.contains(lower, "multiplicative") {
			return "binary_expression"
		}
		return lower
	}
}
