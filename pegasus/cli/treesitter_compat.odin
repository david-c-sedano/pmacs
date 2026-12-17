package main

import "core:fmt"
import "core:strings"
import "../lib/memo"

// TreeSitterNode is the final JSON-serializable node structure
TreeSitterNode :: struct {
	rule:     string           `json:"rule"`,
	field:    string           `json:"field,omitempty"`,
	start:    PositionJSON     `json:"start"`,
	end:      PositionJSON     `json:"end"`,
	children: []TreeSitterNode `json:"children,omitempty"`,
}

// transform_to_treesitter converts a Pegasus capture tree to Tree-sitter format
// This is the main entry point for the transformation
transform_to_treesitter :: proc(root: ^memo.Capture, subject: string, names: map[int]string) -> TreeSitterNode {
	// Create the program root
	result := TreeSitterNode{
		rule = "program",
		start = PositionJSON{0, 0},
		end = offset_to_line_col(subject, len(subject)),
	}
	
	if root == nil {
		return result
	}
	
	// Process children of root (flattening Dummies)
	children := make([dynamic]TreeSitterNode)
	
	// The root might be the Program node itself, or it might be a container
	root_name := ""
	if int(root.id) in names {
		root_name = names[int(root.id)]
	}
	
	// If root is Program or has no name (container), process its children
	if root_name == "" || root_name == "Program" || root.typ == .Dummy {
		for child in root.children {
			if child.typ == .Dummy {
				// Flatten Dummy nodes
				for grandchild in child.children {
					node := transform_node(grandchild, subject, names, "")
					if node.rule != "" {
						append(&children, node)
					}
				}
			} else {
				node := transform_node(child, subject, names, "")
				if node.rule != "" {
					append(&children, node)
				}
			}
		}
	} else {
		// Root is a named node, transform it
		node := transform_node(root, subject, names, "")
		if node.rule != "" {
			append(&children, node)
		}
	}
	
	// Deduplicate children
	if len(children) > 0 {
		deduped := deduplicate_nodes(children[:])
		result.children = deduped
	}
	
	// FINAL PRUNING: Remove duplicate and unnecessary nodes to match tree-sitter
	result = prune_tree(result)
	
	return result
}

// transform_node recursively transforms a single capture node
// field_name is used for tree-sitter field annotations (e.g., "function:", "arguments:")
transform_node :: proc(c: ^memo.Capture, subject: string, names: map[int]string, field_name: string) -> TreeSitterNode {
	if c == nil {
		return {}
	}
	
	// Get the rule name
	name := ""
	if int(c.id) in names {
		name = names[int(c.id)]
	}
	
	// Skip nodes with no name (shouldn't happen with captures)
	if name == "" {
		return {}
	}
	
	// Get position
	start := memo.capture_start(c)
	end := memo.capture_end(c)
	
	// Map the Pegasus rule name to Tree-sitter type
	ts_rule := map_pegasus_to_treesitter(name, c, subject)
	
	result := TreeSitterNode{
		rule = ts_rule,
		field = field_name,
		start = offset_to_line_col(subject, start),
		end = offset_to_line_col(subject, end),
	}
	
	// Process children with context-aware field names
	if len(c.children) > 0 {
		children := transform_children(c, subject, names, ts_rule)
		if len(children) > 0 {
			result.children = children
			
			// Adjust span for statement nodes to exclude trailing punctuation (; and \n)
			// Use the end of the last meaningful child instead of the parent's end
			if ts_rule == "expression_statement" || ts_rule == "return_statement" || 
			   ts_rule == "variable_declaration" || ts_rule == "break_statement" ||
			   ts_rule == "continue_statement" {
				// Find the last non-punctuation child
				last_meaningful_child: ^TreeSitterNode = nil
				for i := len(children) - 1; i >= 0; i -= 1 {
					if !is_punctuation_rule(children[i].rule) {
						last_meaningful_child = &children[i]
						break
					}
				}
				if last_meaningful_child != nil {
					result.end = last_meaningful_child.end
				}
			}
		}
	}
	
	// OPTIMIZED: String fragment creation with bounds checking
	if ts_rule == "string" && len(result.children) == 0 {
		// Check if string has content between quotes (minimum 3 chars: "x")
		content_start := start + 1
		content_end := end - 1
		
		if content_end > content_start && content_end <= len(subject) {
			fragment := TreeSitterNode{
				rule = "string_fragment",
				start = offset_to_line_col(subject, content_start),
				end = offset_to_line_col(subject, content_end),
			}
			result.children = make([]TreeSitterNode, 1)
			result.children[0] = fragment
		}
	}
	
	return result
}

