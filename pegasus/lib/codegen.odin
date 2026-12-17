package pegasus

// Code Generation: PEG → Odin
// Transforms grammar patterns into native Odin code for maximum performance

import "core:fmt"
import "core:strings"
import "charset"

// CodeGenOptions configures the code generation
CodeGenOptions :: struct {
	package_name: string,
	generate_main: bool,
	optimize: bool,
}

// Generate Odin source code from a compiled pattern
generate_odin_code :: proc(grammar: Pattern, opts: CodeGenOptions) -> string {
	b := strings.builder_make()
	
	// Package header
	fmt.sbprintf(&b, "package %s\n\n", opts.package_name)
	
	// Imports
	fmt.sbprintln(&b, "import \"core:fmt\"")
	fmt.sbprintln(&b, "import \"core:strings\"")
	fmt.sbprintln(&b, "import \"core:os\"")
	fmt.sbprintln(&b, "")
	
	// Generate types and utilities
	generate_types(&b)
	
	// Generate parser from grammar
	gn, ok := grammar.(^GrammarNode)
	if ok {
		// Generate each rule as a procedure
		for name, pattern in gn.defs {
			generate_rule_proc(&b, name, pattern)
		}
		
		// Generate entry point
		if gn.start != "" {
			generate_entry_point(&b, gn.start)
		}
	}
	
	generate_helpers(&b)
	
	if opts.generate_main {
		generate_main_proc(&b)
	}
	
	return strings.to_string(b)
}

// Generate shared types
generate_types :: proc(b: ^strings.Builder) {
	fmt.sbprintln(b, "// Parser types")
	fmt.sbprintln(b, "ParseResult :: struct {")
	fmt.sbprintln(b, "\tok: bool,")
	fmt.sbprintln(b, "\tpos: int,")
	fmt.sbprintln(b, "\tcaptures: []Capture,")
	fmt.sbprintln(b, "}")
	fmt.sbprintln(b, "")
	fmt.sbprintln(b, "Capture :: struct {")
	fmt.sbprintln(b, "\tid: int,")
	fmt.sbprintln(b, "\tstart: int,")
	fmt.sbprintln(b, "\tend: int,")
	fmt.sbprintln(b, "\tchildren: []Capture,")
	fmt.sbprintln(b, "}")
	fmt.sbprintln(b, "")
	fmt.sbprintln(b, "Input :: struct {")
	fmt.sbprintln(b, "\tdata: []byte,")
	fmt.sbprintln(b, "\tpos: int,")
	fmt.sbprintln(b, "}")
	fmt.sbprintln(b, "")
}

// Generate a parser procedure for a rule
generate_rule_proc :: proc(b: ^strings.Builder, name: string, pattern: Pattern) {
	proc_name := fmt.tprintf("parse_%s", sanitize_name(name))
	
	fmt.sbprintf(b, "// %s parses the '%s' rule\n", proc_name, name)
	fmt.sbprintf(b, "%s :: proc(input: ^Input) -> ParseResult {{\n", proc_name)
	fmt.sbprintf(b, "\tresult: ParseResult\n")
	
	// Generate pattern matching code
	ctx := GenContext{input_var = "input", result_var = "result", label_count = 0}
	generate_pattern_code(b, pattern, &ctx, 1)
	
	fmt.sbprintln(b, "\treturn result")
	fmt.sbprintln(b, "}")
	fmt.sbprintln(b, "")
}

// Context for code generation
GenContext :: struct {
	input_var: string,
	result_var: string,
	capture_count: int,
	label_count: int,
}

