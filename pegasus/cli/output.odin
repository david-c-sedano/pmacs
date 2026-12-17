#+feature dynamic-literals

package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"
import "core:encoding/json"
import "../lib/memo"

// get_treesitter_name returns the tree-sitter compatible name for a rule
// Uses a switch statement since Odin doesn't support constant maps
get_treesitter_name :: proc(peg_name: string) -> string {
	switch peg_name {
	// Entry point
	case "Program": return "program"
	
	// Statements
	case "Statement": return "expression_statement"
	case "StatementListItem": return "statement"
	case "VariableStatement": return "variable_declaration"
	case "LexicalDeclaration": return "lexical_declaration"
	case "FunctionDeclaration": return "function_declaration"
	case "ClassDeclaration": return "class_declaration"
	case "ReturnStatement": return "return_statement"
	case "IfStatement": return "if_statement"
	case "WhileStatement": return "while_statement"
	case "ForStatement": return "for_statement"
	case "Block": return "statement_block"
	case "EmptyStatement": return "empty_statement"
	case "BreakStatement": return "break_statement"
	case "ContinueStatement": return "continue_statement"
	case "ThrowStatement": return "throw_statement"
	case "TryStatement": return "try_statement"
	case "Catch": return "catch_clause"
	case "Finally": return "finally_clause"
	
	// Expressions
	case "Expression": return "expression"
	case "AssignmentExpression": return "assignment_expression"
	case "ConditionalExpression": return "ternary_expression"
	case "LogicalORExpression", "LogicalANDExpression", 
	     "BitwiseORExpression", "BitwiseXORExpression", 
	     "BitwiseANDExpression", "EqualityExpression", 
	     "RelationalExpression", "ShiftExpression", 
	     "AdditiveExpression", "MultiplicativeExpression", 
	     "ExponentiationExpression":
		return "binary_expression"
	case "UnaryExpression": return "unary_expression"
	case "PostfixExpression": return "update_expression"
	
	// Calls and members
	case "LeftHandSideExpression", "SuperCall", "ImportCall":
		return "call_expression"
	case "MemberExpression": return "member_expression"
	case "NewExpression": return "new_expression"
	case "Arguments": return "arguments"
	case "ArgumentList": return "argument_list"
	case "ArgumentItem": return "argument"
	
	// Primary expressions
	case "PrimaryExpression": return "primary_expression"
	case "IdentifierName", "IdentifierReference":
		return "identifier"
	case "PropertyIdentifier": return "property_identifier"
	case "StringLiteral": return "string"
	case "StringFragment": return "string_fragment"
	case "NumericLiteral": return "number"
	case "NullLiteral": return "null"
	case "BooleanLiteral": return "boolean"
	case "Literal": return "literal"
	
	// Literals
	case "ArrayLiteral": return "array"
	case "ObjectLiteral": return "object"
	case "PropertyName": return "property_name"
	case "PropertyDefinition": return "pair"
	case "SpreadElement": return "spread_element"
	case "TemplateLiteral": return "template_string"
	
	// Declarations
	case "VariableDeclaration": return "variable_declarator"
	case "FormalParameter": return "formal_parameters"
	case "FormalParameters": return "formal_parameters"
	case "FunctionBody": return "statement_block"
	case "ClassBody": return "class_body"
	case "ClassElement": return "method_definition"
	case "MethodDefinition": return "method_definition"
	
	// Tokens - use the token itself as name (tree-sitter style)
	case "DOT": return "."
	case "COMMA": return ","
	case "SEMI": return ";"
	case "COLON": return ":"
	case "LPAREN": return "("
	case "RPAREN": return ")"
	case "LBRACE": return "{"
	case "RBRACE": return "}"
	case "LBRACKET": return "["
	case "RBRACKET": return "]"
	case "ASSIGN": return "="
	
	// Keywords
	case "FUNCTION": return "function"
	case "CLASS": return "class"
	case "VAR": return "var"
	case "LET": return "let"
	case "CONST": return "const"
	case "IF": return "if"
	case "ELSE": return "else"
	case "WHILE": return "while"
	case "FOR": return "for"
	case "RETURN": return "return"
	case "NEW": return "new"
	case "THIS": return "this"
	case "SUPER": return "super"
	case "IMPORT": return "import"
	case "EXPORT": return "export"
	case "ASYNC": return "async"
	case "AWAIT": return "await"
	case "TRUE": return "true"
	case "FALSE": return "false"
	case "NULL": return "null"
	
	// Default: return original name
	case: return peg_name
	}
}

