package pegasus

import "core:fmt"
import "core:strings"
import "charset"

// Counter for generating unique helper function names
alt_helper_counter: int

sanitize_v2 :: proc(name: string) -> string {
	b := strings.builder_make()
	for c in name {
		switch c {
		case 'a'..='z', 'A'..='Z', '0'..='9', '_':
			strings.write_rune(&b, c)
		case:
			strings.write_rune(&b, '_')
		}
	}
	return strings.to_string(b)
}

is_range_v2 :: proc(s: ^charset.Set, low, high: byte) -> bool {
	if s == nil { return false }
	for i := low; i <= high; i += 1 {
		if !charset.has(s, i) { return false }
	}
	return true
}

generate_odin_code_aot_v2_main :: proc(grammar: Pattern, opts: CodeGenOptions, gn: ^GrammarNode) -> string {
	b := strings.builder_make()
	
	// Reset helper counter for fresh generation
	alt_helper_counter = 0
	
	fmt.sbprintf(&b, "package %s\n\n", opts.package_name)
	fmt.sbprintf(&b, "import \"core:fmt\"\n")
	fmt.sbprintf(&b, "import \"core:os\"\n\n")
	
	fmt.sbprintf(&b, "Input :: struct {{\n")
	fmt.sbprintf(&b, "\tdata: []byte,\n")
	fmt.sbprintf(&b, "\tpos: int,\n")
	fmt.sbprintf(&b, "}\n\n")
	
	fmt.sbprintf(&b, "input_peek :: proc(input: ^Input) -> (byte, bool) {{\n")
	fmt.sbprintf(&b, "\tif input.pos >= len(input.data) {{ return 0, false }}\n")
	fmt.sbprintf(&b, "\treturn input.data[input.pos], true\n")
	fmt.sbprintf(&b, "}}\n\n")
	
	// Helper function for word boundary detection
	fmt.sbprintf(&b, "is_word_char_for_boundary :: proc(c: byte) -> bool {{\n")
	fmt.sbprintf(&b, "\treturn (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_'\n")
	fmt.sbprintf(&b, "}}\n\n")
	
	for name, patt in gn.defs {
		generate_rule_v2(&b, name, patt)
	}
	
	if opts.generate_main {
		generate_main_v2(&b, gn)
	}
	
	return strings.to_string(b)
}

generate_rule_v2 :: proc(b: ^strings.Builder, name: string, patt: Pattern) {
	fmt.sbprintf(b, "parse_%s :: proc(input: ^Input) -> (ok: bool, end_pos: int) {{\n", sanitize_v2(name))
	fmt.sbprintf(b, "\tstart_pos := input.pos\n")
	fmt.sbprintf(b, "\tok = true  // Default to success\n")
	success_var := generate_pattern_v2(b, patt, 1, "ok")
	if success_var != "true" && success_var != "ok" {
		fmt.sbprintf(b, "\tok = %s\n", success_var)
	}
	fmt.sbprintf(b, "\treturn ok, input.pos\n")
	fmt.sbprintf(b, "}}\n\n")
}