// node_span_key creates a unique key for a node based on its span (position)
// Using just span, not rule, to catch duplicates with different rule names
node_span_key :: proc(node: TreeSitterNode) -> string {
	return fmt.tprintf("%d:%d:%d:%d", node.start[0], node.start[1], node.end[0], node.end[1])
}

// spans_equal checks if two nodes have identical spans
spans_equal :: proc(a, b: TreeSitterNode) -> bool {
	return a.start[0] == b.start[0] && a.start[1] == b.start[1] &&
	       a.end[0] == b.end[0] && a.end[1] == b.end[1]
}

// span_and_rule_key creates key with both span and rule
node_span_rule_key :: proc(node: TreeSitterNode) -> string {
	return fmt.tprintf("%s:%d:%d:%d:%d", node.rule, node.start[0], node.start[1], node.end[0], node.end[1])
}

// deduplicate_nodes removes duplicate nodes with identical spans
// Aggressive deduplication: removes nodes with identical spans regardless of rule
// Preserves order: keeps first occurrence of each span with the most specific rule
// Recursively deduplicates children at all levels
deduplicate_nodes :: proc(nodes: []TreeSitterNode) -> []TreeSitterNode {
	if len(nodes) <= 1 {
		// Still recursively process single children
		if len(nodes) == 1 {
			modified := nodes[0]
			if len(modified.children) > 0 {
				modified.children = deduplicate_nodes(modified.children)
			}
			modified = flatten_single_child_wrappers(modified)
			result := make([]TreeSitterNode, 1)
			result[0] = modified
			return result
		}
		return nodes
	}
	
	// Track seen spans and their best node (preserving order)
	seen_spans := make(map[string]TreeSitterNode)   // span -> best node seen
	span_order := make([dynamic]string)           // order of first appearance
	
	// First pass: identify best node for each span, preserve order
	for node in nodes {
		span_key := node_span_key(node)
		
		if existing, ok := seen_spans[span_key]; ok {
			// Duplicate span found - compare specificity
			existing_score := get_rule_specificity(existing.rule)
			node_score := get_rule_specificity(node.rule)
			
			if node_score > existing_score {
				// New node is more specific, update it
				seen_spans[span_key] = node
			}
			// If equal or lower, keep existing (first wins)
		} else {
			// First time seeing this span
			seen_spans[span_key] = node
			append(&span_order, span_key)
		}
	}
	
	// Second pass: build result in original order
	result := make([dynamic]TreeSitterNode, 0, len(span_order))
	for span_key in span_order {
		node := seen_spans[span_key]
		
		// OPTIMIZED: Combined children processing - single recursive pass
		modified_node := process_node_children(node)
		
		append(&result, modified_node)
	}
	
	return result[:]
}

// OPTIMIZED: Combined children deduplication + flattening in one pass
// This replaces the separate calls to deduplicate_nodes and flatten_single_child_wrappers
process_node_children :: proc(node: TreeSitterNode) -> TreeSitterNode {
	if len(node.children) == 0 {
		return node
	}
	
	result := node
	
	// Step 1: Recursively process all children first
	processed_children := make([dynamic]TreeSitterNode, 0, len(node.children))
	for child in node.children {
		processed := process_node_children(child)
		append(&processed_children, processed)
	}
	result.children = processed_children[:]
	
	// Step 2: Flatten single-child wrappers where appropriate
	result = flatten_single_child_wrappers(result)
	
	// Step 3: Deduplicate children by span (single pass)
	if len(result.children) > 1 {
		result.children = deduplicate_children_by_span_optimized(result.children)
	}
	
	return result
}

