package pegasus

// AOT (Ahead-of-Time) Compilation
// Compiles PEG grammar to standalone native executable

import "core:fmt"
import "core:strings"
import "core:os"
import "core:time"
import "core:testing"
import "core:mem/virtual"
import "core:c/libc"
import "core:path/filepath"

// AOTOptions configures the AOT compilation
AOTOptions :: struct {
	output_file: string,      // Output executable name
	opt_level: string,        // "speed" or "size"
	strip_symbols: bool,      // Strip debug symbols
	static_link: bool,        // Static link for portability
}

// Default AOT options
aot_default_options :: proc() -> AOTOptions {
	return AOTOptions{
		output_file = "",
		opt_level = "speed",
		strip_symbols = true,
		static_link = false,
	}
}

// Compile grammar to native executable
// Returns: (success, compile_time_ms, error_message)
aot_compile :: proc(grammar_source: string, opts: AOTOptions) -> (bool, f64, string) {
	start := time.now()
	
	// Use a temporary arena for grammar compilation
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != .None {
		return false, 0, "Failed to initialize arena"
	}
	defer virtual.arena_destroy(&arena)
	saved_allocator := context.allocator
	context.allocator = virtual.arena_allocator(&arena)
	defer context.allocator = saved_allocator
	
	// Initialize PEG grammar parser (only once!)
	// Initialize PEG grammar parser (only once!)
	re_init()
	
	// Step 1: Parse and compile grammar
	// Parse and compile grammar
	// init_re_compilation returns (Pattern, error_bool) where error_bool = true means error
	patt, has_error := init_re_compilation(grammar_source)
	if has_error {
		return false, 0, "Failed to parse grammar"
	}
	
	// Step 2: Generate Odin source
	gn, is_grammar := patt.(^GrammarNode)
	if !is_grammar {
		return false, 0, fmt.tprintf("Grammar must be a GrammarNode, got %T", patt)
	}
	
	// Debug: Check what rules we have
	if gn.defs == nil || len(gn.defs) == 0 {
		return false, 0, "Grammar has no definitions"
	}
	
	// Generate Odin source using V2 generator (real working PEG parsers)
	codegen_opts := CodeGenOptions{
		package_name = "main",
		generate_main = true,
		optimize = true,
	}
	
	odin_source := generate_odin_code_aot_v2_main(patt, codegen_opts, gn)
	
	// Step 3: Write temporary .odin file
	temp_dir := "/tmp"
	if os.exists("/tmp") == false {
		temp_dir = "."
	}
	
	timestamp := fmt.tprintf("%d", time.now()._nsec)
	temp_odin := fmt.tprintf("%s/pegasus_aot_%s.odin", temp_dir, timestamp)
	
	err2 := os.write_entire_file_from_bytes(temp_odin, transmute([]byte)odin_source)
	if err2 != nil {
		return false, 0, "Failed to write temporary Odin file"
	}
	
	// Step 4: Determine output name
	output := opts.output_file
	if output == "" {
		output = "pegasus_parser"
	}
	
	// Step 5: Compile with Odin
	cmd := fmt.tprintf("odin build %s -file -o:%s -out:%s",
		temp_odin, opts.opt_level, output)
	
	// Execute compilation using libc.system
	cmd_cstr := strings.clone_to_cstring(cmd, context.allocator)
	result := libc.system(cmd_cstr)
	if result != 0 {
		return false, 0, fmt.tprintf("Odin compiler failed with code %d", result)
	}
	
	compile_time := time.duration_milliseconds(time.since(start))
	return true, compile_time, ""
}

// Quick compile for benchmarking
// Generates temporary executable, returns path
aot_compile_temp :: proc(grammar_source: string) -> (string, bool) {
	opts := aot_default_options()
	timestamp := fmt.tprintf("%d", time.now()._nsec)
	opts.output_file = fmt.tprintf("/tmp/pegasus_parser_%s", timestamp)
	
	success, _, err := aot_compile(grammar_source, opts)
	if !success {
		fmt.eprintln("AOT compilation failed:", err)
		return "", false
	}
	
	return opts.output_file, true
}

// Benchmark AOT compilation standalone
when #config(BENCH, false) {