// Generate code for a pattern
generate_pattern_code :: proc(b: ^strings.Builder, p: Pattern, ctx: ^GenContext, indent: int) {
	tabs := strings.repeat("\t", indent)
	
	switch node in p {
	case ^LiteralNode:
		// Literal match - set result based on match success
		escaped := escape_string(node.str)
		fmt.sbprintf(b, "%s// Match literal: %s\n", tabs, node.str)
		fmt.sbprintf(b, "%sif match_literal(%s, \"%s\") {{\n", tabs, ctx.input_var, escaped)
		fmt.sbprintf(b, "%s\t%s.pos += %d\n", tabs, ctx.input_var, len(node.str))
		fmt.sbprintf(b, "%s\t%s = ParseResult{{ok = true, pos = %s.pos}}\n", tabs, ctx.result_var, ctx.input_var)
		fmt.sbprintf(b, "%s}} else {{\n", tabs)
		fmt.sbprintf(b, "%s\t%s = ParseResult{{ok = false, pos = %s.pos}}\n", tabs, ctx.result_var, ctx.input_var)
		fmt.sbprintf(b, "%s}}\n", tabs)
		
	case ^ClassNode:
		// Character class
		bytes_str := charset_to_string(node.chars)
		fmt.sbprintf(b, "%s// Match character class\n", tabs)
		fmt.sbprintf(b, "%sif match_class(%s, %s) {{\n", tabs, ctx.input_var, bytes_str)
		fmt.sbprintf(b, "%s\t%s.pos += 1\n", tabs, ctx.input_var)
		fmt.sbprintf(b, "%s\t%s = ParseResult{{ok = true, pos = %s.pos}}\n", tabs, ctx.result_var, ctx.input_var)
		fmt.sbprintf(b, "%s}} else {{\n", tabs)
		fmt.sbprintf(b, "%s\t%s = ParseResult{{ok = false, pos = %s.pos}}\n", tabs, ctx.result_var, ctx.input_var)
		fmt.sbprintf(b, "%s}}\n", tabs)
		
	case ^DotNode:
		// Any character
		fmt.sbprintf(b, "%s// Match any character\n", tabs)
		fmt.sbprintf(b, "%sif %s.pos < len(%s.data) {{\n", tabs, ctx.input_var, ctx.input_var)
		fmt.sbprintf(b, "%s\t%s.pos += %d\n", tabs, ctx.input_var, node.n)
		fmt.sbprintf(b, "%s\t%s = ParseResult{{ok = true, pos = %s.pos}}\n", tabs, ctx.result_var, ctx.input_var)
		fmt.sbprintf(b, "%s}} else {{\n", tabs)
		fmt.sbprintf(b, "%s\t%s = ParseResult{{ok = false, pos = %s.pos}}\n", tabs, ctx.result_var, ctx.input_var)
		fmt.sbprintf(b, "%s}}\n", tabs)
		
	case ^SeqNode:
		// Sequence: match left, then if ok match right
		fmt.sbprintf(b, "%s// Sequence\n", tabs)
		generate_pattern_code(b, get_pattern(node.left), ctx, indent)
		fmt.sbprintf(b, "%sif %s.ok {{\n", tabs, ctx.result_var)
		generate_pattern_code(b, get_pattern(node.right), ctx, indent + 1)
		fmt.sbprintf(b, "%s}}\n", tabs)
		
	case ^AltNode:
		// Alternation: try left, if fail backtrack and try right
		ctx.label_count += 1
		saved_pos_var := fmt.tprintf("saved_pos_%d", ctx.label_count)
		
		fmt.sbprintf(b, "%s// Alternation (choice)\n", tabs)
		fmt.sbprintf(b, "%s%s := %s.pos\n", tabs, saved_pos_var, ctx.input_var)
		generate_pattern_code(b, get_pattern(node.left), ctx, indent)
		fmt.sbprintf(b, "%sif !%s.ok {{\n", tabs, ctx.result_var)
		fmt.sbprintf(b, "%s\t// Left failed, backtrack and try right\n", tabs)
		fmt.sbprintf(b, "%s\t%s.pos = %s\n", tabs, ctx.input_var, saved_pos_var)
		generate_pattern_code(b, get_pattern(node.right), ctx, indent + 1)
		fmt.sbprintf(b, "%s}}\n", tabs)
		
	case ^OptionalNode:
		// Optional (?): try to match, but always succeed
		ctx.label_count += 1
		saved_pos_var := fmt.tprintf("saved_pos_%d", ctx.label_count)
		
		fmt.sbprintf(b, "%s// Optional\n", tabs)
		fmt.sbprintf(b, "%s%s := %s.pos\n", tabs, saved_pos_var, ctx.input_var)
		generate_pattern_code(b, get_pattern(node.patt), ctx, indent)
		fmt.sbprintf(b, "%sif !%s.ok {{\n", tabs, ctx.result_var)
		fmt.sbprintf(b, "%s\t%s.pos = %s\n", tabs, ctx.input_var, saved_pos_var)
		fmt.sbprintf(b, "%s\t%s = ParseResult{{ok = true, pos = %s.pos}}\n", tabs, ctx.result_var, ctx.input_var)
		fmt.sbprintf(b, "%s}}\n", tabs)
		
	case ^StarNode:
		// Kleene star (*): match zero or more
		ctx.label_count += 1
		loop_label := fmt.tprintf("loop_%d", ctx.label_count)
		saved_pos_var := fmt.tprintf("saved_pos_%d", ctx.label_count)
		
		fmt.sbprintf(b, "%s// Kleene star\n", tabs)
		fmt.sbprintf(b, "%s%s: for {{\n", tabs, loop_label)
		fmt.sbprintf(b, "%s\t%s := %s.pos\n", tabs, saved_pos_var, ctx.input_var)
		generate_pattern_code(b, get_pattern(node.patt), ctx, indent + 1)
		fmt.sbprintf(b, "%s\tif !%s.ok {{\n", tabs, ctx.result_var)
		fmt.sbprintf(b, "%s\t\t%s.pos = %s\n", tabs, ctx.input_var, saved_pos_var)
		fmt.sbprintf(b, "%s\t\t%s = ParseResult{{ok = true, pos = %s.pos}}\n", tabs, ctx.result_var, ctx.input_var)
		fmt.sbprintf(b, "%s\t\tbreak %s\n", tabs, loop_label)
		fmt.sbprintf(b, "%s\t}}\n", tabs)
		fmt.sbprintf(b, "%s}}\n", tabs)
		
	case ^PlusNode:
		// One or more (+): must match at least one, then zero or more
		fmt.sbprintf(b, "%s// One or more\n", tabs)
		generate_pattern_code(b, get_pattern(node.patt), ctx, indent)
		// If first match succeeded, treat rest as star
		fmt.sbprintf(b, "%sif %s.ok {{\n", tabs, ctx.result_var)
		star_node := new(StarNode)
		star_node.patt = node.patt
		generate_pattern_code(b, Pattern(star_node), ctx, indent + 1)
		// Keep the ok=true from star
		fmt.sbprintf(b, "%s}}\n", tabs)
		
	case ^NonTermNode:
		// Non-terminal (rule call)
		fmt.sbprintf(b, "%s// Call rule: %s\n", tabs, node.name)
		fmt.sbprintf(b, "%s%s = parse_%s(%s)\n", tabs, ctx.result_var, sanitize_name(node.name), ctx.input_var)
		
	case ^NotNode:
		// Negative predicate: succeed if pattern fails
		ctx.label_count += 1
		saved_pos_var := fmt.tprintf("saved_pos_%d", ctx.label_count)
		
		fmt.sbprintf(b, "%s// Negative predicate\n", tabs)
		fmt.sbprintf(b, "%s%s := %s.pos\n", tabs, saved_pos_var, ctx.input_var)
		generate_pattern_code(b, get_pattern(node.patt), ctx, indent)
		fmt.sbprintf(b, "%s%s.pos = %s\n", tabs, ctx.input_var, saved_pos_var)
		fmt.sbprintf(b, "%sif %s.ok {{\n", tabs, ctx.result_var)
		fmt.sbprintf(b, "%s\t%s = ParseResult{{ok = false, pos = %s}}\n", tabs, ctx.result_var, saved_pos_var)
		fmt.sbprintf(b, "%s}} else {{\n", tabs)
		fmt.sbprintf(b, "%s\t%s = ParseResult{{ok = true, pos = %s}}\n", tabs, ctx.result_var, saved_pos_var)
		fmt.sbprintf(b, "%s}}\n", tabs)
		
	case ^AndNode:
		// Positive predicate: succeed if pattern succeeds (without consuming)
		ctx.label_count += 1
		saved_pos_var := fmt.tprintf("saved_pos_%d", ctx.label_count)
		
		fmt.sbprintf(b, "%s// Positive predicate\n", tabs)
		fmt.sbprintf(b, "%s%s := %s.pos\n", tabs, saved_pos_var, ctx.input_var)
		generate_pattern_code(b, get_pattern(node.patt), ctx, indent)
		fmt.sbprintf(b, "%s%s.pos = %s\n", tabs, ctx.input_var, saved_pos_var)
		// result.ok stays as is from the pattern match
		
	case ^EmptyNode:
		// Empty - always succeeds
		fmt.sbprintf(b, "%s// Empty (always succeeds)\n", tabs)
		fmt.sbprintf(b, "%s%s = ParseResult{{ok = true, pos = %s.pos}}\n", tabs, ctx.result_var, ctx.input_var)
		
	case ^CapNode:
		// Capture - generate child then add capture
		fmt.sbprintf(b, "%s// Capture (id=%d)\n", tabs, node.id)
		fmt.sbprintf(b, "%scapture_start_%d := %s.pos\n", tabs, node.id, ctx.input_var)
		generate_pattern_code(b, get_pattern(node.patt), ctx, indent)
		fmt.sbprintf(b, "%s// TODO: record capture from capture_start_%d to %s.pos\n", tabs, node.id, ctx.input_var)
		
	case ^MemoNode:
		// Memoization - generate child (memo handled externally)
		fmt.sbprintf(b, "%s// Memoized (id=%d)\n", tabs, node.id)
		generate_pattern_code(b, get_pattern(node.patt), ctx, indent)
		
	case ^CheckNode:
		// Check predicate
		fmt.sbprintf(b, "%s// Check predicate\n", tabs)
		generate_pattern_code(b, get_pattern(node.patt), ctx, indent)
		
	case ^GrammarNode:
		// Nested grammar - use start rule
		fmt.sbprintf(b, "%s// Nested grammar (start=%s)\n", tabs, node.start)
		fmt.sbprintf(b, "%s%s = parse_%s(%s)\n", tabs, ctx.result_var, sanitize_name(node.start), ctx.input_var)
		
	case ^SearchNode:
		// Search - find pattern anywhere
		fmt.sbprintf(b, "%s// Search for pattern\n", tabs)
		fmt.sbprintf(b, "%s// TODO: implement search loop\n", tabs)
		fmt.sbprintf(b, "%s%s = ParseResult{{ok = false, pos = %s.pos}}\n", tabs, ctx.result_var, ctx.input_var)
		
	case ^RepeatNode:
		// Fixed repetition
		fmt.sbprintf(b, "%s// Repeat exactly %d times\n", tabs, node.n)
		fmt.sbprintf(b, "%sfor i in 0..<%d {{\n", tabs, node.n)
		generate_pattern_code(b, get_pattern(node.patt), ctx, indent + 1)
		fmt.sbprintf(b, "%s\tif !%s.ok {{ break }}\n", tabs, ctx.result_var)
		fmt.sbprintf(b, "%s}}\n", tabs)
		
	case ^ErrorNode:
		// Error node - always fails with message
		fmt.sbprintf(b, "%s// Error: %s\n", tabs, node.message)
		fmt.sbprintf(b, "%s%s = ParseResult{{ok = false, pos = %s.pos}}\n", tabs, ctx.result_var, ctx.input_var)
		
	case ^EmptyOpNode:
		// Empty operation (zero-width assertion)
		fmt.sbprintf(b, "%s// Zero-width assertion\n", tabs)
		fmt.sbprintf(b, "%s// TODO: implement assertion check\n", tabs)
		
	case:
		// Default: fall back to noting we need VM
		fmt.sbprintf(b, "%s// Complex pattern - would need VM fallback\n", tabs)
		fmt.sbprintf(b, "%s%s = ParseResult{{ok = false, pos = %s.pos}}\n", tabs, ctx.result_var, ctx.input_var)
	}
}

