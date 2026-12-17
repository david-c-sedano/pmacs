package pegasus

// LL(1) Predictive Execution Engine - Framework
// Full implementation would require integrating with predict.odin analysis

import "core:strings"
import "core:testing"
import "core:time"
import "core:fmt"
import "core:mem/virtual"
import "input"
import "memo"

// LL1ExecContext holds the hybrid execution state
LL1ExecContext :: struct {
	vm_code: ^Code,
	memtbl: ^memo.Table,
}

// Create hybrid execution context
ll1_context_create :: proc(vm_code: ^Code, memtbl: ^memo.Table) -> LL1ExecContext {
	return LL1ExecContext{vm_code = vm_code, memtbl = memtbl}
}

// Hybrid execution placeholder
// Full implementation would use LL(1) analysis from predict.odin
ll1_exec :: proc(ctx: ^LL1ExecContext, r: ^strings.Reader) -> (bool, int, ^memo.Capture, []ParseError) {
	// For now, use standard VM execution
	// Future: integrate with predict.odin to generate direct parsers
	return exec(ctx.vm_code, r, ctx.memtbl)
}

// Benchmark comparison between VM and potential hybrid approach
when #config(BENCH, false) {

@(test)
bench_ll1_hybrid_overhead :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	grammar := `
Expr    <- Product (("+" / "-") Product)*
Product <- Value (("*" / "/") Value)*
Value   <- [0-9]+ / "(" Expr ")"
`
	test_input := "1+2*3+(4-5)*6+7*8-9+10"
	
	// Compile to pattern
	patt, _ := init_re_compilation(grammar)
	prog, _ := compile(patt)
	vm_code := encode(prog)
	
	iterations := 10000
	
	// VM only
	start := time.now()
	for _ in 0..<iterations {
		reader: strings.Reader
		strings.reader_init(&reader, test_input)
		_, _, _, _ = exec(&vm_code, &reader, nil)
	}
	vm_ms := time.duration_milliseconds(time.since(start))
	
	// Hybrid context (minimal overhead)
	start = time.now()
	for _ in 0..<iterations {
		reader: strings.Reader
		strings.reader_init(&reader, test_input)
		ctx := ll1_context_create(&vm_code, nil)
		_, _, _, _ = ll1_exec(&ctx, &reader)
	}
	hybrid_ms := time.duration_milliseconds(time.since(start))
	
	fmt.println("\n=== LL(1) Hybrid Framework Benchmark ===")
	fmt.printf("VM only:   %.3f ms (%d iterations)\n", vm_ms, iterations)
	fmt.printf("Hybrid:    %.3f ms (%d iterations)\n", hybrid_ms, iterations)
	fmt.printf("Overhead:  %.2fx\n", hybrid_ms / vm_ms)
	
	// Framework should add minimal overhead
	testing.expect(t, hybrid_ms / vm_ms < 1.1, "LL(1) framework overhead should be < 10%")
}

@(test)
bench_multi_byte_literal_optimization :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	// Grammar with multi-byte literals that benefit from Char combining
	grammar := `
Keyword <- "function" / "return" / "var" / "if" / "else" / "while"
`
	test_input := "function return var if else while function return var"
	
	patt, _ := init_re_compilation(grammar)
	prog, _ := compile(patt)
	vm_code := encode(prog)
	
	iterations := 1000
	
	start := time.now()
	for _ in 0..<iterations {
		reader: strings.Reader
		strings.reader_init(&reader, test_input)
		_, _, _, _ = exec(&vm_code, &reader, nil)
	}
	elapsed_ms := time.duration_milliseconds(time.since(start))
	
	fmt.println("\n=== Multi-Byte Literal Optimization ===")
	fmt.printf("Input: '%s'\n", test_input)
	fmt.printf("Time:  %.3f ms (%d iterations)\n", elapsed_ms, iterations)
	fmt.printf("Combined Char opcodes should reduce dispatch overhead\n")
	
	testing.expect(t, elapsed_ms > 0, "benchmark should complete")
}

}
