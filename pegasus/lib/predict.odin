package pegasus

// LL(1) Prediction Layer for Pegasus
// Analyzes grammar to identify rules that can be parsed without backtracking
// Falls back to VM for complex rules

import "charset"
import "core:fmt"
import "core:strings"
import "core:mem/virtual"
import "memo"

// LL1Analysis holds analysis results for a grammar
LL1Analysis :: struct {
	rules: map[string]^LL1RuleInfo,
	is_ll1_compliant: bool,
}

LL1RuleInfo :: struct {
	name: string,
	is_ll1: bool,
	first_set: ^charset.Set,
	follow_set: ^charset.Set,
	is_left_recursive: bool,
	direct_parser: DirectParser,
}

// Direct parser function type
// Takes input and returns (match_length, success)
DirectParser :: #type proc(src: ^Input, ctx: ^ParseContext) -> (int, bool)

ParseContext :: struct {
	arena: ^virtual.Arena,
	captures: [dynamic]^memo.Capture,
}

Input :: struct {
	data: []byte,
	pos: int,
}

// Helper: create empty set
new_empty_set :: proc() -> ^charset.Set {
	return new(charset.Set)
}

// Helper: check if set is empty
set_is_empty :: proc(s: ^charset.Set) -> bool {
	return charset.size(s) == 0
}

// Helper: union two sets into first
set_union :: proc(dst, src: ^charset.Set) {
	if src == nil || dst == nil { return }
	result := charset.add(dst, src)
	dst^ = result^
}

// Helper: add all bytes from src to dst
set_add_all :: proc(dst: ^charset.Set, src: ^charset.Set) {
	set_union(dst, src)
}

// Helper: add a byte to a set
set_add_byte :: proc(s: ^charset.Set, b: byte) {
	chars := []byte{b}
	temp := charset.new_charset(chars)
	result := charset.add(s, temp)
	s^ = result^
}

// Helper: add range to set (simplified - adds all bytes in range)
set_add_range :: proc(s: ^charset.Set, low, high: byte) {
	for i := low; i <= high; i += 1 {
		set_add_byte(s, i)
	}
}

// Helper: check intersection of two sets
set_intersection_nonempty :: proc(a, b: ^charset.Set) -> bool {
	if a == nil || b == nil { return false }
	// Check if any byte is in both sets
	for i in byte(0)..=255 {
		if charset.has(a, i) && charset.has(b, i) {
			return true
		}
	}
	return false
}

// Create input from string
input_from_string :: proc(s: string) -> Input {
	return Input{data = transmute([]byte)s, pos = 0}
}

// Peek at current byte
input_peek :: proc(inp: ^Input) -> (byte, bool) {
	if inp.pos >= len(inp.data) {
		return 0, false
	}
	return inp.data[inp.pos], true
}

// Advance input position
input_advance :: proc(inp: ^Input, n: int) -> bool {
	if inp.pos + n > len(inp.data) {
		return false
	}
	inp.pos += n
	return true
}

