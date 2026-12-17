package pegasus

// Benchmark with real-world data
// Tests JavaScript parsing performance with various optimization strategies

import "core:fmt"
import "core:time"
import "core:testing"
import "core:strings"
import "core:mem/virtual"

when #config(BENCH, false) {

// Simple JavaScript-like grammar
JS_GRAMMAR :: `
Program <- Statement*
Statement <- VarDecl / Expression / Block
VarDecl <- "var" Identifier "=" Expression ";"
Block <- "{" Statement* "}"
Expression <- Primary (Operator Primary)*
Primary <- Number / String / Identifier / "(" Expression ")"
Number <- [0-9]+ ("." [0-9]+)?
String <- '"' [^"]* '"'
Identifier <- [a-zA-Z_][a-zA-Z0-9_]*
Operator <- "+" / "-" / "*" / "/" / "=" / "==" / "!="
`

// Generate JS-like code of specified size
generate_js_code :: proc(size_kb: int) -> string {
	b := strings.builder_make()
	
	statements := []string{
		"var x = 42;",
		"var y = x + 10;",
		"var result = x * y;",
		"if (result == 0) { x = 1; }",
		"while (x < 100) { x = x + 1; }",
		"function test() { return 42; }",
		"var arr = [1, 2, 3, 4, 5];",
		"var obj = {a: 1, b: 2};",
	}
	
	target_size := size_kb * 1024
	for strings.builder_len(b) < target_size {
		for stmt in statements {
			fmt.sbprintln(&b, stmt)
			if strings.builder_len(b) >= target_size {
				break
			}
		}
	}
	
	return strings.to_string(b)
}

@(test)
bench_real_world_js :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n========================================")
	fmt.println("REAL-WORLD BENCHMARK: JavaScript-like")
	fmt.println("========================================")
	
	// Test with different input sizes
	sizes := []int{1, 10, 50}  // KB
	
	fmt.println("\nSize (KB) | VM (ms) | JIT (ms) | Speedup")
	fmt.println("----------|---------|----------|--------")
	
	for size_kb in sizes {
		input := generate_js_code(size_kb)
		
		// VM parsing
		patt, _ := init_re_compilation(JS_GRAMMAR)
		prog, _ := compile(patt)
		vm_code := encode(prog)
		
		iterations := 100
		start := time.now()
		for _ in 0..<iterations {
			reader: strings.Reader
			strings.reader_init(&reader, input)
			_, _, _, _ = exec(&vm_code, &reader, nil)
		}
		vm_ms := time.duration_milliseconds(time.since(start)) / f64(iterations)
		
		// JIT parsing
		opts := dynlib_jit_default_options()
		parser, ok := dynlib_jit_compile(JS_GRAMMAR, opts)
		if !ok {
			fmt.printf("%6d    | %7.3f | FAILED   | -\n", size_kb, vm_ms)
			continue
		}
		defer dynlib_jit_free(parser)
		
		start = time.now()
		for _ in 0..<iterations {
			_ = dynlib_jit_parse(parser, input)
		}
		jit_ms := time.duration_milliseconds(time.since(start)) / f64(iterations)
		
		speedup := vm_ms / jit_ms if jit_ms > 0 else 0
		fmt.printf("%6d    | %7.3f | %8.3f | %5.1fx\n", size_kb, vm_ms, jit_ms, speedup)
	}
	
	fmt.println("\n========================================")
}

@(test)
bench_digit_span_comparison :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n========================================")
	fmt.println("DIGIT SPAN: SIMD vs Scalar")
	fmt.println("========================================")
	
	// Grammar that primarily matches digits
	grammar := `Number <- [0-9]+`
	
	patt, _ := init_re_compilation(grammar)
	prog, _ := compile(patt)
	vm_code := encode(prog)
	
	// Test various sizes around SIMD threshold
	sizes := []int{16, 32, 64, 128, 256, 512, 1024, 2048}
	
	fmt.println("\nSize | Time (µs) | Throughput (MB/s)")
	fmt.println("-----|-----------|----------------")
	
	for size in sizes {
		// Generate input with 'size' digits
		input_bytes := make([]byte, size)
		for i in 0..<size {
			input_bytes[i] = '0' + byte(i % 10)
		}
		input := string(input_bytes)
		
		iterations := 10000
		start := time.now()
		for _ in 0..<iterations {
			reader: strings.Reader
			strings.reader_init(&reader, input)
			_, _, _, _ = exec(&vm_code, &reader, nil)
		}
		elapsed := time.since(start)
		
		per_iter_us := time.duration_microseconds(elapsed) / f64(iterations)
		throughput_mbps := f64(size) / per_iter_us  // MB/s approximation
		
		simd_marker := "*" if size >= SIMD_MIN_SIZE else " "
		fmt.printf("%4d%s | %7.2f   | %8.1f\n", size, simd_marker, per_iter_us, throughput_mbps)
	}
	
	fmt.println("\n* = SIMD active (>=32 bytes)")
	fmt.println("========================================")
}

}