// OPTIMIZED: Single-pass span deduplication without map reconstruction
deduplicate_children_by_span_optimized :: proc(children: []TreeSitterNode) -> []TreeSitterNode {
	if len(children) <= 1 {
		return children
	}
	
	// Quick check: are there any potential duplicates?
	// Build span -> count map
	span_counts := make(map[string]int)
	for child in children {
		key := node_span_key(child)
		span_counts[key] = span_counts[key] + 1
	}
	
	// If no duplicates, return as-is
	has_duplicates := false
	for _, count in span_counts {
		if count > 1 {
			has_duplicates = true
			break
		}
	}
	
	if !has_duplicates {
		return children
	}
	
	// Build best node per span
	best_by_span := make(map[string]TreeSitterNode)
	for child in children {
		key := node_span_key(child)
		if existing, ok := best_by_span[key]; ok {
			// Keep the more specific one
			if get_rule_specificity(child.rule) > get_rule_specificity(existing.rule) {
				best_by_span[key] = child
			}
		} else {
			best_by_span[key] = child
		}
	}
	
	// Build result preserving order
	result := make([dynamic]TreeSitterNode, 0, len(children))
	seen := make(map[string]bool)
	for child in children {
		key := node_span_key(child)
		if seen[key] {
			continue
		}
		if best, ok := best_by_span[key]; ok {
			append(&result, best)
			seen[key] = true
		}
	}
	
	return result[:]
}

// get_rule_specificity returns a score for how specific a rule type is
// Higher = more specific, should be preferred over generic rules
// OPTIMIZED: Added more rules for better deduplication decisions
get_rule_specificity :: proc(rule: string) -> int {
	switch rule {
	// Leaf nodes - most specific (100)
	case "identifier", "property_identifier", "string", "string_fragment",
	     "number", "null", "boolean", "shorthand_property_identifier":
		return 100
	
	// Structural expression nodes (90)
	case "member_expression", "call_expression", "new_expression":
		return 90
	
	// Container nodes (80)
	case "arguments", "argument", "argument_list", "array", "object", "pair":
		return 80
	
	// Statement declarations (70)
	case "expression_statement", "variable_declaration", "function_declaration",
	     "class_declaration", "if_statement", "while_statement", "for_statement",
	     "return_statement", "break_statement", "continue_statement",
	     "throw_statement", "try_statement", "catch_clause", "finally_clause":
		return 70
	
	// Expression types (60)
	case "binary_expression", "unary_expression", "update_expression",
	     "assignment_expression", "ternary_expression":
		return 60
	
	// Declarator and parameter nodes (55)
	case "variable_declarator", "formal_parameters":
		return 55
	
	// Function/method nodes (50)
	case "function_expression", "arrow_function", "method_definition":
		return 50
	
	// Template strings and literals (45)
	case "template_string", "template_substitution":
		return 45
	
	// Generic expression wrappers (40)
	case "expressionstatement":
		return 40
	
	// Very generic wrappers (30)
	case "primaryexpression", "left_hand_side_expression":
		return 30
	
	// Generic expression (20)
	case "expression":
		return 20
	
	// Root node (10)
	case "program":
		return 10
	
	case:
		// Check for literals vs generic patterns
		if is_literal_rule(rule) {
			return 95
		}
		if strings.contains(rule, "expression") {
			return 25
		}
		if strings.contains(rule, "statement") {
			return 35
		}
		return 50   // Default
	}
}

