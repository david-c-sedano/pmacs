package pegasus

// Hybrid Execution System
// Automatically chooses between native code (fastest) and VM (most general)
// based on static analysis of the grammar

import "core:mem/virtual"
import "core:strings"
import "core:time"
import "core:fmt"
import "memo"
import "charset"

// HybridParser combines multiple execution strategies
HybridParser :: struct {
	// Original VM code (fallback)
	vm_code: Code,
	
	// LL(1) analysis for prediction
	ll1_analysis: ^LL1Analysis,
	
	// Fast memo table
	memo_table: ^memo.FastMemoTable,
	
	// Generated native parsers for LL(1) rules
	native_parsers: map[string]NativeParser,
	
	// Configuration
	config: HybridConfig,
}

// Native parser function type
// Returns (success, end_pos, captures)
NativeParser :: #type proc(input: string, arena: ^virtual.Arena) -> (bool, int, []memo.Capture)

// Hybrid configuration
HybridConfig :: struct {
	// Use native parsers for LL(1) rules
	use_native: bool,
	
	// Use SIMD for character scanning
	use_simd: bool,
	
	// Use fast memo table
	use_fast_memo: bool,
	
	// Threshold for using native vs VM (rule complexity)
	native_threshold: int,
	
	// Minimum input size for SIMD
	simd_min_size: int,
}

// Default hybrid configuration
HYBRID_CONFIG_DEFAULT :: HybridConfig{
	use_native = true,
	use_simd = true,
	use_fast_memo = true,
	native_threshold = 50,  // Rules smaller than 50 ops use native
	simd_min_size = 16,     // Use SIMD for spans > 16 bytes
}

// Create a hybrid parser from a grammar
hybrid_compile :: proc(grammar: string, config: HybridConfig) -> (^HybridParser, bool) {
	// Parse grammar
	patt, err := init_re_compilation(grammar)
	if err {
		return nil, false
	}
	
	// Compile to VM code
	prog, err2 := compile(patt)
	if err2 {
		return nil, false
	}
	
	parser := new(HybridParser)
	parser.vm_code = encode(prog)
	parser.config = config
	
	// Analyze grammar for LL(1)
	if config.use_native {
		parser.ll1_analysis = analyze_ll1(patt)
		
		// Generate native parsers for simple rules
		parser.native_parsers = make(map[string]NativeParser)
		if parser.ll1_analysis != nil {
			for name, info in parser.ll1_analysis.rules {
				if info.is_ll1 && should_use_native(name, parser.ll1_analysis, config) {
					// Would generate native parser here
					// For now, mark as available
					parser.native_parsers[name] = nil  // Placeholder
				}
			}
		}
	}
	
	// Create fast memo table
	if config.use_fast_memo {
		parser.memo_table = memo.fast_table_new(512)
	}
	
	return parser, true
}

// Determine if a rule should use native compilation
should_use_native :: proc(name: string, analysis: ^LL1Analysis, config: HybridConfig) -> bool {
	info, ok := analysis.rules[name]
	if !ok {
		return false
	}
	
	// Simple heuristics:
	// 1. Must be LL(1)
	if !info.is_ll1 {
		return false
	}
	
	// 2. Not left-recursive (already covered by is_ll1)
	if info.is_left_recursive {
		return false
	}
	
	// 3. Reasonable first set size (not too broad)
	if charset.size(info.first_set) > 50 {
		return false  // Too ambiguous
	}
	
	return true
}

// Execute with hybrid strategy
hybrid_parse :: proc(parser: ^HybridParser, input: string) -> (bool, int, ^memo.Capture, []ParseError) {
	// Quick check: empty input
	if len(input) == 0 {
		return true, 0, nil, nil
	}
	
	// Strategy 1: Try native LL(1) parser for start rule
	if parser.config.use_native && parser.ll1_analysis != nil {
		if len(input) > 100 {  // Only for larger inputs
			// Check if start rule is LL(1) compatible
			start_rule := ""
			if gn, ok := parser.ll1_analysis.rules["Program"]; ok {
				start_rule = "Program"
			}
			
			if start_rule != "" {
				// Would try native parser here
				// Fall back to VM for now
			}
		}
	}
	
	// Strategy 2: Use SIMD-accelerated VM
	if parser.config.use_simd && len(input) >= parser.config.simd_min_size {
		return hybrid_parse_simd(parser, input)
	}
	
	// Strategy 3: Use fast VM (Phase 1 optimizations)
	if parser.config.use_fast_memo {
		return hybrid_parse_fast(parser, input)
	}
	
	// Strategy 4: Standard VM (fallback)
	return hybrid_parse_standard(parser, input)
}