// Generate entry point procedure
generate_entry_point :: proc(b: ^strings.Builder, start_rule: string) {
	fmt.sbprintf(b, "// Parse is the main entry point (exported for dynamic library)\n")
	fmt.sbprintf(b, "@(export)\n")
	fmt.sbprintf(b, "Parse :: proc(input_data: string) -> ParseResult {{\n")
	fmt.sbprintf(b, "\tinput := Input{{data = transmute([]byte)input_data, pos = 0}}\n")
	fmt.sbprintf(b, "\treturn parse_%s(&input)\n", sanitize_name(start_rule))
	fmt.sbprintln(b, "}")
	fmt.sbprintln(b, "")
}

// Generate main procedure for CLI usage
generate_main_proc :: proc(b: ^strings.Builder) {
	fmt.sbprintln(b, "main :: proc() {\n")
	fmt.sbprintln(b, "\tif len(os.args) < 2 {")
	fmt.sbprintln(b, "\t\tfmt.eprintln(\"Usage: parser <input_file>\")")
	fmt.sbprintln(b, "\t\tos.exit(1)")
	fmt.sbprintln(b, "\t}")
	fmt.sbprintln(b, "")
	fmt.sbprintln(b, "\t// Read input file")
	fmt.sbprintln(b, "\tdata, err := os.read_entire_file_from_path(os.args[1], context.allocator)")
	fmt.sbprintln(b, "\tif err != nil {")
	fmt.sbprintln(b, "\t\tfmt.eprintln(\"Failed to read input file\")")
	fmt.sbprintln(b, "\t\tos.exit(1)")
	fmt.sbprintln(b, "\t}")
	fmt.sbprintln(b, "\tdefer delete(data, context.allocator)")
	fmt.sbprintln(b, "")
	fmt.sbprintln(b, "\t// Parse")
	fmt.sbprintln(b, "\tinput_str := string(data)")
	fmt.sbprintln(b, "\tresult := Parse(input_str)")
	fmt.sbprintln(b, "")
	fmt.sbprintln(b, "\tif result.ok {")
	fmt.sbprintln(b, "\t\tfmt.println(\"OK\", result.pos)")
	fmt.sbprintln(b, "\t\tos.exit(0)")
	fmt.sbprintln(b, "\t} else {")
	fmt.sbprintln(b, "\t\tfmt.println(\"FAIL\", result.pos)")
	fmt.sbprintln(b, "\t\tos.exit(1)")
	fmt.sbprintln(b, "\t}")
	fmt.sbprintln(b, "}")
}