// Analyze a grammar for LL(1) properties
analyze_ll1 :: proc(grammar: Pattern) -> ^LL1Analysis {
	analysis := new(LL1Analysis)
	analysis.rules = make(map[string]^LL1RuleInfo)
	
	// Extract grammar node
	gn, ok := grammar.(^GrammarNode)
	if !ok {
		analysis.is_ll1_compliant = false
		return analysis
	}
	
	// Phase 1: Build rule index and detect left recursion
	for name, pattern in gn.defs {
		info := new(LL1RuleInfo)
		info.name = name
		info.first_set = new_empty_set()
		info.follow_set = new_empty_set()
		info.is_left_recursive = detect_left_recursion(pattern, name)
		analysis.rules[name] = info
	}
	
	// Phase 2: Compute FIRST sets
	changed := true
	for changed {
		changed = false
		for name, pattern in gn.defs {
			info := analysis.rules[name]
			old_size := charset.size(info.first_set)
			compute_first(pattern, info.first_set, analysis)
			new_size := charset.size(info.first_set)
			if new_size > old_size {
				changed = true
			}
		}
	}
	
	// Phase 3: Compute FOLLOW sets
	compute_follow_all(gn, analysis)
	
	// Phase 4: Check LL(1) compliance for each rule
	all_ll1 := true
	for name, pattern in gn.defs {
		info := analysis.rules[name]
		if info.is_left_recursive {
			info.is_ll1 = false
			all_ll1 = false
			continue
		}
		
		info.is_ll1 = check_rule_ll1(pattern, info, analysis)
		if !info.is_ll1 {
			all_ll1 = false
		}
	}
	
	analysis.is_ll1_compliant = all_ll1
	
	// Phase 5: Generate direct parsers for LL(1) rules
	for name, pattern in gn.defs {
		info := analysis.rules[name]
		if info.is_ll1 {
			info.direct_parser = generate_direct_parser(pattern, info)
		}
	}
	
	return analysis
}

// Detect left recursion in a pattern
detect_left_recursion :: proc(p: Pattern, rule_name: string) -> bool {
	#partial switch node in p {
	case ^NonTermNode:
		if node.name == rule_name {
			return true
		}
		if node.inlined != nil {
			return detect_left_recursion(node.inlined, rule_name)
		}
	case ^SeqNode:
		// Only check leftmost
		return detect_left_recursion(get_pattern(node.left), rule_name)
	case ^AltNode:
		// Check if any alternative starts with left recursion
		if detect_left_recursion(get_pattern(node.left), rule_name) {
			return true
		}
		if detect_left_recursion(get_pattern(node.right), rule_name) {
			return true
		}
	}
	return false
}

// Compute FIRST set for a pattern
compute_first :: proc(p: Pattern, first: ^charset.Set, analysis: ^LL1Analysis) {
	switch node in p {
	case ^LiteralNode:
		if len(node.str) > 0 {
			set_add_byte(first, node.str[0])
		}
	case ^ClassNode:
		set_add_all(first, node.chars)
	case ^DotNode:
		// Any char - mark with special handling
		set_add_range(first, 0, 255)
	case ^NonTermNode:
		info, ok := analysis.rules[node.name]
		if ok {
			set_add_all(first, info.first_set)
		}
		if node.inlined != nil {
			compute_first(node.inlined, first, analysis)
		}
	case ^SeqNode:
		// First of left, plus first of right if left is nullable
		compute_first(get_pattern(node.left), first, analysis)
		// TODO: check if left is nullable
	case ^AltNode:
		// Union of both alternatives
		compute_first(get_pattern(node.left), first, analysis)
		compute_first(get_pattern(node.right), first, analysis)
	case ^OptionalNode:
		compute_first(get_pattern(node.patt), first, analysis)
	case ^StarNode:
		compute_first(get_pattern(node.patt), first, analysis)
	case ^PlusNode:
		compute_first(get_pattern(node.patt), first, analysis)
	case ^NotNode, ^AndNode:
		// Predicates don't consume, but for analysis we include child's first
		// This is approximate - full analysis would need separate handling
		#partial switch n in p {
		case ^NotNode:
			compute_first(get_pattern(n.patt), first, analysis)
		case ^AndNode:
			compute_first(get_pattern(n.patt), first, analysis)
		}
	case ^EmptyNode:
		// Empty - no first set
	case ^EmptyOpNode:
		// No characters consumed
	case ^CapNode:
		compute_first(get_pattern(node.patt), first, analysis)
	case ^MemoNode:
		compute_first(get_pattern(node.patt), first, analysis)
	case ^CheckNode:
		compute_first(get_pattern(node.patt), first, analysis)
	case ^GrammarNode:
		// Use start rule's first set
		info, ok := analysis.rules[node.start]
		if ok {
			set_add_all(first, info.first_set)
		}
	case ^SearchNode:
		compute_first(get_pattern(node.patt), first, analysis)
	case ^RepeatNode:
		compute_first(get_pattern(node.patt), first, analysis)
	case ^ErrorNode:
		// No first set
	}
}

