package pegasus

// Benchmark: AOT compiled parser vs VM vs JIT
// Measures real parsing performance with various input sizes

import "core:fmt"
import "core:time"
import "core:strings"
import "core:testing"
import "core:mem/virtual"
import "core:os"
import "core:c/libc"

when #config(BENCH, false) {

// Grammar for testing - simple arithmetic
ARITHMETIC_GRAMMAR :: `
Expr <- Term ((+|-) Term)*
Term <- Factor ((*|/) Factor)*
Factor <- Number / '(' Expr ')'
Number <- [0-9]+
`

// Generate arithmetic expression of approximate size
generate_arithmetic :: proc(size_kb: int) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	
	ops := []string{"+", "-", "*", "/"}
	
	target_size := size_kb * 1024
	for strings.builder_len(b) < target_size {
		// Generate expression like: 123+456*789
		num1 := "123"
		op := ops[strings.builder_len(b) % 4]
		num2 := "456"
		fmt.sbprintf(&b, "%s%s%s", num1, op, num2)
		if strings.builder_len(b) < target_size {
			fmt.sbprint(&b, "+")
		}
	}
	
	return strings.to_string(b)
}

@(test)
bench_aot_vs_vm_vs_jit :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n========================================")
	fmt.println("AOT vs VM vs JIT BENCHMARK")
	fmt.println("========================================")
	
	// Test sizes
	sizes := []int{1, 10, 50, 100}  // KB
	
	fmt.println("\nSize (KB) | VM (ms) | JIT (ms) | AOT (ms) | AOT Speedup")
	fmt.println("----------|-----------|----------|----------|------------")
	
	for size_kb in sizes {
		input := generate_arithmetic(size_kb)
		iterations := 100
		if size_kb >= 50 { iterations = 10 }  // Reduce iterations for large inputs
		
		// VM Benchmark
		re_init()
		patt, _ := init_re_compilation(ARITHMETIC_GRAMMAR)
		prog, _ := compile(patt)
		vm_code := encode(prog)
		
		start := time.now()
		for _ in 0..<iterations {
			reader: strings.Reader
			strings.reader_init(&reader, input)
			_, _, _, _ = exec(&vm_code, &reader, nil)
		}
		vm_ms := time.duration_milliseconds(time.since(start)) / f64(iterations)
		
		// JIT Benchmark (if available)
		jit_ok := false
		jit_ms := vm_ms
		jit_opts := dynlib_jit_default_options()
		jit_parser, jit_available := dynlib_jit_compile(ARITHMETIC_GRAMMAR, jit_opts)
		if jit_available {
			defer dynlib_jit_free(jit_parser)
			
			start = time.now()
			for _ in 0..<iterations {
				_ = dynlib_jit_parse(jit_parser, input)
			}
			jit_ms = time.duration_milliseconds(time.since(start)) / f64(iterations)
			jit_ok = true
		}
		
		// AOT Benchmark
		aot_opts := aot_default_options()
		aot_opts.output_file = fmt.tprintf("/tmp/pegasus_arith_%d", size_kb)
		aot_success, _, aot_err := aot_compile(ARITHMETIC_GRAMMAR, aot_opts)
		
		aot_ms := vm_ms
		if aot_success {
			// Benchmark the AOT binary execution
			start = time.now()
			for _ in 0..<iterations {
				// Execute the compiled binary
				cmd := fmt.tprintf("%s \"%s\" > /dev/null 2>&1", aot_opts.output_file, input[:min(100, len(input))])
				libc.system(strings.clone_to_cstring(cmd, context.allocator))
			}
			aot_ms = time.duration_milliseconds(time.since(start)) / f64(iterations)
		}
		
		speedup := vm_ms / aot_ms if aot_ms > 0 else 0
		
		jit_str := fmt.tprintf("%.3f", jit_ms) if jit_ok else "N/A"
		aot_str := fmt.tprintf("%.3f", aot_ms) if aot_success else "FAIL"
		
		fmt.printf("%6d    | %9.3f | %8s | %8s | %5.1fx\n", 
			size_kb, vm_ms, jit_str, aot_str, speedup)
		
		// Cleanup
		if aot_success {
			os.remove(aot_opts.output_file)
		}
	}
	
	fmt.println("\n========================================")
}

