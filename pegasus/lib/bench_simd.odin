package pegasus

// Benchmark for SIMD-accelerated span operations

import "core:fmt"
import "core:time"
import "core:testing"
import "core:strings"
import "core:mem/virtual"

when #config(BENCH, false) {

@(test)
bench_simd_digit_span :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n========================================")
	fmt.println("SIMD SPAN BENCHMARK - Digits")
	fmt.println("========================================")
	
	// Grammar with large digit span
	grammar := `
Number <- [0-9]+
`
	
	// Compile grammar
	patt, _ := init_re_compilation(grammar)
	prog, _ := compile(patt)
	vm_code := encode(prog)
	
	// Test with different input sizes
	sizes := []int{32, 64, 128, 256, 512, 1024, 2048}
	
	fmt.println("\nInput Size | Time (µs) | Chars/µs")
	fmt.println("-----------|-----------|----------")
	
	for size in sizes {
		// Create input with 'size' digits
		input_bytes := make([]byte, size)
		for i in 0..<size {
			input_bytes[i] = '0' + byte(i % 10)
		}
		input_str := string(input_bytes)
		
		// Benchmark
		iterations := 1000
		start := time.now()
		for _ in 0..<iterations {
			reader: strings.Reader
			strings.reader_init(&reader, input_str)
			_, _, _, _ = exec(&vm_code, &reader, nil)
		}
		elapsed := time.since(start)
		
		per_iter_us := time.duration_microseconds(elapsed) / f64(iterations)
		chars_per_us := f64(size) / per_iter_us
		
		fmt.printf("%6d     | %7.2f   | %6.1f\n", size, per_iter_us, chars_per_us)
	}
	
	fmt.println("\n========================================")
	fmt.println("Note: SIMD optimization kicks in at >= 32 bytes")
	fmt.println("========================================")
}

@(test)
bench_simd_whitespace_span :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n========================================")
	fmt.println("SIMD SPAN BENCHMARK - Whitespace")
	fmt.println("========================================")
	
	grammar := `
Space <- [ \t\n\r]+
`
	
	patt, _ := init_re_compilation(grammar)
	prog, _ := compile(patt)
	vm_code := encode(prog)
	
	sizes := []int{32, 64, 128, 256, 512, 1024}
	
	fmt.println("\nInput Size | Time (µs) | Chars/µs")
	fmt.println("-----------|-----------|----------")
	
	for size in sizes {
		input_bytes := make([]byte, size)
		for i in 0..<size {
			// Mix of spaces and tabs
			input_bytes[i] = ' ' if i % 2 == 0 else '\t'
		}
		input_str := string(input_bytes)
		
		iterations := 1000
		start := time.now()
		for _ in 0..<iterations {
			reader: strings.Reader
			strings.reader_init(&reader, input_str)
			_, _, _, _ = exec(&vm_code, &reader, nil)
		}
		elapsed := time.since(start)
		
		per_iter_us := time.duration_microseconds(elapsed) / f64(iterations)
		chars_per_us := f64(size) / per_iter_us
		
		fmt.printf("%6d     | %7.2f   | %6.1f\n", size, per_iter_us, chars_per_us)
	}
	
	fmt.println("\n========================================")
}

@(test)
bench_simd_comparison :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n========================================")
	fmt.println("SIMD vs SCALAR COMPARISON")
	fmt.println("========================================")
	
	// Complex grammar with multiple spans
	grammar := `
Number <- [0-9]+
Space <- [ \t\n\r]+
Word <- [a-zA-Z]+
`
	
	patt, _ := init_re_compilation(grammar)
	prog, _ := compile(patt)
	vm_code := encode(prog)
	
	// Test inputs at and around the SIMD threshold
	input_128 := make([]byte, 128)
	for i in 0..<128 {
		input_128[i] = '0' + byte(i % 10)
	}
	
	test_cases := []struct {
		name: string,
		input: string,
	}{
		{"31_digits", "0123456789012345678901234567890"},     // Just under SIMD threshold
		{"32_digits", "01234567890123456789012345678901"},    // At SIMD threshold  
		{"64_digits", "0123456789012345678901234567890123456789012345678901234567890123"},
		{"128_digits", string(input_128)},
	}
	
	fmt.println("\nTest Case      | Size | Time (ns) | SIMD?")
	fmt.println("---------------|------|-----------|------")
	
	for tc in test_cases {
		iterations := 10000
		start := time.now()
		for _ in 0..<iterations {
			reader: strings.Reader
			strings.reader_init(&reader, tc.input)
			_, _, _, _ = exec(&vm_code, &reader, nil)
		}
		elapsed := time.since(start)
		
		per_iter_ns := time.duration_nanoseconds(elapsed) / i64(iterations)
		use_simd := len(tc.input) >= SIMD_MIN_SIZE
		
		fmt.printf("%-14s | %4d | %7d   | %v\n", tc.name, len(tc.input), per_iter_ns, use_simd)
	}
	
	fmt.println("\n========================================")
}

}