// Compute FOLLOW sets for all rules
compute_follow_all :: proc(gn: ^GrammarNode, analysis: ^LL1Analysis) {
	// Initialize start symbol with EOF marker
	if gn.start != "" {
		start_info := analysis.rules[gn.start]
		if start_info != nil {
			set_add_byte(start_info.follow_set, 0)  // EOF marker
		}
	}
	
	// Iterate until fixed point
	changed := true
	for changed {
		changed = false
		for name, pattern in gn.defs {
			changed = compute_follow_rule(pattern, name, analysis) || changed
		}
	}
}

// Compute FOLLOW for a single rule application
compute_follow_rule :: proc(p: Pattern, rule_name: string, analysis: ^LL1Analysis) -> bool {
	changed := false
	
	#partial switch node in p {
	case ^SeqNode:
		// If A -> αBβ, then FIRST(β) - {ε} is in FOLLOW(B)
		// If β is nullable or A -> αB, then FOLLOW(A) is in FOLLOW(B)
		left := get_pattern(node.left)
		right := get_pattern(node.right)
		
		// Check if right side contains non-terminals
		if nt, ok := left.(^NonTermNode); ok {
			info := analysis.rules[nt.name]
			old_size := charset.size(info.follow_set)
			
			// Add FIRST(right)
			first_right := new_empty_set()
			compute_first(right, first_right, analysis)
			set_add_all(info.follow_set, first_right)
			
			// If right is nullable, add FOLLOW(rule_name)
			if is_nullable(right) {
				rule_info := analysis.rules[rule_name]
				set_add_all(info.follow_set, rule_info.follow_set)
			}
			
			if charset.size(info.follow_set) > old_size {
				changed = true
			}
		}
		
		// Recurse
		changed = compute_follow_rule(left, rule_name, analysis) || changed
		changed = compute_follow_rule(right, rule_name, analysis) || changed
		
	case ^AltNode:
		changed = compute_follow_rule(get_pattern(node.left), rule_name, analysis) || changed
		changed = compute_follow_rule(get_pattern(node.right), rule_name, analysis) || changed
	}
	
	return changed
}

// Check if a pattern is nullable (can match empty string)
is_nullable :: proc(p: Pattern) -> bool {
	#partial switch node in p {
	case ^EmptyNode:
		return true
	case ^OptionalNode, ^StarNode:
		return true
	case ^SeqNode:
		return is_nullable(get_pattern(node.left)) && is_nullable(get_pattern(node.right))
	case ^AltNode:
		return is_nullable(get_pattern(node.left)) || is_nullable(get_pattern(node.right))
	}
	return false
}

// Check if a rule is LL(1) compliant
check_rule_ll1 :: proc(p: Pattern, info: ^LL1RuleInfo, analysis: ^LL1Analysis) -> bool {
	#partial switch node in p {
	case ^AltNode:
		// For alternation A / B to be LL(1):
		// 1. FIRST(A) ∩ FIRST(B) = ∅
		// 2. If B is nullable, FIRST(A) ∩ FOLLOW(A) = ∅
		
		left := get_pattern(node.left)
		right := get_pattern(node.right)
		
		first_left := new_empty_set()
		first_right := new_empty_set()
		
		compute_first(left, first_left, analysis)
		compute_first(right, first_right, analysis)
		
		// Check intersection
		has_intersection := set_intersection_nonempty(first_left, first_right)
		if has_intersection {
			return false
		}
		
		// Check nullability
		if is_nullable(right) {
			has_follow_intersection := set_intersection_nonempty(first_left, info.follow_set)
			if has_follow_intersection {
				return false
			}
		}
		
		// Recursively check both sides
		return check_rule_ll1(left, info, analysis) && 
		       check_rule_ll1(right, info, analysis)
		
	case ^SeqNode:
		return check_rule_ll1(get_pattern(node.left), info, analysis) &&
		       check_rule_ll1(get_pattern(node.right), info, analysis)
		
	case ^NonTermNode:
		// Check if referenced rule is LL(1)
		ref_info, ok := analysis.rules[node.name]
		if ok {
			return ref_info.is_ll1
		}
		return true
	}
	
	return true
}