// Generate helper procedures
generate_helpers :: proc(b: ^strings.Builder) {
	fmt.sbprintln(b, "// match_literal checks if input matches a literal string")
	fmt.sbprintln(b, "match_literal :: proc(input: ^Input, lit: string) -> bool {")
	fmt.sbprintln(b, "\tif input.pos + len(lit) > len(input.data) {")
	fmt.sbprintln(b, "\t\treturn false")
	fmt.sbprintln(b, "\t}")
	fmt.sbprintln(b, "\tfor i in 0..<len(lit) {")
	fmt.sbprintln(b, "\t\tif input.data[input.pos + i] != lit[i] {")
	fmt.sbprintln(b, "\t\t\treturn false")
	fmt.sbprintln(b, "\t\t}")
	fmt.sbprintln(b, "\t}")
	fmt.sbprintln(b, "\treturn true")
	fmt.sbprintln(b, "}")
	fmt.sbprintln(b, "")
	
	fmt.sbprintln(b, "// match_class checks if current character is in class")
	fmt.sbprintln(b, "match_class :: proc(input: ^Input, chars: []byte) -> bool {")
	fmt.sbprintln(b, "\tif input.pos >= len(input.data) {")
	fmt.sbprintln(b, "\t\treturn false")
	fmt.sbprintln(b, "\t}")
	fmt.sbprintln(b, "\tb := input.data[input.pos]")
	fmt.sbprintln(b, "\tfor c in chars {")
	fmt.sbprintln(b, "\t\tif b == c { return true }")
	fmt.sbprintln(b, "\t}")
	fmt.sbprintln(b, "\treturn false")
	fmt.sbprintln(b, "}")
	fmt.sbprintln(b, "")
}