// print_parse_results displays the formatted box output for parse results
// Now accepts ParseOptions for controlling output format
print_parse_results :: proc(result: ParseResult, opts: ParseOptions = {}) {
	// JSON mode: output structured JSON and exit
	if opts.json {
		print_results_json(result, opts)
		return
	}
	
	// Tree-only mode: skip the summary box
	if !opts.tree_only {
		print_summary_box(result)
	}
	
	if result.ok {
		// Print capture tree with options
		fmt.println()
		print_captures(result.capt, string(result.data), result.names, opts)
	}
}

// print_summary_box prints the formatted box with parse statistics
print_summary_box :: proc(result: ParseResult) {
	total := len(result.data)
	file_size := fmt.tprintf("%d bytes", total)
	parse_matches := fmt.tprintf("%d/%d characters", result.pos, total)
	parse_time := fmt.tprintf("%.3f ms", time.duration_milliseconds(result.duration))
	result_str := "SUCCESS" if result.ok else "FAILED"
	
	rows := [][2]string{
		{"File:", result.file_path},
		{"Size:", file_size},
		{"Grammar:", result.grammar_name},
		{"Matched:", parse_matches},
		{"Time:", parse_time},
		{"Result:", result_str},
	}
	
	max_label_width := 0
	for row in rows {
		if len(row[0]) > max_label_width {
			max_label_width = len(row[0])
		}
	}
	
	max_content_width := 0
	for row in rows {
		if len(row[1]) > max_content_width {
			max_content_width = len(row[1])
		}
	}
	
	MIN_WIDTH :: 40
	MAX_WIDTH :: 120
	
	content_width := max_label_width + 1 + max_content_width
	if content_width < MIN_WIDTH {
		content_width = MIN_WIDTH
	}
	if content_width > MAX_WIDTH {
		content_width = MAX_WIDTH
	}
	
	inner_width := content_width
	
	print_border :: proc(left, fill, right: rune, width: int) {
		fmt.print(left)
		for i in 0..<width {
			fmt.print(fill)
		}
		fmt.println(right)
	}
	
	fmt.println()
	print_border('╔', '═', '╗', inner_width)
	
	title := "PARSE RESULTS"
	title_padding := inner_width - len(title)
	left_pad := title_padding / 2
	right_pad := title_padding - left_pad
	fmt.print("║")
	for i in 0..<left_pad { fmt.print(" ") }
	fmt.print(title)
	for i in 0..<right_pad { fmt.print(" ") }
	fmt.println("║")
	
	print_border('╠', '═', '╣', inner_width)
	
	for row in rows {
		label := row[0]
		value := row[1]
		
		value_max_len := inner_width - 2 - max_label_width - 1 - 2
		if value_max_len < 10 { value_max_len = 10 }
		
		display_value := value
		if len(value) > value_max_len {
			display_value = fmt.tprintf("%s...", value[:value_max_len-3])
		}
		
		fmt.print("║ ")
		fmt.print(label)
		for i := len(label); i < max_label_width; i += 1 {
			fmt.print(" ")
		}
		fmt.print(" ")
		fmt.print(display_value)
		
		remaining := inner_width - max_label_width - 3 - len(display_value)
		if remaining > 0 {
			for i in 0..<remaining {
				fmt.print(" ")
			}
		}
		fmt.println(" ║")
	}
	
	print_border('╚', '═', '╝', inner_width)
}

// JSONOutput represents the JSON structure for parse results
JSONOutput :: struct {
	file:     string           `json:"file"`,
	size:     int              `json:"size"`,
	grammar:  string           `json:"grammar"`,
	matched:  int              `json:"matched"`,
	total:    int              `json:"total"`,
	success:  bool             `json:"success"`,
	time_ms:  f64              `json:"time_ms"`,
	captures: []CaptureJSON    `json:"captures,omitempty"`,
}

// PositionJSON represents a line/column position [line, col]
PositionJSON :: [2]int