// flatten_single_child_wrappers removes nodes that just wrap another node with same span
// BUT preserves important structural wrappers like expression_statement
flatten_single_child_wrappers :: proc(node: TreeSitterNode) -> TreeSitterNode {
	// If this node has exactly one child with the same span, and it's a "wrapper" type, flatten
	if len(node.children) == 1 {
		child := node.children[0]
		// Check if spans match
		if node.start[0] == child.start[0] && node.start[1] == child.start[1] &&
		   node.end[0] == child.end[0] && node.end[1] == child.end[0] {
			
			// IMPORTANT: Never flatten statement wrappers (expression_statement, etc.)
			// Tree-sitter expects these nodes even if they have same span as child
			if node.rule == "expression_statement" || node.rule == "return_statement" ||
			   node.rule == "variable_declaration" || node.rule == "function_declaration" ||
			   node.rule == "class_declaration" || node.rule == "if_statement" ||
			   node.rule == "while_statement" || node.rule == "for_statement" ||
			   node.rule == "break_statement" || node.rule == "continue_statement" ||
			   node.rule == "throw_statement" || node.rule == "try_statement" {
				// Don't flatten - preserve the statement wrapper
				// Just recursively flatten children
				node.children[0] = flatten_single_child_wrappers(child)
				return node
			}
			
			// This is a wrapper - prefer the child if it's equal or more specific
			parent_score := get_rule_specificity(node.rule)
			child_score := get_rule_specificity(child.rule)
			
			if child_score >= parent_score {
				// Return the child instead (recursively flatten)
				return flatten_single_child_wrappers(child)
			}
		}
	}
	
	// Recursively flatten children
	for i := 0; i < len(node.children); i += 1 {
		node.children[i] = flatten_single_child_wrappers(node.children[i])
	}
	
	return node
}

// transform_children processes children with appropriate field names based on parent type
transform_children :: proc(parent: ^memo.Capture, subject: string, names: map[int]string, parent_type: string) -> []TreeSitterNode {
	if parent == nil || len(parent.children) == 0 {
		return nil
	}
	
	result := make([dynamic]TreeSitterNode)
	
	// Get raw children (flattening Dummy nodes)
	raw_children := get_raw_children(parent)
	
	switch parent_type {
	case "call_expression":
		// call_expression has two children:
		// 1. function (the callee - usually member_expression or identifier)
		// 2. arguments (the argument list)
		for child, i in raw_children {
			child_name := get_capture_name(child, names)
			field := ""
			
			if i == 0 {
				// First child is the function being called
				field = "function"
			} else if child_name == "Arguments" || child_name == "arguments" {
				// Second child is arguments
				field = "arguments"
			}
			
			node := transform_node(child, subject, names, field)
			if node.rule != "" {
				// Flatten if it's a member_expression wrapper
				if node.rule == "member_expression" && len(node.children) == 2 {
					// Ensure children have proper field names
					if len(node.children) >= 1 {
						node.children[0].rule = "identifier"
					}
					if len(node.children) >= 2 {
						node.children[1].rule = "property_identifier"
					}
				}
				append(&result, node)
			}
		}
		
	case "member_expression":
		// member_expression has:
		// 1. object (the base expression)
		// 2. property (the property being accessed)
		child_idx := 0
		for child in raw_children {
			child_name := get_capture_name(child, names)
			
			// Skip MemberSuffix wrapper nodes
			if child_name == "MemberSuffix" {
				// Extract the actual property identifier from inside
				if len(child.children) > 0 {
					for suffix_child in child.children {
						suffix_name := get_capture_name(suffix_child, names)
						if suffix_name == "IdentifierName" || suffix_name == "identifier" {
							node := transform_node(suffix_child, subject, names, "property")
							if node.rule != "" {
								node.rule = "property_identifier"
								append(&result, node)
							}
						}
					}
				}
				continue
			}
			
			field := ""
			if child_idx == 0 {
				field = "object"
			} else {
				field = "property"
			}
			
			node := transform_node(child, subject, names, field)
			if node.rule != "" {
				// Convert IdentifierName to identifier
				if node.rule == "IdentifierName" {
					node.rule = "identifier"
				}
				append(&result, node)
				child_idx += 1
			}
		}
		
	case "variable_declaration":
		// variable_declaration has:
		// 1. kind (var/let/const)
		// 2+. declarator (the variable declarators)
		for child, i in raw_children {
			child_name := get_capture_name(child, names)
			
			// Skip SEMI/EOS
			if child_name == "SEMI" || child_name == "EOS" || child_name == ";" {
				continue
			}
			
			field := ""
			if i == 0 {
				// First child is the kind (var/let/const)
				field = "kind"
			} else {
				// Remaining children are declarators
				field = "declarator"
			}
			
			node := transform_node(child, subject, names, field)
			if node.rule != "" {
				append(&result, node)
			}
		}
		
	case "arguments":
		// arguments contains nodes directly (no field labels in tree-sitter)
		for child in raw_children {
			child_name := get_capture_name(child, names)
			
			if child_name == "ArgumentList" || child_name == "argument_list" {
				// Flatten: add grandchildren directly without field labels
				grandchildren := get_raw_children(child)
				for grandchild in grandchildren {
					node := transform_node(grandchild, subject, names, "")
					if node.rule != "" {
						// NO field label for arguments in tree-sitter
						append(&result, node)
					}
				}
			} else {
				node := transform_node(child, subject, names, "")
				if node.rule != "" {
					// NO field label for arguments in tree-sitter
					append(&result, node)
				}
			}
		}
		
	case "expression_statement":
		// expression_statement contains the expression directly
		for child in raw_children {
			child_name := get_capture_name(child, names)
			
			// Skip EOS/SEMI nodes (they're just punctuation)
			if child_name == "SEMI" || child_name == "EOS" || child_name == ";" {
				continue
			}
			
			node := transform_node(child, subject, names, "")
			if node.rule != "" {
				append(&result, node)
			}
		}
		
	case "string", "StringLiteral":
		// String nodes should have a string_fragment child with the content (excluding quotes)
		// The parent 'string' node includes the quotes, so we create a fragment with [start+1, end-1]
		parent_start := memo.capture_start(parent)
		parent_end := memo.capture_end(parent)
		
		// Only create fragment if there's content between quotes (end > start + 1)
		if parent_end > parent_start + 1 {
			fragment := TreeSitterNode{
				rule = "string_fragment",
				start = offset_to_line_col(subject, parent_start + 1),
				end = offset_to_line_col(subject, parent_end - 1),
			}
			append(&result, fragment)
		}
		
	case:
		// Default: process all children without field names
		for child in raw_children {
			node := transform_node(child, subject, names, "")
			if node.rule != "" {
				append(&result, node)
			}
		}
	}
	
	// Deduplicate before returning
	if len(result) > 1 {
		return deduplicate_nodes(result[:])
	}
	
	return result[:]
}