// Generate a direct parser for an LL(1) rule
generate_direct_parser :: proc(p: Pattern, info: ^LL1RuleInfo) -> DirectParser {
	// For now, return a simple scanner-based parser
	// Full implementation would generate native code
	
	#partial switch node in p {
	case ^LiteralNode:
		return proc(src: ^Input, ctx: ^ParseContext) -> (int, bool) {
			return 0, false  // TODO: implement
		}
		
	case ^ClassNode:
		// For now, return a generic parser that needs the VM
		// Full implementation would need proper closure capture
		return proc(src: ^Input, ctx: ^ParseContext) -> (int, bool) {
			// Would check against class node's chars
			// Fall back to VM for now
			return 0, false
		}
		
	case ^SeqNode:
		// Return chained parser
		return generate_seq_parser(get_pattern(node.left), get_pattern(node.right), info)
		
	case ^AltNode:
		// Return predictive parser
		return generate_alt_parser(get_pattern(node.left), get_pattern(node.right), info)
	}
	
	return proc(src: ^Input, ctx: ^ParseContext) -> (int, bool) {
		return 0, false
	}
}

generate_seq_parser :: proc(left, right: Pattern, info: ^LL1RuleInfo) -> DirectParser {
	return proc(src: ^Input, ctx: ^ParseContext) -> (int, bool) {
		start := src.pos
		
		// Parse left
		len1, ok1 := 0, true  // Would call left parser
		if !ok1 {
			return 0, false
		}
		
		// Parse right
		len2, ok2 := 0, true  // Would call right parser
		if !ok2 {
			src.pos = start  // Backtrack
			return 0, false
		}
		
		return len1 + len2, true
	}
}

generate_alt_parser :: proc(left, right: Pattern, info: ^LL1RuleInfo) -> DirectParser {
	// Get first sets for prediction
	return proc(src: ^Input, ctx: ^ParseContext) -> (int, bool) {
		// Lookahead prediction
		b, ok := input_peek(src)
		if !ok {
			return 0, false
		}
		
		// Would check first sets here
		// For now, try left first
		return 0, false  // Fall back to VM
	}
}

// Predictive parser entry point
parse_with_prediction :: proc(analysis: ^LL1Analysis, rule_name: string, input: string) -> (bool, int) {
	info, ok := analysis.rules[rule_name]
	if !ok || !info.is_ll1 {
		return false, 0  // Fall back to VM
	}
	
	src := input_from_string(input)
	ctx := ParseContext{}
	
	// Check first set
	b, has_input := input_peek(&src)
	if has_input && !charset.has(info.first_set, b) {
		// Fast reject - first character doesn't match
		return false, 0
	}
	
	// Use direct parser
	len, matched := info.direct_parser(&src, &ctx)
	return matched, len
}

// Print analysis for debugging
print_ll1_analysis :: proc(analysis: ^LL1Analysis) {
	fmt.println("=== LL(1) Analysis ===")
	fmt.println()
	
	for name, info in analysis.rules {
		fmt.printf("Rule: %s\n", name)
		fmt.printf("  LL(1): %v\n", info.is_ll1)
		fmt.printf("  Left-recursive: %v\n", info.is_left_recursive)
		fmt.printf("  First set size: %d\n", charset.size(info.first_set))
		fmt.printf("  Follow set size: %d\n", charset.size(info.follow_set))
		fmt.println()
	}
	
	fmt.printf("Grammar is LL(1): %v\n", analysis.is_ll1_compliant)
}