// CaptureJSON represents a single capture node in JSON
// Uses PositionJSON for Tree-sitter compatibility when treesitter mode is enabled
CaptureJSON :: struct {
	Rule:      string         `json:"rule"`,
	FieldName: string         `json:"field_name,omitempty"`,
	Start:     int            `json:"start"`,
	End:       int            `json:"end"`,
	Length:    int            `json:"length"`,
	Snippet:   string         `json:"snippet,omitempty"`,
	Children:  []CaptureJSON  `json:"children,omitempty"`,
	// Tree-sitter compatible fields (used when treesitter mode is enabled)
	TSStart:   PositionJSON   `json:"-"`,  // [line, col] format
	TSEnd:     PositionJSON   `json:"-"`,  // [line, col] format
}

// offset_to_line_col converts a character offset to [line, column] position
// Lines are 0-indexed, columns are 0-indexed
offset_to_line_col :: proc(subject: string, offset: int) -> PositionJSON {
	off := offset
	if off <= 0 {
		return PositionJSON{0, 0}
	}
	if off > len(subject) {
		off = len(subject)
	}

	line := 0
	col := 0
	for i := 0; i < off; i += 1 {
		if subject[i] == '\n' {
			line += 1
			col = 0
		} else {
			col += 1
		}
	}
	return PositionJSON{line, col}
}

// print_results_json outputs parse results as structured JSON
print_results_json :: proc(result: ParseResult, opts: ParseOptions) {
	// Tree-sitter mode: output single root node with children
	if opts.treesitter {
		subject := string(result.data)

		// Build tree using the new transformer for 100% Tree-sitter compatibility
		root: TreeSitterNode
		if result.ok && result.capt != nil {
			root = transform_to_treesitter(result.capt, subject, result.names)
		} else {
			// Fallback empty program
			root = TreeSitterNode{
				rule = "program",
				start = PositionJSON{0, 0},
				end = offset_to_line_col(subject, len(subject)),
			}
		}

		json_bytes, err := json.marshal(root, {pretty = true, use_spaces = true, spaces = 2})
		if err != nil {
			fmt.eprintln("Error marshaling JSON:", err)
			return
		}

		fmt.println(string(json_bytes))
		return
	}

	// Standard JSON mode
	output := JSONOutput{
		file = result.file_path,
		size = len(result.data),
		grammar = result.grammar_name,
		matched = result.pos,
		total = len(result.data),
		success = result.ok,
		time_ms = time.duration_milliseconds(result.duration),
	}

	// Build captures tree if parse was successful
	if result.ok && result.capt != nil {
		children := collect_children(result.capt)
		if len(children) > 0 {
			captures := make([dynamic]CaptureJSON)
			for child, idx in children {
				append(&captures, capture_to_json(child, string(result.data), result.names, opts, "", idx))
			}
			output.captures = captures[:]
		}
	}

	json_bytes, err := json.marshal(output, {pretty = true, use_spaces = true, spaces = 2})
	if err != nil {
		fmt.eprintln("Error marshaling JSON:", err)
		return
	}

	fmt.println(string(json_bytes))
}

// get_field_name returns the field name for a child at given index based on parent rule
get_field_name :: proc(parent_rule: string, child_index: int) -> string {
	switch parent_rule {
	case "call_expression", "LeftHandSideExpression", "SuperCall", "ImportCall":
		if child_index == 0 { return "function" }
		if child_index == 1 { return "arguments" }
	case "member_expression", "MemberExpression":
		if child_index == 0 { return "object" }
		if child_index == 1 { return "property" }
	}
	return ""
}