// get_raw_children returns children, flattening Dummy nodes
get_raw_children :: proc(c: ^memo.Capture) -> []^memo.Capture {
	if c == nil || len(c.children) == 0 {
		return nil
	}
	
	result := make([dynamic]^memo.Capture)
	for child in c.children {
		if child.typ == .Dummy {
			// Flatten Dummy nodes
			for grandchild in child.children {
				append(&result, grandchild)
			}
		} else {
			append(&result, child)
		}
	}
	return result[:]
}

// get_capture_name gets the name of a capture from the names map
get_capture_name :: proc(c: ^memo.Capture, names: map[int]string) -> string {
	if c == nil {
		return ""
	}
	if int(c.id) in names {
		return names[int(c.id)]
	}
	return fmt.tprintf("capture_%d", c.id)
}

// map_pegasus_to_treesitter converts Pegasus rule names to Tree-sitter type names
map_pegasus_to_treesitter :: proc(pegasus_name: string, c: ^memo.Capture, subject: string) -> string {
	// Direct mappings for common rule names
	switch pegasus_name {
	case "Program", "program":
		return "program"
	case "Statement", "StatementListItem":
		return "expression_statement"
	case "ExpressionStatement", "expressionstatement", "expression_statement":
		return "expression_statement"
	case "Expression", "expression":
		return "expression"
	case "LeftHandSideExpression":
		// Check if this is a call expression by looking for Arguments in children
		if c != nil {
			for child in c.children {
				child_name := get_capture_name(child, nil) // We'll need to pass names properly
				if child_name == "Arguments" || child_name == "arguments" {
					return "call_expression"
				}
			}
		}
		// Check by looking at the text content
		if c != nil {
			start := memo.capture_start(c)
			end := memo.capture_end(c)
			if start >= 0 && end <= len(subject) && start < end {
				text := subject[start:end]
				if strings.contains(text, "(") && strings.contains(text, ")") {
					// Heuristic: if it contains parens, it's likely a call
					// But we need to be careful - member expressions like obj.method also have parens in calls
					return "call_expression"
				}
			}
		}
		return "member_expression"
	case "MemberExpression":
		return "member_expression"
	case "Arguments":
		return "arguments"
	case "IdentifierName", "IdentifierReference":
		return "identifier"
	case "property_identifier":
		return "property_identifier"
	case "StringLiteral":
		return "string"
	case "NumericLiteral":
		return "number"
	case "NullLiteral":
		return "null"
	case "BooleanLiteral":
		return "boolean"
	case "Literal":
		return "literal"
	case "ArrayLiteral":
		return "array"
	case "ObjectLiteral":
		return "object"
	case "VariableStatement":
		return "variable_declaration"
	case "VariableDeclaration":
		return "variable_declarator"
	case "FunctionDeclaration":
		return "function_declaration"
	case "ClassDeclaration":
		return "class_declaration"
	case "Block":
		return "statement_block"
	case "IfStatement":
		return "if_statement"
	case "WhileStatement":
		return "while_statement"
	case "ForStatement":
		return "for_statement"
	case "ReturnStatement":
		return "return_statement"
	case "BreakStatement":
		return "break_statement"
	case "ContinueStatement":
		return "continue_statement"
	case "ThrowStatement":
		return "throw_statement"
	case "TryStatement":
		return "try_statement"
	case "Catch":
		return "catch_clause"
	case "Finally":
		return "finally_clause"
	case "EmptyStatement":
		return "empty_statement"
	case "DebuggerStatement":
		return "debugger_statement"
	case "ArgumentList":
		return "argument_list"
	case "ArgumentItem":
		return "argument"
	case "spread_element":
		return "spread_element"
	case "pair":
		return "pair"
	case "shorthand_property_identifier":
		return "shorthand_property_identifier"
	case "template_string":
		return "template_string"
	case "function_expression":
		return "function_expression"
	case "class_expression":
		return "class_expression"
	case "MemberSuffix":
		// MemberSuffix is an internal wrapper, should be flattened
		return ""
	case "SEMI", "EOS":
		// Punctuation nodes - skip
		return ""
	case:
		// For unknown names, convert to lowercase and replace underscores
		// This handles names like "logical_or_expression" → "binary_expression"
		lower := strings.to_lower(pegasus_name)
		
		// Map generic expression types
		if strings.contains(lower, "expression") {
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
			if strings.contains(lower, "unary") {
				return "unary_expression"
			}
			if strings.contains(lower, "update") || strings.contains(lower, "postfix") {
				return "update_expression"
			}
			if strings.contains(lower, "assignment") {
				return "assignment_expression"
			}
			if strings.contains(lower, "conditional") || strings.contains(lower, "ternary") {
				return "ternary_expression"
			}
			if strings.contains(lower, "new") {
				return "new_expression"
			}
		}
		
		// Return the lowercase version as fallback
		return lower
	}
}