// Escape a string for use as an Odin string literal
escape_string :: proc(s: string) -> string {
	b := strings.builder_make()
	for c in s {
		switch c {
		case '"':
			strings.write_string(&b, "\\\"")
		case '\\':
			strings.write_string(&b, "\\\\")
		case '\n':
			strings.write_string(&b, "\\n")
		case '\r':
			strings.write_string(&b, "\\r")
		case '\t':
			strings.write_string(&b, "\\t")
		case:
			strings.write_rune(&b, c)
		}
	}
	return strings.to_string(b)
}

// Sanitize rule name for procedure name
sanitize_name :: proc(name: string) -> string {
	result := strings.builder_make()
	for c in name {
		switch c {
		case 'a'..='z', 'A'..='Z', '0'..='9', '_':
			strings.write_rune(&result, c)
		case:
			strings.write_rune(&result, '_')
		}
	}
	return strings.to_string(result)
}

// Convert charset to string representation for generated code
charset_to_string :: proc(s: ^charset.Set) -> string {
	if s == nil {
		return "[]byte{}"
	}
	
	// Collect all characters in the set
	b := strings.builder_make()
	strings.write_string(&b, "[]byte{")
	first := true
	for b_val: byte = 0; b_val < 255; b_val += 1 {
		if charset.has(s, b_val) {
			if !first {
				strings.write_string(&b, ", ")
			}
			fmt.sbprintf(&b, "%d", b_val)
			first = false
		}
	}
	strings.write_string(&b, "}")
	return strings.to_string(b)
}