// capture_to_json converts a single capture to JSON struct
capture_to_json :: proc(c: ^memo.Capture, subject: string, names: map[int]string, opts: ParseOptions, parent_rule: string = "", child_index: int = -1) -> CaptureJSON {
	if c == nil {
		return {}
	}
	
	// Collapse single-child chains with same span (same as visual tree)
	node := c
	for {
		children := collect_children(node)
		if len(children) != 1 {
			break
		}
		child := children[0]
		if memo.capture_start(child) != memo.capture_start(node) || memo.capture_end(child) != memo.capture_end(node) {
			break
		}
		node = child
	}
	
	start := memo.capture_start(node)
	end := memo.capture_end(node)
	
	result := CaptureJSON{
		Start = start,
		End = end,
		Length = end - start,
	}
	
	// Add rule name
	name, has_name := names[int(node.id)]
	if has_name {
		// Convert to tree-sitter compatible name if requested
		if opts.treesitter {
			result.Rule = get_treesitter_name(name)
		} else {
			result.Rule = name
		}
	} else {
		result.Rule = fmt.tprintf("capture_%d", node.id)
	}
	
	// Add field name if applicable (based on parent rule and child index)
	if parent_rule != "" && child_index >= 0 {
		field := get_field_name(parent_rule, child_index)
		if field != "" {
			result.FieldName = field
		}
	}
	
	// Add source snippet unless --no-code
	if !opts.no_code && start >= 0 && end <= len(subject) && start < end {
		raw := subject[start:end]
		// Truncate very long snippets for JSON
		if len(raw) > 200 {
			raw = fmt.tprintf("%s...", raw[:197])
		}
		result.Snippet = raw
	}
	
	// Add children recursively (passing current rule for their field names)
	children := collect_children(node)
	if len(children) > 0 {
		child_array := make([dynamic]CaptureJSON)
		for child, idx in children {
			append(&child_array, capture_to_json(child, subject, names, opts, result.Rule, idx))
		}
		result.Children = child_array[:]
	}
	
	return result
}

// print_captures prints the capture tree as an indented visualization.
// When --treesitter is enabled, uses the transformed tree-sitter structure.
print_captures :: proc(root: ^memo.Capture, subject: string, names: map[int]string, opts: ParseOptions) {
	if root == nil {
		return
	}

	// Print simple title without borders
	fmt.println("")
	if opts.treesitter {
		fmt.println("=== TREE-SITTER COMPATIBLE STRUCTURE ===")
	} else {
		fmt.println("=== PEGASUS PARSE TREE ===")
	}
	fmt.println("")
	
	// When using tree-sitter mode, transform and print the tree-sitter structure
	if opts.treesitter {
		ts_root := transform_to_treesitter(root, subject, names)
		print_treesitter_node(ts_root, subject, "", true, opts)
	} else {
		// Original PEG structure
		children := collect_children(root)
		for child, i in children {
			last := i == len(children) - 1
			print_node(child, subject, "", last, names, opts)
		}
	}
	
	fmt.println("")
}

// print_treesitter_node prints a TreeSitterNode in visual tree format
print_treesitter_node :: proc(node: TreeSitterNode, subject: string, prefix: string, last: bool, opts: ParseOptions) {
	if node.rule == "" {
		return
	}
	
	connector := last ? "└─ " : "├─ "
	
	// Build label with field name if present
	label := node.rule
	if node.field != "" {
		label = fmt.tprintf("%s: %s", node.field, node.rule)
	}
	
	// Format position info
	pos_info := fmt.tprintf("[%d,%d] - [%d,%d]", node.start[0], node.start[1], node.end[0], node.end[1])
	
	// Extract source snippet unless --no-code
	text := ""
	if !opts.no_code {
		start_off := line_col_to_offset(subject, node.start)
		end_off := line_col_to_offset(subject, node.end)
		if start_off >= 0 && end_off <= len(subject) && start_off < end_off {
			raw := subject[start_off:end_off]
			// Clean up display
			display_raw := strings.trim_space(raw)
			display_raw, _ = strings.replace_all(display_raw, "\n", "\\n")
			display_raw, _ = strings.replace_all(display_raw, "\t", "\\t")
			
			if len(display_raw) > 50 {
				text = fmt.tprintf("  → \"%.47s...\"", display_raw[:47])
			} else if len(display_raw) > 0 {
				text = fmt.tprintf("  → \"%s\"", display_raw)
			}
		}
	}
	
	// Print node
	if len(text) > 0 {
		fmt.printfln("%s%s%s %s%s", prefix, connector, label, pos_info, text)
	} else {
		fmt.printfln("%s%s%s %s", prefix, connector, label, pos_info)
	}
	
	// Recurse into children
	child_prefix := last ? fmt.tprintf("%s   ", prefix) : fmt.tprintf("%s│  ", prefix)
	for child, i in node.children {
		child_last := i == len(node.children) - 1
		print_treesitter_node(child, subject, child_prefix, child_last, opts)
	}
}