// is_punctuation_node checks if a node is just punctuation
is_punctuation_node :: proc(name: string) -> bool {
	switch name {
	case "SEMI", "EOS", "DOT", "COMMA", "COLON", "LPAREN", "RPAREN", 
	     "LBRACE", "RBRACE", "LBRACKET", "RBRACKET", "ASSIGN", ";",
	     "MemberSuffix":
		return true
	case:
		return false
	}
}

// is_punctuation_rule checks if a rule name represents punctuation
is_punctuation_rule :: proc(rule: string) -> bool {
	switch rule {
	case "SEMI", "EOS", ";", "DOT", "COMMA", "COLON",
	     "LPAREN", "RPAREN", "LBRACE", "RBRACE", "LBRACKET", "RBRACKET",
	     "ASSIGN", "MemberSuffix":
		return true
	case:
		return false
	}
}

// =============================================================================
// TREE PRUNING - Remove duplicate and unnecessary nodes
// =============================================================================

// prune_tree removes duplicate and unnecessary nodes to match tree-sitter structure
// OPTIMIZED: Combined pruning passes for better performance
prune_tree :: proc(node: TreeSitterNode) -> TreeSitterNode {
	if node.rule == "" {
		return {}
	}
	
	// Work on a copy
	result := node
	
	// First, recursively prune children
	if len(result.children) > 0 {
		pruned_children := make([dynamic]TreeSitterNode, 0, len(result.children))
		for child in result.children {
			pruned_child := prune_tree(child)
			if pruned_child.rule != "" {
				append(&pruned_children, pruned_child)
			}
		}
		result.children = pruned_children[:]
	}
	
	// OPTIMIZED: Combined pruning rules in priority order
	// Most specific rules first, generic ones last
	result = prune_program_duplicates(result)
	result = prune_literal_wrappers(result)
	result = prune_argument_wrappers(result)
	
	// These two handle similar cases, run them together
	result = prune_duplicate_identifiers(result)
	result = prune_expression_wrappers(result)
	
	// Single final deduplication pass
	if len(result.children) > 1 {
		result.children = deduplicate_children_by_span(result.children)
	}
	
	return result
}