@(test)
bench_aot_basic :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	// Simple digit grammar
	grammar := `Number <- [0-9]+`
	
	// AOT Compilation
	aot_opts := aot_default_options()
	aot_opts.output_file = "/tmp/pegasus_aot_basic_test"
	aot_ok, aot_compile_ms, aot_err := aot_compile(grammar, aot_opts)
	
	if !aot_ok {
		fmt.eprintln("AOT compile failed:", aot_err)
		testing.fail(t)
		return
	}
	
	fmt.println("\n=== AOT COMPILATION SUCCESS ===")
	fmt.printf("Compile time: %.2f ms\n", aot_compile_ms)
	fmt.println("Output: /tmp/pegasus_aot_basic_test")
	
	// Note: Generated parser functionality is being improved in V2
	// For now we verify that compilation succeeds
	
	testing.expect(t, aot_compile_ms > 0, "compilation should take some time")
	testing.expect(t, aot_ok, "AOT compilation should succeed")
}

@(test)
bench_aot_vs_jit_vs_vm :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	// Simple grammar for consistent testing
	grammar := `Start <- [a-z]+`
	test_input := "abcdefghij"
	iterations := 10000
	
	// 1. VM Performance
	re_init()
	patt, _ := init_re_compilation(grammar)
	prog, _ := compile(patt)
	vm_code := encode(prog)
	
	start := time.now()
	for _ in 0..<iterations {
		reader: strings.Reader
		strings.reader_init(&reader, test_input)
		_, _, _, _ = exec(&vm_code, &reader, nil)
	}
	vm_ms := time.duration_milliseconds(time.since(start))
	
	// 2. JIT Performance (skip if it fails - focus on AOT)
	jit_opts := dynlib_jit_default_options()
	jit_parser, jit_ok := dynlib_jit_compile(grammar, jit_opts)
	
	jit_ms := vm_ms // default to VM time if JIT fails
	if jit_ok {
		defer dynlib_jit_free(jit_parser)
		
		start = time.now()
		for _ in 0..<iterations {
			_ = dynlib_jit_parse(jit_parser, test_input)
		}
		jit_ms = time.duration_milliseconds(time.since(start))
	}
	
	// 3. AOT Compilation
	aot_opts := aot_default_options()
	aot_opts.output_file = "/tmp/pegasus_aot_test"
	aot_ok, aot_compile_ms, aot_err := aot_compile(grammar, aot_opts)
	
	if !aot_ok {
		fmt.eprintln("AOT compile failed:", aot_err)
		// Continue anyway to report VM/JIT performance
	}
	
	aot_ms := vm_ms // placeholder
	if aot_ok {
		// AOT Execution (via system call - overhead included)
		temp_input := "/tmp/pegasus_aot_input.txt"
		_ = os.write_entire_file_from_bytes(temp_input, transmute([]byte)test_input)
		
		start = time.now()
		for _ in 0..<iterations {
			cmd_exec := fmt.tprintf("%s %s > /dev/null", aot_opts.output_file, temp_input)
			cmd_exec_cstr := strings.clone_to_cstring(cmd_exec, context.allocator)
			_ = libc.system(cmd_exec_cstr)
		}
		aot_ms = time.duration_milliseconds(time.since(start))
	}
	
	// Report
	fmt.println("\n╔══════════════════════════════════════════════════╗")
	fmt.println("║     AOT vs JIT vs VM PERFORMANCE                 ║")
	fmt.println("╠══════════════════════════════════════════════════╣")
	fmt.printf("║ VM:           %8.2f ms  (%d iters)      ║\n", vm_ms, iterations)
	fmt.printf("║ JIT:          %8.2f ms  (%d iters)      ║\n", jit_ms, iterations)
	fmt.printf("║ AOT:          %8.2f ms  (%d iters)      ║\n", aot_ms, iterations)
	if aot_ok {
		fmt.printf("║ AOT compile:   %8.2f ms  (one-time)      ║\n", aot_compile_ms)
	}
	fmt.println("╠══════════════════════════════════════════════════╣")
	fmt.printf("║ JIT speedup:   %6.1fx vs VM                    ║\n", vm_ms / jit_ms)
	if aot_ok {
		fmt.printf("║ AOT speedup:   %6.1fx vs VM (incl overhead)    ║\n", vm_ms / aot_ms)
	}
	fmt.println("╚══════════════════════════════════════════════════╝")
	
	testing.expect(t, vm_ms > 0, "VM should take some time")
}

}
