package pegasus

// Benchmark showing compilation vs parsing time

import "core:fmt"
import "core:time"
import "core:testing"
import "core:strings"
import "core:mem/virtual"

when #config(BENCH, false) {

@(test)
bench_compile_vs_parse :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n========================================")
	fmt.println("COMPILATION vs PARSING TIME ANALYSIS")
	fmt.println("========================================\n")
	
	grammar := `
Expr <- Term ((+|-) Term)*
Term <- Factor ((*|/) Factor)*
Factor <- Number / '(' Expr ')'
Number <- [0-9]+ Space
Space <- ' '*
`
	input := "123+456*789"
	
	// Time compilation
	fmt.println("Timing compilation (init_re_compilation + compile + encode)...")
	compile_iters := 1000
	
	start := time.now()
	for _ in 0..<compile_iters {
		patt, _ := init_re_compilation(grammar)
		prog, _ := compile(patt)
		_ = encode(prog)
	}
	compile_ms := time.duration_milliseconds(time.since(start))
	
	// Time parsing (after one-time compile)
	fmt.println("Timing parsing (exec only, after compile)...")
	patt, _ := init_re_compilation(grammar)
	prog, _ := compile(patt)
	code := encode(prog)
	
	parse_iters := 10000
	start = time.now()
	for _ in 0..<parse_iters {
		reader: strings.Reader
		strings.reader_init(&reader, input)
		_, _, _, _ = exec(&code, &reader, nil)
	}
	parse_ms := time.duration_milliseconds(time.since(start))
	
	// Results
	compile_per := compile_ms / f64(compile_iters) * 1000  // µs
	parse_per := parse_ms / f64(parse_iters) * 1000  // µs
	
	fmt.printf("Compile time: %.3f µs per compile\n", compile_per)
	fmt.printf("Parse time:   %.3f µs per parse\n", parse_per)
	fmt.printf("Ratio:        %.1fx (compile is %.1fx slower than parse)\n", 
		compile_per/parse_per, compile_per/parse_per)
	
	fmt.println("\nThis shows why reusable compilation matters!")
	fmt.printf("For 1000 parses, compile-each-time = %.2f ms\n", compile_per*1000.0/1000.0)
	fmt.printf("For 1000 parses, compile-once = %.2f ms\n", compile_per + parse_per*1000.0/1000.0)
	fmt.printf("Speedup: %.2fx\n", (compile_per*1000.0)/(compile_per + parse_per*1000.0))
	
	fmt.println("\n========================================")
}

}