// prune_duplicate_identifiers collapses chains of identical identifiers
prune_duplicate_identifiers :: proc(node: TreeSitterNode) -> TreeSitterNode {
	if node.rule != "identifier" || len(node.children) == 0 {
		return node
	}
	
	// If this identifier has only one child that is also an identifier with same span
	if len(node.children) == 1 && node.children[0].rule == "identifier" {
		child := node.children[0]
		if spans_equal(node, child) {
			// Keep the field from parent if it has one, otherwise use child's
			if node.field != "" && child.field == "" {
				child.field = node.field
			}
			return child
		}
	}
	
	return node
}

// prune_literal_wrappers removes member_expression/primaryexpression/argument wrappers
// around literals and identifiers
prune_literal_wrappers :: proc(node: TreeSitterNode) -> TreeSitterNode {
	// Check if this is a wrapper around a single child with same span
	if node.rule == "member_expression" || node.rule == "primaryexpression" || 
	   node.rule == "argument" || node.rule == "expression" || 
	   node.rule == "left_hand_side_expression" || node.rule == "LeftHandSideExpression" {
		
		// If it has only one child with the same span
		if len(node.children) == 1 {
			child := node.children[0]
			if spans_equal(node, child) {
				// If child is a literal, identifier, or string - keep it directly
				if is_literal_rule(child.rule) || child.rule == "identifier" || 
				   child.rule == "call_expression" || child.rule == "member_expression" {
					// Preserve field name
					if node.field != "" && child.field == "" {
						child.field = node.field
					}
					return child
				}
			}
		}
		
		// Also check for chains: wrapper → wrapper → literal/identifier
		if len(node.children) == 1 {
			child := node.children[0]
			if (child.rule == "member_expression" || child.rule == "primaryexpression" ||
			    child.rule == "argument" || child.rule == "left_hand_side_expression") &&
			    spans_equal(node, child) && len(child.children) == 1 {
				grandchild := child.children[0]
				if (is_literal_rule(grandchild.rule) || grandchild.rule == "identifier") &&
				   spans_equal(node, grandchild) {
					// Preserve field name from the outermost wrapper
					if node.field != "" && grandchild.field == "" {
						grandchild.field = node.field
					} else if child.field != "" && grandchild.field == "" {
						grandchild.field = child.field
					}
					return grandchild
				}
			}
		}
	}
	
	return node
}