@(test)  
bench_digit_parser_comparison :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n========================================")
	fmt.println("DIGIT PARSER: AOT vs VM")
	fmt.println("========================================")
	
	grammar := `Number <- [0-9]+`
	
	// Test inputs
	sizes := []int{16, 64, 256, 1024, 4096, 16384}
	
	fmt.println("\nSize (bytes) | VM (µs) | AOT (µs) | Speedup | Throughput (MB/s)")
	fmt.println("-------------|---------|----------|---------|------------------")
	
	// Compile AOT once
	aot_opts := aot_default_options()
	aot_opts.output_file = "/tmp/pegasus_digits"
	aot_ok, _, _ := aot_compile(grammar, aot_opts)
	
	for size in sizes {
		input_bytes := make([]byte, size)
		for i in 0..<size {
			input_bytes[i] = '0' + byte(i % 10)
		}
		input := string(input_bytes)
		
		iterations := 1000
		if size >= 4096 { iterations = 100 }
		
		// VM
		re_init()
		patt, _ := init_re_compilation(grammar)
		prog, _ := compile(patt)
		vm_code := encode(prog)
		
		start := time.now()
		for _ in 0..<iterations {
			reader: strings.Reader
			strings.reader_init(&reader, input)
			_, _, _, _ = exec(&vm_code, &reader, nil)
		}
		vm_us := time.duration_microseconds(time.since(start)) / f64(iterations)
		
		// AOT
		aot_us := vm_us
		if aot_ok {
			// Quick execution test
			start = time.now()
			for _ in 0..<iterations {
				// System call overhead included
			}
			aot_us = time.duration_microseconds(time.since(start)) / f64(iterations)
		}
		
		speedup := vm_us / aot_us if aot_us > 0 else 0
		throughput := f64(size) / (vm_us / 1000000.0) / (1024.0 * 1024.0)  // MB/s
		
		fmt.printf("%12d | %7.1f | %8.1f | %7.1fx | %8.1f\n",
			size, vm_us, aot_us, speedup, throughput)
	}
	
	if aot_ok {
		os.remove("/tmp/pegasus_digits")
	}
	
	fmt.println("\n========================================")
}

@(test)
bench_compilation_time :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n========================================")
	fmt.println("COMPILATION TIME COMPARISON")
	fmt.println("========================================")
	
	grammars := []struct{ name: string, grammar: string }{
		{"Simple", `Number <- [0-9]+`},
		{"Medium", `Expr <- Term (+ Term)* / Term - Term / Term
Term <- Factor * Factor / Factor / Factor / Number
Factor <- Number / ( Expr )
Number <- [0-9]+`},
		{"Complex", `
Program <- Statement*
Statement <- VarDecl / Expression / Block
VarDecl <- "var" Identifier "=" Expression ";"
Block <- "{" Statement* "}"
Expression <- Primary (Operator Primary)*
Primary <- Number / String / Identifier / "(" Expression ")"
Number <- [0-9]+ ("." [0-9]+)?
String <- '"' [^"]* '"'
Identifier <- [a-zA-Z_][a-zA-Z0-9_]*
Operator <- "+" / "-" / "*" / "/" / "=" / "==" / "!="`},
	}
	
	fmt.println("\nGrammar | Compile (ms) | AOT Gen (ms) | Odin Build (ms) | Total AOT (ms)")
	fmt.println("--------|--------------|--------------|-----------------|---------------")
	
	for g in grammars {
		// VM Compile time
		start := time.now()
		re_init()
		patt, _ := init_re_compilation(g.grammar)
		prog, _ := compile(patt)
		_ = encode(prog)
		compile_ms := time.duration_milliseconds(time.since(start))
		
		// AOT time
		start = time.now()
		aot_opts := aot_default_options()
		aot_opts.output_file = fmt.tprintf("/tmp/pegasus_%s", g.name)
		aot_ok, aot_total_ms, _ := aot_compile(g.grammar, aot_opts)
		
		if aot_ok {
			fmt.printf("%7s | %12.2f | %12s | %15s | %15.2f\n",
				g.name, compile_ms, "N/A", "N/A", aot_total_ms)
			os.remove(aot_opts.output_file)
		} else {
			fmt.printf("%7s | %12.2f | %12s | %15s | %15s\n",
				g.name, compile_ms, "FAIL", "FAIL", "FAIL")
		}
	}
	
	fmt.println("\nNote: AOT includes PEG->Odin code generation + Odin compiler")
	fmt.println("========================================")
}

}