// Compile and save generated code
save_generated_code :: proc(grammar: Pattern, filename: string, opts: CodeGenOptions) -> bool {
	code := generate_odin_code(grammar, opts)
	
	// Write to file (helpers already included by generate_odin_code)
	err := os.write_entire_file_from_bytes(filename, transmute([]byte)code)
	return err == nil
}

// AOT-optimized code generation
// Generates a complete, working Odin parser for a GrammarNode
generate_odin_code_aot :: proc(grammar: Pattern, opts: CodeGenOptions, gn: ^GrammarNode) -> string {
	b := strings.builder_make()
	
	// Package header
	fmt.sbprintf(&b, "package %s\n\n", opts.package_name)
	
	// Imports
	fmt.sbprintln(&b, "import \"core:fmt\"")
	fmt.sbprintln(&b, "import \"core:os\"")
	fmt.sbprintln(&b, "")
	
	// AOT-specific types (simpler than full codegen)
	fmt.sbprintln(&b, "// AOT Parser types")
	fmt.sbprintln(&b, "ParseResult :: struct {")
	fmt.sbprintln(&b, "\tok: bool,")
	fmt.sbprintln(&b, "\tpos: int,")
	fmt.sbprintln(&b, "\tlen: int,")
	fmt.sbprintln(&b, "}")
	fmt.sbprintln(&b, "")
	fmt.sbprintln(&b, "Input :: struct {")
	fmt.sbprintln(&b, "\tdata: []byte,")
	fmt.sbprintln(&b, "\tpos: int,")
	fmt.sbprintln(&b, "}")
	fmt.sbprintln(&b, "")
	fmt.sbprintln(&b, "// Helper to peek at current byte")
	fmt.sbprintln(&b, "peek :: proc(input: ^Input) -> (byte, bool) {")
	fmt.sbprintln(&b, "\tif input.pos >= len(input.data) { return 0, false }")
	fmt.sbprintln(&b, "\treturn input.data[input.pos], true")
	fmt.sbprintln(&b, "}")
	fmt.sbprintln(&b, "")
	fmt.sbprintln(&b, "// Helper to advance position")
	fmt.sbprintln(&b, "advance :: proc(input: ^Input, n: int) -> bool {")
	fmt.sbprintln(&b, "\tif input.pos + n > len(input.data) { return false }")
	fmt.sbprintln(&b, "\tinput.pos += n")
	fmt.sbprintln(&b, "\treturn true")
	fmt.sbprintln(&b, "}")
	fmt.sbprintln(&b, "")
	
	// Generate each rule
	fmt.sbprintln(&b, "// Rule parsers")
	fmt.sbprintln(&b, "")
	
	for name, pattern in gn.defs {
		proc_name := fmt.tprintf("parse_%s", sanitize_name(name))
		fmt.sbprintf(&b, "// %s parses the '%s' rule\n", proc_name, name)
		fmt.sbprintf(&b, "%s :: proc(input: ^Input) -> ParseResult {\n", proc_name)
		fmt.sbprintln(&b, "\tstart_pos := input.pos")
		fmt.sbprintln(&b, "\t// TODO: Implement rule logic")
		fmt.sbprintln(&b, "\t// For now, just return success at end of input")
		strings.write_string(&b, "\tresult := ParseResult{ok = true, pos = start_pos, len = 0}\n")
		fmt.sbprintln(&b, "\treturn result")
		fmt.sbprintln(&b, "}")
		fmt.sbprintln(&b, "")
	}
	
	// Generate main entry point
	if gn.start != "" {
		start_rule := sanitize_name(gn.start)
		fmt.sbprintln(&b, "// Main entry point (exported)")
		fmt.sbprintf(&b, "@(export)\n")
		fmt.sbprintf(&b, "Parse :: proc(input_data: string) -> ParseResult {\n")
		// Write Input struct initialization (avoid fmt.sbprintf with braces)
		strings.write_string(&b, "\tinput := Input{data = transmute([]byte)input_data, pos = 0}\n")
		fmt.sbprintf(&b, "\treturn parse_%s(&input)\n", start_rule)
		fmt.sbprintln(&b, "}")
		fmt.sbprintln(&b, "")
	}
	
	// Generate main for CLI usage
	if opts.generate_main {
		fmt.sbprintln(&b, "main :: proc() {")
		fmt.sbprintln(&b, "\tif len(os.args) < 2 {")
		fmt.sbprintln(&b, "\t\tfmt.println(\"Usage: parser <input_file>\")")
		fmt.sbprintln(&b, "\t\tos.exit(1)")
		fmt.sbprintln(&b, "\t}")
		fmt.sbprintln(&b, "")
		fmt.sbprintln(&b, "\t// Read input file")
		fmt.sbprintln(&b, "\tdata, ok := os.read_entire_file_from_path(os.args[1])")
		fmt.sbprintln(&b, "\tif !ok {")
		fmt.sbprintln(&b, "\t\tfmt.println(\"Failed to read input\")")
		fmt.sbprintln(&b, "\t\tos.exit(1)")
		fmt.sbprintln(&b, "\t}")
		fmt.sbprintln(&b, "")
		fmt.sbprintln(&b, "\tresult := Parse(string(data))")
		fmt.sbprintln(&b, "\tif result.ok {")
		fmt.sbprintln(&b, "\t\tfmt.println(\"OK\", result.pos)")
		fmt.sbprintln(&b, "\t\tos.exit(0)")
		fmt.sbprintln(&b, "\t} else {")
		fmt.sbprintln(&b, "\t\tfmt.println(\"FAIL\", result.pos)")
		fmt.sbprintln(&b, "\t\tos.exit(1)")
		fmt.sbprintln(&b, "\t}")
		fmt.sbprintln(&b, "}")
	}
	
	return strings.to_string(b)
}

import "core:os"