// SIMD-accelerated parsing (integrated in fast exec)
hybrid_parse_simd :: proc(parser: ^HybridParser, input: string) -> (bool, int, ^memo.Capture, []ParseError) {
	reader := new(strings.Reader)
	strings.reader_init(reader, input)
	
	return exec_fast(&parser.vm_code, reader, parser.memo_table)
}

// Fast VM parsing
hybrid_parse_fast :: proc(parser: ^HybridParser, input: string) -> (bool, int, ^memo.Capture, []ParseError) {
	reader := new(strings.Reader)
	strings.reader_init(reader, input)
	
	return exec_fast(&parser.vm_code, reader, parser.memo_table)
}

// Standard VM parsing (fallback)
hybrid_parse_standard :: proc(parser: ^HybridParser, input: string) -> (bool, int, ^memo.Capture, []ParseError) {
	reader := new(strings.Reader)
	strings.reader_init(reader, input)
	
	memtbl := memo.new_table(512)
	return exec(&parser.vm_code, reader, memtbl)
}

// Destroy hybrid parser and free resources
hybrid_destroy :: proc(parser: ^HybridParser) {
	if parser == nil {
		return
	}
	
	if parser.memo_table != nil {
		memo.fast_table_destroy(parser.memo_table)
	}
	
	delete(parser.native_parsers)
	free(parser)
}

// Simple API: match_hybrid
match_hybrid :: proc(grammar: string, input: string) -> (bool, int, ^memo.Capture, []ParseError) {
	parser, ok := hybrid_compile(grammar, HYBRID_CONFIG_DEFAULT)
	if !ok {
		errs := make([]ParseError, 1)
		errs[0] = ParseError{message = "Failed to compile grammar", pos = 0}
		return false, 0, nil, errs
	}
	defer hybrid_destroy(parser)
	
	return hybrid_parse(parser, input)
}

// Benchmark different strategies
hybrid_benchmark :: proc(grammar: string, input: string, iterations: int) -> BenchmarkResult {
	result: BenchmarkResult
	
	// Standard
	parser_std, _ := hybrid_compile(grammar, HybridConfig{use_native = false, use_simd = false, use_fast_memo = false})
	if parser_std != nil {
		start := time.now()
		for _ in 0..<iterations {
			hybrid_parse_standard(parser_std, input)
		}
		result.standard_ms = time.duration_milliseconds(time.since(start))
		hybrid_destroy(parser_std)
	}
	
	// Fast
	parser_fast, _ := hybrid_compile(grammar, HybridConfig{use_native = false, use_simd = false, use_fast_memo = true})
	if parser_fast != nil {
		start := time.now()
		for _ in 0..<iterations {
			hybrid_parse_fast(parser_fast, input)
		}
		result.fast_ms = time.duration_milliseconds(time.since(start))
		hybrid_destroy(parser_fast)
	}
	
	// SIMD
	parser_simd, _ := hybrid_compile(grammar, HybridConfig{use_native = false, use_simd = true, use_fast_memo = true})
	if parser_simd != nil {
		start := time.now()
		for _ in 0..<iterations {
			hybrid_parse_simd(parser_simd, input)
		}
		result.simd_ms = time.duration_milliseconds(time.since(start))
		hybrid_destroy(parser_simd)
	}
	
	// Full hybrid
	parser_hybrid, _ := hybrid_compile(grammar, HYBRID_CONFIG_DEFAULT)
	if parser_hybrid != nil {
		start := time.now()
		for _ in 0..<iterations {
			hybrid_parse(parser_hybrid, input)
		}
		result.hybrid_ms = time.duration_milliseconds(time.since(start))
		hybrid_destroy(parser_hybrid)
	}
	
	return result
}

BenchmarkResult :: struct {
	standard_ms: f64,
	fast_ms: f64,
	simd_ms: f64,
	hybrid_ms: f64,
}

// Print benchmark results
print_benchmark :: proc(result: BenchmarkResult, iterations: int) {
	fmt.println("\n=== Benchmark Results ===")
	fmt.printf("Iterations: %d\n", iterations)
	fmt.println()
	
	baseline := result.standard_ms
	
	fmt.printf("Standard: %.3f ms (%.2f µs/iter)\n", 
		result.standard_ms, result.standard_ms / f64(iterations) * 1000)
	
	fmt.printf("Fast:     %.3f ms (%.2f µs/iter) [%.2fx]\n", 
		result.fast_ms, result.fast_ms / f64(iterations) * 1000,
		baseline / result.fast_ms)
	
	fmt.printf("SIMD:     %.3f ms (%.2f µs/iter) [%.2fx]\n", 
		result.simd_ms, result.simd_ms / f64(iterations) * 1000,
		baseline / result.simd_ms)
	
	fmt.printf("Hybrid:   %.3f ms (%.2f µs/iter) [%.2fx]\n", 
		result.hybrid_ms, result.hybrid_ms / f64(iterations) * 1000,
		baseline / result.hybrid_ms)
}