// generate_pattern_v2 generates pattern matching code and returns the variable name
// that holds the success status (either "true" or a variable like "alt_ok_0")
generate_pattern_v2 :: proc(b: ^strings.Builder, patt: Pattern, indent: int, result_var: string) -> string {
	tabs := strings.repeat("\t", indent)
	defer delete(tabs)
	
	switch node in patt {
	case ^LiteralNode:
		for i in 0..<len(node.str) {
			c := node.str[i]
			fmt.sbprintf(b, "%sif c, char_ok := input_peek(input); !char_ok || c != %d {{\n", tabs, int(c))
			fmt.sbprintf(b, "%s\t%s = false; input.pos = start_pos; return\n", tabs, result_var)
			fmt.sbprintf(b, "%s}}\n", tabs)
			fmt.sbprintf(b, "%sinput.pos += 1\n", tabs)
		}
		return "true"
		
	case ^ClassNode:
		if node.chars != nil && charset.size(node.chars) > 0 {
			class_ok_var := fmt.tprintf("class_ok_%d", alt_helper_counter)
			alt_helper_counter += 1
			fmt.sbprintf(b, "%s%s := false\n", tabs, class_ok_var)
			
			if is_range_v2(node.chars, '0', '9') {
				fmt.sbprintf(b, "%sif c, char_ok := input_peek(input); char_ok && c >= '0' && c <= '9' {{\n", tabs)
				fmt.sbprintf(b, "%s\t%s = true\n", tabs, class_ok_var)
				fmt.sbprintf(b, "%s\tinput.pos += 1\n", tabs)
				fmt.sbprintf(b, "%s}}\n", tabs)
			} else if is_range_v2(node.chars, 'a', 'z') {
				fmt.sbprintf(b, "%sif c, char_ok := input_peek(input); char_ok && c >= 'a' && c <= 'z' {{\n", tabs)
				fmt.sbprintf(b, "%s\t%s = true\n", tabs, class_ok_var)
				fmt.sbprintf(b, "%s\tinput.pos += 1\n", tabs)
				fmt.sbprintf(b, "%s}}\n", tabs)
			} else {
				// For other character classes, inline the check
				fmt.sbprintf(b, "%sif c, char_ok := input_peek(input); char_ok", tabs)
				chars := make([dynamic]byte, 0, 256)
				for i := 0; i < 256; i += 1 {
					if charset.has(node.chars, byte(i)) {
						append(&chars, byte(i))
					}
				}
				if len(chars) > 0 {
					fmt.sbprintf(b, " && (")
					for i := 0; i < len(chars); i += 1 {
						if i > 0 { fmt.sbprintf(b, " || ") }
						fmt.sbprintf(b, "c == %d", chars[i])
					}
					fmt.sbprintf(b, ")")
				}
				fmt.sbprintf(b, " {{\n")
				fmt.sbprintf(b, "%s\t%s = true\n", tabs, class_ok_var)
				fmt.sbprintf(b, "%s\tinput.pos += 1\n", tabs)
				fmt.sbprintf(b, "%s}}\n", tabs)
				delete(chars)
			}
			
			// Copy class result to parent result var
			fmt.sbprintf(b, "%s%s = %s\n", tabs, result_var, class_ok_var)
			return class_ok_var
		}
		return "true"
		
	case ^SeqNode:
		// Sequence: both left AND right must succeed
		// If right fails after left succeeded, we must restore position
		helper_id := alt_helper_counter
		alt_helper_counter += 1
		seq_ok_var := fmt.tprintf("seq_ok_%d", helper_id)
		
		fmt.sbprintf(b, "%sseq_pos_%d := input.pos\n", tabs, helper_id)
		fmt.sbprintf(b, "%s%s := false\n", tabs, seq_ok_var)
		
		left_ok := generate_pattern_v2(b, get_pattern(node.left), indent, seq_ok_var)
		if left_ok == "true" {
			fmt.sbprintf(b, "%s%s = true\n", tabs, seq_ok_var)
		} else if left_ok != seq_ok_var {
			fmt.sbprintf(b, "%s%s = %s\n", tabs, seq_ok_var, left_ok)
		}
		
		// If left failed, sequence fails (position already at start)
		fmt.sbprintf(b, "%sif !%s {{ %s = false; input.pos = seq_pos_%d; return }}\n", tabs, seq_ok_var, result_var, helper_id)
		
		// Reset for right side
		fmt.sbprintf(b, "%s%s = false\n", tabs, seq_ok_var)
		
		right_ok := generate_pattern_v2(b, get_pattern(node.right), indent, seq_ok_var)
		if right_ok == "true" {
			fmt.sbprintf(b, "%s%s = true\n", tabs, seq_ok_var)
		} else if right_ok != seq_ok_var {
			fmt.sbprintf(b, "%s%s = %s\n", tabs, seq_ok_var, right_ok)
		}
		
		// If right failed, sequence fails and restore position
		fmt.sbprintf(b, "%sif !%s {{ %s = false; input.pos = seq_pos_%d; return }}\n", tabs, seq_ok_var, result_var, helper_id)
		
		// Both succeeded
		return "true"
		
	case ^AltNode:
		// Alternative: left OR right with proper PEG commit semantics
		// In PEG, if an alternative consumes input and then fails, it's a commit
		// We don't try other alternatives after a commit failure
		helper_id := alt_helper_counter
		alt_helper_counter += 1
		alt_ok_var := fmt.tprintf("alt_ok_%d", helper_id)
		
		fmt.sbprintf(b, "%s%s := false\n", tabs, alt_ok_var)
		fmt.sbprintf(b, "%schoice_pos_%d := input.pos\n", tabs, helper_id)
		
		// Try left alternative
		fmt.sbprintf(b, "%s// Try first alternative\n", tabs)
		left_ok := generate_pattern_v2(b, get_pattern(node.left), indent, alt_ok_var)
		if left_ok == "true" {
			// If left always succeeds, mark as matched
			fmt.sbprintf(b, "%s%s = true\n", tabs, alt_ok_var)
		} else if left_ok == alt_ok_var {
			// Left may succeed or fail, check the result
			// Need to track if left consumed input before failing
			fmt.sbprintf(b, "%sif !%s {{\n", tabs, alt_ok_var)
			fmt.sbprintf(b, "%s\t// Check if left consumed input (commit)\n", tabs)
			fmt.sbprintf(b, "%s\tif input.pos > choice_pos_%d {{\n", tabs, helper_id)
			fmt.sbprintf(b, "%s\t\t// Left consumed input and failed - commit, don't try right\n", tabs)
			fmt.sbprintf(b, "%s\t\t%s = false; return  // Don't restore - caller will detect consumption\n", tabs, result_var)
			fmt.sbprintf(b, "%s\t}}\n", tabs)
			// Left failed without consuming - backtrack and try right
			fmt.sbprintf(b, "%s\t// Try second alternative\n", tabs)
			fmt.sbprintf(b, "%s\tinput.pos = choice_pos_%d\n", tabs, helper_id)
			right_ok := generate_pattern_v2(b, get_pattern(node.right), indent+2, alt_ok_var)
			if right_ok == "true" {
				fmt.sbprintf(b, "%s\t%s = true\n", tabs, alt_ok_var)
			} else if right_ok == alt_ok_var {
				// Right may succeed or fail
				fmt.sbprintf(b, "%s\tif !%s {{ %s = false; input.pos = start_pos; return }}\n", tabs, alt_ok_var, result_var)
			} else {
				fmt.sbprintf(b, "%s\t%s = %s\n", tabs, alt_ok_var, right_ok)
				fmt.sbprintf(b, "%s\tif !%s {{ %s = false; input.pos = start_pos; return }}\n", tabs, alt_ok_var, result_var)
			}
			fmt.sbprintf(b, "%s}}\n", tabs)
		} else {
			// Left returned some other variable
			fmt.sbprintf(b, "%s%s = %s\n", tabs, alt_ok_var, left_ok)
			fmt.sbprintf(b, "%sif !%s {{\n", tabs, alt_ok_var)
			fmt.sbprintf(b, "%s\t// Check if left consumed input (commit)\n", tabs)
			fmt.sbprintf(b, "%s\tif input.pos > choice_pos_%d {{\n", tabs, helper_id)
			fmt.sbprintf(b, "%s\t\t// Left consumed input and failed - commit, don't try right\n", tabs)
			fmt.sbprintf(b, "%s\t\t%s = false; return  // Don't restore - caller will detect consumption\n", tabs, result_var)
			fmt.sbprintf(b, "%s\t}}\n", tabs)
			// Left failed without consuming - backtrack and try right
			fmt.sbprintf(b, "%s\tinput.pos = choice_pos_%d\n", tabs, helper_id)
			fmt.sbprintf(b, "%s\t// Try second alternative\n", tabs)
			right_ok := generate_pattern_v2(b, get_pattern(node.right), indent+1, alt_ok_var)
			if right_ok == "true" {
				fmt.sbprintf(b, "%s\t%s = true\n", tabs, alt_ok_var)
			} else {
				fmt.sbprintf(b, "%s\t%s = %s\n", tabs, alt_ok_var, right_ok)
			}
			fmt.sbprintf(b, "%s\tif !%s {{ %s = false; input.pos = start_pos; return }}\n", tabs, alt_ok_var, result_var)
			fmt.sbprintf(b, "%s}}\n", tabs)
		}
		
		// Set the final result
		fmt.sbprintf(b, "%s%s = %s\n", tabs, result_var, alt_ok_var)
		return alt_ok_var
		
	case ^StarNode:
		// Zero or more: in PEG, star succeeds if the inner pattern fails immediately
		// But if inner fails after consuming input, the whole star fails
		helper_id := alt_helper_counter
		alt_helper_counter += 1
		loop_ok_var := fmt.tprintf("star_ok_%d", helper_id)
		
		fmt.sbprintf(b, "%s// Zero or more\n", tabs)
		fmt.sbprintf(b, "%s%s := false\n", tabs, loop_ok_var)
		fmt.sbprintf(b, "%sfor {{\n", tabs)
		fmt.sbprintf(b, "%s\tloop_pos_%d := input.pos\n", tabs, helper_id)
		loop_ok := generate_pattern_v2(b, get_pattern(node.patt), indent+1, loop_ok_var)
		if loop_ok == "true" {
			// Pattern always succeeds - check for progress to avoid infinite loop
			fmt.sbprintf(b, "%s\tif input.pos == loop_pos_%d {{ break }}\n", tabs, helper_id)
		} else if loop_ok == loop_ok_var {
			// Pattern may succeed or fail - check result
			// If it failed immediately (no progress), break (star succeeds)
			// If it failed after consuming, that's an error
			fmt.sbprintf(b, "%s\tif !%s {{\n", tabs, loop_ok_var)
			fmt.sbprintf(b, "%s\t\tif input.pos > loop_pos_%d {{\n", tabs, helper_id)
			fmt.sbprintf(b, "%s\t\t\t// Failed after consuming input - star fails\n", tabs)
			fmt.sbprintf(b, "%s\t\t\t%s = false; input.pos = start_pos; return\n", tabs, result_var)
			fmt.sbprintf(b, "%s\t\t}}\n", tabs)
			fmt.sbprintf(b, "%s\t\t// Failed immediately - star succeeds\n", tabs)
			fmt.sbprintf(b, "%s\t\tinput.pos = loop_pos_%d\n", tabs, helper_id)
			fmt.sbprintf(b, "%s\t\tbreak\n", tabs)
			fmt.sbprintf(b, "%s\t}}\n", tabs)
		} else {
			// Inner returned some other variable - check it
			fmt.sbprintf(b, "%s\tif !%s {{\n", tabs, loop_ok)
			fmt.sbprintf(b, "%s\t\tif input.pos > loop_pos_%d {{\n", tabs, helper_id)
			fmt.sbprintf(b, "%s\t\t\t// Failed after consuming input - star fails\n", tabs)
			fmt.sbprintf(b, "%s\t\t\t%s = false; input.pos = start_pos; return\n", tabs, result_var)
			fmt.sbprintf(b, "%s\t\t}}\n", tabs)
			fmt.sbprintf(b, "%s\t\t// Failed immediately - star succeeds\n", tabs)
			fmt.sbprintf(b, "%s\t\tinput.pos = loop_pos_%d\n", tabs, helper_id)
			fmt.sbprintf(b, "%s\t\tbreak\n", tabs)
			fmt.sbprintf(b, "%s\t}}\n", tabs)
		}
		fmt.sbprintf(b, "%s}}\n", tabs)
		// Star succeeds (either matched some or zero)
		return "true"
		
	case ^PlusNode:
		// One or more: first match is required
		helper_id := alt_helper_counter
		alt_helper_counter += 1
		plus_ok_var := fmt.tprintf("plus_ok_%d", helper_id)
		
		fmt.sbprintf(b, "%s// One or more\n", tabs)
		fmt.sbprintf(b, "%s%s := false\n", tabs, plus_ok_var)
		first_ok := generate_pattern_v2(b, get_pattern(node.patt), indent, plus_ok_var)
		if first_ok == "true" {
			fmt.sbprintf(b, "%s%s = true\n", tabs, plus_ok_var)
		}
		fmt.sbprintf(b, "%sif !%s {{ %s = false; input.pos = start_pos; return }}\n", tabs, plus_ok_var, result_var)
		
		// Then loop for more
		fmt.sbprintf(b, "%sfor {{\n", tabs)
		fmt.sbprintf(b, "%s\tloop_pos_%d := input.pos\n", tabs, helper_id)
		loop_ok := generate_pattern_v2(b, get_pattern(node.patt), indent+1, plus_ok_var)
		if loop_ok == "true" {
			fmt.sbprintf(b, "%s\tif input.pos == loop_pos_%d {{ break }}\n", tabs, helper_id)
		} else {
			fmt.sbprintf(b, "%s\tif !%s {{ input.pos = loop_pos_%d; break }}\n", tabs, loop_ok, helper_id)
		}
		fmt.sbprintf(b, "%s}}\n", tabs)
		return "true"
		
	case ^OptionalNode:
		// Optional: try to match but always succeed
		helper_id := alt_helper_counter
		alt_helper_counter += 1
		opt_ok_var := fmt.tprintf("opt_ok_%d", helper_id)
		
		fmt.sbprintf(b, "%s%s := false\n", tabs, opt_ok_var)
		fmt.sbprintf(b, "%sopt_pos_%d := input.pos\n", tabs, helper_id)
		opt_ok := generate_pattern_v2(b, get_pattern(node.patt), indent, opt_ok_var)
		if opt_ok == "true" {
			// Inner always succeeds, mark as matched
			fmt.sbprintf(b, "%s%s = true\n", tabs, opt_ok_var)
		} else if opt_ok != opt_ok_var {
			// Copy result from inner
			fmt.sbprintf(b, "%s%s = %s\n", tabs, opt_ok_var, opt_ok)
		}
		// If match failed, restore position
		fmt.sbprintf(b, "%sif !%s {{ input.pos = opt_pos_%d }}\n", tabs, opt_ok_var, helper_id)
		// Optional always succeeds
		return "true"
		
	case ^NonTermNode:
		fmt.sbprintf(b, "%sif nt_ok, _ := parse_%s(input); !nt_ok {{\n", tabs, sanitize_v2(node.name))
		fmt.sbprintf(b, "%s\t%s = false; input.pos = start_pos; return\n", tabs, result_var)
		fmt.sbprintf(b, "%s}}\n", tabs)
		return "true"
		
	case ^DotNode:
		// Dot matches any single character
		// On failure: don't reset position, just set result and return
		fmt.sbprintf(b, "%sif _, char_ok := input_peek(input); !char_ok {{\n", tabs)
		fmt.sbprintf(b, "%s\t%s = false; return\n", tabs, result_var)
		fmt.sbprintf(b, "%s}}\n", tabs)
		fmt.sbprintf(b, "%sinput.pos += 1\n", tabs)
		fmt.sbprintf(b, "%s%s = true\n", tabs, result_var)  // Mark success
		return result_var
		
	case ^EmptyNode:
		// Always succeeds
		return "true"
		
	case ^AndNode:
		// Positive lookahead: &expr
		// Save position, try match, restore position, succeed if match succeeded
		helper_id := alt_helper_counter
		alt_helper_counter += 1
		and_ok_var := fmt.tprintf("and_ok_%d", helper_id)
		
		fmt.sbprintf(b, "%sand_pos_%d := input.pos\n", tabs, helper_id)
		fmt.sbprintf(b, "%s%s := false\n", tabs, and_ok_var)
		inner_ok := generate_pattern_v2(b, get_pattern(node.patt), indent, and_ok_var)
		if inner_ok == "true" {
			// Inner always succeeds - mark as matched
			fmt.sbprintf(b, "%s%s = true\n", tabs, and_ok_var)
		} else if inner_ok == and_ok_var {
			// Inner used our variable - it will have set it if successful
		} else {
			// Inner returned some other variable - copy its value
			fmt.sbprintf(b, "%s%s = %s\n", tabs, and_ok_var, inner_ok)
		}
		// Restore position (lookahead doesn't consume)
		fmt.sbprintf(b, "%sinput.pos = and_pos_%d\n", tabs, helper_id)
		// If lookahead failed, the whole pattern fails
		fmt.sbprintf(b, "%sif !%s {{ %s = false; input.pos = start_pos; return }}\n", tabs, and_ok_var, result_var)
		return "true"
		
	case ^NotNode:
		// Negative lookahead: !expr
		// Save position, try match, restore position, succeed if match FAILED
		helper_id := alt_helper_counter
		alt_helper_counter += 1
		not_ok_var := fmt.tprintf("not_ok_%d", helper_id)
		
		fmt.sbprintf(b, "%snot_pos_%d := input.pos\n", tabs, helper_id)
		fmt.sbprintf(b, "%s%s := false\n", tabs, not_ok_var)
		inner_ok := generate_pattern_v2(b, get_pattern(node.patt), indent, not_ok_var)
		if inner_ok == "true" {
			// Inner always succeeds - mark as matched
			fmt.sbprintf(b, "%s%s = true\n", tabs, not_ok_var)
		} else if inner_ok == not_ok_var {
			// Inner used our variable - it will have set it if successful
			// If inner_ok is the variable name, the inner pattern was complex
			// and it may or may not have succeeded - the variable reflects that
		} else {
			// Inner returned some other variable - copy its value
			fmt.sbprintf(b, "%s%s = %s\n", tabs, not_ok_var, inner_ok)
		}
		// Restore position (lookahead doesn't consume)
		fmt.sbprintf(b, "%sinput.pos = not_pos_%d\n", tabs, helper_id)
		// If the inner match succeeded, negative lookahead fails
		fmt.sbprintf(b, "%sif %s {{ %s = false; input.pos = start_pos; return }}\n", tabs, not_ok_var, result_var)
		return "true"
		
	case ^CapNode:
		return generate_pattern_v2(b, get_pattern(node.patt), indent, result_var)
		
	case ^MemoNode:
		return generate_pattern_v2(b, get_pattern(node.patt), indent, result_var)
		
	case ^CheckNode:
		// Semantic predicate: CheckNode runs a custom checker function
		// For AOT, we treat this as a positive lookahead (&) since we can't
		// execute custom Odin code at compile time. The actual checking
		// would need to be handled differently (e.g., post-parse validation).
		check_helper_id := alt_helper_counter
		alt_helper_counter += 1
		check_ok_var := fmt.tprintf("check_ok_%d", check_helper_id)
		
		fmt.sbprintf(b, "%scheck_pos_%d := input.pos\n", tabs, check_helper_id)
		fmt.sbprintf(b, "%s%s := false\n", tabs, check_ok_var)
		inner_check_ok := generate_pattern_v2(b, get_pattern(node.patt), indent, check_ok_var)
		if inner_check_ok == "true" {
			fmt.sbprintf(b, "%s%s = true\n", tabs, check_ok_var)
		} else if inner_check_ok != check_ok_var {
			fmt.sbprintf(b, "%s%s = %s\n", tabs, check_ok_var, inner_check_ok)
		}
		// Restore position (semantic predicate doesn't consume)
		fmt.sbprintf(b, "%sinput.pos = check_pos_%d\n", tabs, check_helper_id)
		// If check failed, the whole pattern fails
		fmt.sbprintf(b, "%sif !%s {{ %s = false; input.pos = start_pos; return }}\n", tabs, check_ok_var, result_var)
		return "true"
		
	case ^ErrorNode:
		// ErrorNode provides custom error messages for better diagnostics
		// For AOT, we try the recovery pattern if present, otherwise we fail immediately
		fmt.sbprintf(b, "%s// ErrorNode: %s\n", tabs, node.message)
		err_helper_id := alt_helper_counter
		alt_helper_counter += 1
		err_ok_var := fmt.tprintf("err_ok_%d", err_helper_id)
		
		// If there's a recovery pattern, try it
		if node.recover != nil {
			fmt.sbprintf(b, "%s// Attempting error recovery\n", tabs)
			fmt.sbprintf(b, "%s%s := false\n", tabs, err_ok_var)
			recover_ok := generate_pattern_v2(b, get_pattern(node.recover), indent, err_ok_var)
			if recover_ok == "true" {
				// Recovery always succeeds
				return "true"
			} else if recover_ok != err_ok_var {
				// Copy result
				fmt.sbprintf(b, "%s%s = %s\n", tabs, err_ok_var, recover_ok)
			}
			// If recovery succeeded, we're done
			fmt.sbprintf(b, "%sif %s {{\n", tabs, err_ok_var)
			fmt.sbprintf(b, "%s\t// Recovered from error\n", tabs)
			fmt.sbprintf(b, "%s}} else {{\n", tabs)
			fmt.sbprintf(b, "%s\t// Error: %s\n", tabs, node.message)
			fmt.sbprintf(b, "%s\t%s = false; input.pos = start_pos; return\n", tabs, result_var)
			fmt.sbprintf(b, "%s}}\n", tabs)
		} else {
			// No recovery - fail immediately with the error message
			fmt.sbprintf(b, "%s// Error (no recovery): %s\n", tabs, node.message)
			fmt.sbprintf(b, "%s%s = false; input.pos = start_pos; return\n", tabs, result_var)
		}
		return "true"
		
	case ^EmptyOpNode:
		// EmptyOpNode handles zero-width assertions (word boundary, begin/end line/text)
		switch node.op {
		case .BeginText:
			fmt.sbprintf(b, "%sif input.pos != 0 {{ %s = false; input.pos = start_pos; return }}\n", tabs, result_var)
		case .EndText:
			fmt.sbprintf(b, "%sif input.pos != len(input.data) {{ %s = false; input.pos = start_pos; return }}\n", tabs, result_var)
		case .BeginLine:
			fmt.sbprintf(b, "%sif input.pos > 0 && input.data[input.pos - 1] != '\n' {{ %s = false; input.pos = start_pos; return }}\n", tabs, result_var)
		case .EndLine:
			fmt.sbprintf(b, "%sif input.pos < len(input.data) && input.data[input.pos] != '\n' {{ %s = false; input.pos = start_pos; return }}\n", tabs, result_var)
		case .WordBoundary:
			// Word boundary: one side is word char, other is not
			helper_id := alt_helper_counter
			alt_helper_counter += 1
			fmt.sbprintf(b, "%swb_left_%d := input.pos > 0 && is_word_char_for_boundary(input.data[input.pos - 1])\n", tabs, helper_id)
			fmt.sbprintf(b, "%swb_right_%d := input.pos < len(input.data) && is_word_char_for_boundary(input.data[input.pos])\n", tabs, helper_id)
			fmt.sbprintf(b, "%sif wb_left_%d == wb_right_%d {{ %s = false; input.pos = start_pos; return }}\n", tabs, helper_id, helper_id, result_var)
		case .NoWordBoundary:
			// No word boundary: both sides are same (both word or both non-word)
			helper_id := alt_helper_counter
			alt_helper_counter += 1
			fmt.sbprintf(b, "%swb_left_%d := input.pos > 0 && is_word_char_for_boundary(input.data[input.pos - 1])\n", tabs, helper_id)
			fmt.sbprintf(b, "%swb_right_%d := input.pos < len(input.data) && is_word_char_for_boundary(input.data[input.pos])\n", tabs, helper_id)
			fmt.sbprintf(b, "%sif wb_left_%d != wb_right_%d {{ %s = false; input.pos = start_pos; return }}\n", tabs, helper_id, helper_id, result_var)
		}
		return "true"
		
	case ^GrammarNode:
		// Nested GrammarNode: inline the start rule of the nested grammar
		if node.start != "" && node.defs != nil && node.start in node.defs {
			nested_patt := node.defs[node.start]
			return generate_pattern_v2(b, nested_patt, indent, result_var)
		}
		fmt.sbprintf(b, "%s// Empty nested grammar - treating as empty\n", tabs)
		return "true"
		
	case ^SearchNode:
		// Search node: try to match the pattern anywhere in the input
		// This is like a "contains" search with backtracking
		search_id := alt_helper_counter
		alt_helper_counter += 1
		search_ok_var := fmt.tprintf("search_ok_%d", search_id)
		
		fmt.sbprintf(b, "%s%s := false\n", tabs, search_ok_var)
		fmt.sbprintf(b, "%ssearch_start_%d := input.pos\n", tabs, search_id)
		fmt.sbprintf(b, "%sfor input.pos <= len(input.data) {{\n", tabs)
		
		inner_search_ok := generate_pattern_v2(b, get_pattern(node.patt), indent + 1, search_ok_var)
		if inner_search_ok == "true" {
			fmt.sbprintf(b, "%s\t%s = true; break\n", tabs, search_ok_var)
		} else if inner_search_ok != search_ok_var {
			fmt.sbprintf(b, "%s\tif %s {{ break }}\n", tabs, inner_search_ok)
		}
		
		fmt.sbprintf(b, "%s\t// Try next position\n", tabs)
		fmt.sbprintf(b, "%s\tinput.pos = search_start_%d + 1\n", tabs, search_id)
		fmt.sbprintf(b, "%s\tsearch_start_%d = input.pos\n", tabs, search_id)
		fmt.sbprintf(b, "%s}}\n", tabs)
		
		fmt.sbprintf(b, "%sif !%s {{ %s = false; input.pos = start_pos; return }}\n", tabs, search_ok_var, result_var)
		return "true"
		
	case ^RepeatNode:
		// Repeat node: match exactly n times
		repeat_id := alt_helper_counter
		alt_helper_counter += 1
		repeat_ok_var := fmt.tprintf("repeat_ok_%d", repeat_id)
		
		fmt.sbprintf(b, "%s%s := true\n", tabs, repeat_ok_var)
		fmt.sbprintf(b, "%srepeat_count_%d := 0\n", tabs, repeat_id)
		fmt.sbprintf(b, "%sfor repeat_count_%d < %d {{\n", tabs, repeat_id, repeat_id, node.n)
		
		inner_repeat_ok := generate_pattern_v2(b, get_pattern(node.patt), indent + 1, repeat_ok_var)
		if inner_repeat_ok == "true" {
			fmt.sbprintf(b, "%s\trepeat_count_%d += 1\n", tabs, repeat_id)
		} else if inner_repeat_ok != repeat_ok_var {
			fmt.sbprintf(b, "%s\tif %s {{\n", tabs, inner_repeat_ok)
			fmt.sbprintf(b, "%s\t\trepeat_count_%d += 1\n", tabs, repeat_id)
			fmt.sbprintf(b, "%s\t}} else {{\n", tabs)
			fmt.sbprintf(b, "%s\t\t%s = false; break\n", tabs, repeat_ok_var)
			fmt.sbprintf(b, "%s\t}}\n", tabs)
		} else {
			fmt.sbprintf(b, "%s\tif !%s {{ break }}\n", tabs, repeat_ok_var)
			fmt.sbprintf(b, "%s\trepeat_count_%d += 1\n", tabs, repeat_id)
		}
		
		fmt.sbprintf(b, "%s}}\n", tabs)
		fmt.sbprintf(b, "%sif repeat_count_%d != %d {{ %s = false; input.pos = start_pos; return }}\n", tabs, repeat_id, repeat_id, node.n, result_var)
		return "true"
	}
	
	return "true"
}

generate_main_v2 :: proc(b: ^strings.Builder, gn: ^GrammarNode) {
	start_rule := ""
	for name, _ in gn.defs {
		if start_rule == "" { start_rule = name; break }
	}
	
	fmt.sbprintf(b, "main :: proc() {{\n")
	fmt.sbprintf(b, "\tinput_str := os.args[1] if len(os.args) > 1 else \"\"\n")
	fmt.sbprintf(b, "\tinput := Input{{data = transmute([]byte)input_str, pos = 0}}\n")
	fmt.sbprintf(b, "\tok, end := parse_%s(&input)\n", sanitize_v2(start_rule))
	fmt.sbprintf(b, "\tif ok {{ fmt.println(\"Success!\") }} else {{ fmt.println(\"Failed\"); os.exit(1) }}\n")
	fmt.sbprintf(b, "}}\n")
}