// line_col_to_offset converts [line, col] position to byte offset
line_col_to_offset :: proc(subject: string, pos: PositionJSON) -> int {
	line := pos[0]
	col := pos[1]
	offset := 0
	current_line := 0
	current_col := 0
	
	for i := 0; i < len(subject); i += 1 {
		if current_line == line && current_col == col {
			return offset
		}
		if subject[i] == '\n' {
			current_line += 1
			current_col = 0
		} else {
			current_col += 1
		}
		offset += 1
	}
	
	return offset
}

// print_node recursively prints a capture node with tree-drawing characters.
// Updated to support --no-code option and cleaner formatting.
print_node :: proc(c: ^memo.Capture, subject: string, prefix: string, last: bool, names: map[int]string, opts: ParseOptions) {
	if c == nil {
		return
	}

	// Collapse single-child chains with the same span
	node := c
	for {
		children := collect_children(node)
		if len(children) != 1 {
			break
		}
		child := children[0]
		if memo.capture_start(child) != memo.capture_start(node) || memo.capture_end(child) != memo.capture_end(node) {
			break
		}
		node = child
	}

	connector := last ? "└─ " : "├─ "
	start := memo.capture_start(node)
	end := memo.capture_end(node)

	// Look up rule name for this capture ID
	label := ""
	name, has_name := names[int(node.id)]
	if has_name {
		// Convert to tree-sitter compatible name if requested
		if opts.treesitter {
			label = get_treesitter_name(name)
		} else {
			label = fmt.tprintf("%s", name)
		}
	} else {
		label = fmt.tprintf("capture_%d", node.id)
	}

	// Format position info
	pos_info := fmt.tprintf("[%d:%d]", start, end)
	
	// Extract matched text only if not --no-code
	text := ""
	if !opts.no_code && start >= 0 && end <= len(subject) && start < end {
		raw := subject[start:end]
		// Clean up display: normalize whitespace and truncate
		display_raw := strings.trim_space(raw)
		display_raw, _ = strings.replace_all(display_raw, "\n", "\\n")
		display_raw, _ = strings.replace_all(display_raw, "\t", "\\t")
		
		if len(display_raw) > 50 {
			text = fmt.tprintf("  → \"%.47s...\"", display_raw[:47])
		} else if len(display_raw) > 0 {
			text = fmt.tprintf("  → \"%s\"", display_raw)
		}
	}

	// Print node with consistent formatting
	if len(text) > 0 {
		fmt.printfln("%s%s%s %s%s", prefix, connector, label, pos_info, text)
	} else {
		fmt.printfln("%s%s%s %s", prefix, connector, label, pos_info)
	}

	// Recurse into children
	children := collect_children(node)
	child_prefix := last ? fmt.tprintf("%s   ", prefix) : fmt.tprintf("%s│  ", prefix)
	for child, i in children {
		child_last := i == len(children) - 1
		print_node(child, subject, child_prefix, child_last, names, opts)
	}
}

// print_help displays CLI usage information
// Updated to include new flags
print_help :: proc() {
	term_width := get_terminal_width()
	if term_width < 20 {
		term_width = 80
	}
	
	content_lines := []ContentLine{
		{true, fmt.tprintf("PEGASUS CLI v%s", VERSION)},
		{false, ""},
		{true, "USAGE:"},
		{false, "  pegasus <file> [flags]                          Parse file"},
		{false, "  pegasus parse <file> [grammar.peg] [flags]    Parse file"},
		{false, "  pegasus version                                   Show version"},
		{false, "  pegasus help                                    Show this help"},
		{false, ""},
		{true, "FLAGS:"},
		{false, "  --json, -j          Output results as JSON"},
		{false, "  --tree, -t          Show only the capture tree"},
		{false, "  --no-code, -nc      Hide source code in tree output"},
		{false, "  --treesitter, -ts   Use tree-sitter compatible node names"},
		{false, ""},
		{true, "AUTO-DETECTED GRAMMARS:"},
		{false, "  .js, .mjs, .cjs, .jsx    → JavaScript (ES2025)"},
		{false, "  .json                     → JSON"},
		{false, "  .peg, .pegasus           → PEG Grammar"},
		{false, "  .xml, .html, .htm        → XML/HTML"},
		{false, "  .txt                     → Plain text"},
		{false, ""},
		{true, "EXAMPLES:"},
		{false, "  pegasus app.js --json"},
		{false, "  pegasus parse data.json --tree"},
		{false, "  pegasus parse script.peg --no-code"},
		{false, "  pegasus parse custom.txt mygrammar.peg --json --no-code"},
		{false, "  pegasus app.js --json --treesitter"},
		{false, "  pegasus parse file.js --tree --treesitter"},
	}
	
	max_content_width := 0
	for line in content_lines {
		if len(line.text) > max_content_width {
			max_content_width = len(line.text)
		}
	}
	
	box_min_width := max_content_width + 8
	use_compact := box_min_width > term_width || term_width < 60
	
	if use_compact {
		print_help_compact(content_lines, term_width)
	} else {
		box_width := max_content_width + 4
		print_help_boxed(content_lines, box_width)
	}
}