// prune_argument_wrappers removes unnecessary argument wrappers
// Tree-sitter puts literals directly under arguments, not wrapped
prune_argument_wrappers :: proc(node: TreeSitterNode) -> TreeSitterNode {
	if node.rule != "arguments" {
		return node
	}
	
	result := node
	
	// Check children for unnecessary argument wrappers and clean field labels
	if len(result.children) > 0 {
		new_children := make([dynamic]TreeSitterNode)
		for child in result.children {
			// First, remove any "object:" field label from direct argument children
			// Tree-sitter doesn't use field labels for arguments
			clean_child := child
			if clean_child.field == "object" || clean_child.field == "argument" {
				clean_child.field = ""
			}
			
			// Unwrap argument wrappers around simple nodes
			if clean_child.rule == "argument" && len(clean_child.children) == 1 {
				grandchild := clean_child.children[0]
				// Remove field label from grandchild too
				if grandchild.field == "object" || grandchild.field == "argument" {
					grandchild.field = ""
				}
				// Recursively prune
				grandchild = prune_tree(grandchild)
				append(&new_children, grandchild)
			} else {
				// Recursively prune and clean field labels
				clean_child = prune_tree(clean_child)
				if clean_child.field == "object" || clean_child.field == "argument" {
					clean_child.field = ""
				}
				append(&new_children, clean_child)
			}
		}
		result.children = new_children[:]
	}
	
	return result
}

// prune_expression_wrappers removes duplicate expression/statement wrappers
prune_expression_wrappers :: proc(node: TreeSitterNode) -> TreeSitterNode {
	// Remove expression_statement that just wraps another expression_statement
	if node.rule == "expression_statement" && len(node.children) == 1 {
		child := node.children[0]
		if child.rule == "expression_statement" && spans_equal(node, child) {
			// Keep field info
			if node.field != "" && child.field == "" {
				child.field = node.field
			}
			return child
		}
	}
	
	// Remove expression wrapper around call_expression
	if node.rule == "expression" && len(node.children) == 1 {
		child := node.children[0]
		if child.rule == "call_expression" && spans_equal(node, child) {
			if node.field != "" && child.field == "" {
				child.field = node.field
			}
			return child
		}
	}
	
	return node
}

// prune_program_duplicates removes duplicate program nodes at root
prune_program_duplicates :: proc(node: TreeSitterNode) -> TreeSitterNode {
	if node.rule != "program" || len(node.children) == 0 {
		return node
	}
	
	result := node
	
	// Check if any child is also a program node with same span
	new_children := make([dynamic]TreeSitterNode)
	for child in result.children {
		if child.rule == "program" && spans_equal(result, child) {
			// Flatten: add grandchildren directly
			for grandchild in child.children {
				append(&new_children, grandchild)
			}
		} else {
			append(&new_children, child)
		}
	}
	result.children = new_children[:]
	
	return result
}

// is_literal_rule checks if a rule represents a literal value
is_literal_rule :: proc(rule: string) -> bool {
	switch rule {
	case "string", "string_fragment", "number", "null", "boolean",
	     "StringLiteral", "NumericLiteral", "NullLiteral", "BooleanLiteral":
		return true
	case:
		return false
	}
}

// deduplicate_children_by_span removes duplicate children with identical spans
deduplicate_children_by_span :: proc(children: []TreeSitterNode) -> []TreeSitterNode {
	if len(children) <= 1 {
		return children
	}
	
	result := make([dynamic]TreeSitterNode)
	seen_spans := make(map[string]TreeSitterNode)
	
	for child in children {
		span_key := node_span_key(child)
		
		if existing, ok := seen_spans[span_key]; ok {
			// Duplicate span - pick the better rule
			existing_score := get_rule_specificity(existing.rule)
			child_score := get_rule_specificity(child.rule)
			
			// Prefer literals over wrappers
			if is_literal_rule(child.rule) && !is_literal_rule(existing.rule) {
				seen_spans[span_key] = child
			} else if child_score > existing_score {
				seen_spans[span_key] = child
			}
			// Otherwise keep existing
		} else {
			seen_spans[span_key] = child
		}
	}
	
	// Convert back to array (preserve approximate order)
	for child in children {
		span_key := node_span_key(child)
		if seen, ok := seen_spans[span_key]; ok && seen.rule == child.rule {
			append(&result, child)
			delete_key(&seen_spans, span_key)
		}
	}
	
	return result[:]
}