ContentLine :: struct {
	is_header: bool,
	text: string,
}

get_terminal_width :: proc() -> int {
	cols := os.get_env_alloc("COLUMNS", context.allocator)
	if cols != "" {
		w, ok := strconv.parse_int(cols)
		if ok && w > 0 {
			return w
		}
	}
	return 80
}

print_help_compact :: proc(lines: []ContentLine, max_width: int) {
	fmt.println()
	for line in lines {
		text := line.text
		if text == "" {
			fmt.println()
			continue
		}
		
		if line.is_header {
			if len(text) > max_width {
				fmt.println(text[:max_width-3], "...")
			} else {
				if len(text) < max_width - 4 {
					pad := (max_width - len(text)) / 2
					for i in 0..<pad { fmt.print(" ") }
				}
				fmt.println(text)
			}
			continue
		}
		
		if strings.contains(text, "  → ") {
			parts := strings.split(text, "  → ")
			if len(parts) == 2 {
				ext_part := strings.trim_left_space(parts[0])
				desc := parts[1]
				combined := fmt.tprintf("%s → %s", ext_part, desc)
				
				if len(combined) > max_width {
					fmt.println(ext_part, " →")
					if len(desc) > max_width - 4 {
						fmt.println("    ", desc[:max_width-8], "...")
					} else {
						fmt.println("    ", desc)
					}
				} else {
					fmt.println(combined)
				}
				continue
			}
		}
		
		if strings.contains(text, "    ") {
			idx := strings.index(text, "    ")
			if idx > 0 {
				cmd := text[:idx]
				desc := strings.trim_left_space(text[idx:])
				
				if len(text) > max_width {
					fmt.println(cmd)
					if len(desc) > max_width - 2 {
						fmt.println("  ", desc[:max_width-5], "...")
					} else {
						fmt.println("  ", desc)
					}
				} else {
					fmt.println(text)
				}
				continue
			}
		}
		
		if len(text) > max_width {
			fmt.println(text[:max_width-3], "...")
		} else {
			fmt.println(text)
		}
	}
	fmt.println()
}

print_help_boxed :: proc(lines: []ContentLine, inner_width: int) {
	print_border :: proc(left, fill, right: rune, width: int) {
		fmt.print(left)
		for i in 0..<width {
			fmt.print(fill)
		}
		fmt.println(right)
	}
	
	print_line :: proc(content: string, width: int, is_header: bool) {
		fmt.print("║ ")
		if is_header && len(content) < width {
			padding := width - len(content)
			left := padding / 2
			right := padding - left
			for i in 0..<left { fmt.print(" ") }
			fmt.print(content)
			for i in 0..<right { fmt.print(" ") }
		} else {
			fmt.print(content)
			remaining := width - len(content)
			if remaining > 0 {
				for i in 0..<remaining { fmt.print(" ") }
			}
		}
		fmt.println(" ║")
	}
	
	fmt.println()
	print_border('╔', '═', '╗', inner_width + 2)
	
	for line in lines {
		if line.text == "" {
			fmt.print("║")
			for i in 0..<inner_width + 2 { fmt.print(" ") }
			fmt.println("║")
		} else if line.is_header {
			print_line(line.text, inner_width, true)
		} else {
			print_line(line.text, inner_width, false)
		}
	}
	
	print_border('╚', '═', '╝', inner_width + 2)
	fmt.println()
}
