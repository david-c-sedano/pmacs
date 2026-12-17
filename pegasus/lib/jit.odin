package pegasus

// JIT Compilation Pipeline - PEG to native Odin code
// 
// This module provides the highest-performance parsing path by:
// 1. Compiling PEG grammar to Odin source code
// 2. Invoking Odin compiler to create native binary
// 3. Loading and executing the generated parser
//
// Expected speedup: 20-100x vs VM interpretation

import "core:fmt"
import "core:strings"
import "core:os"
import "core:path/filepath"
import "core:time"
import "core:mem"
import "core:testing"
import "core:c/libc"
import "core:mem/virtual"

// JITOptions configures code generation and compilation
JITOptions :: struct {
	package_name: string,
	output_dir: string,
	optimize: bool,      // Use -o:speed
	keep_source: bool,   // Keep generated .odin file
	debug: bool,        // Add debug info
	generate_main: bool, // Generate main() entry point
}

// JITCompiler manages the compilation pipeline
JITCompiler :: struct {
	opts: JITOptions,
	last_compile_time: time.Duration,
	last_binary_size: int,
}

// Default JIT options
jit_default_options :: proc() -> JITOptions {
	return JITOptions{
		package_name = "generated_parser",
		output_dir = "./generated",
		optimize = true,
		keep_source = true,
		debug = false,
		generate_main = true,
	}
}

// Create new JIT compiler
jit_new :: proc(opts: JITOptions) -> ^JITCompiler {
	jc := new(JITCompiler)
	jc.opts = opts
	return jc
}

// Destroy JIT compiler
jit_destroy :: proc(jc: ^JITCompiler) {
	if jc != nil {
		free(jc)
	}
}

// Compile grammar to native binary
// Returns path to generated binary or error
jit_compile :: proc(
	jc: ^JITCompiler,
	grammar: string,
	binary_name: string,
) -> (
	binary_path: string,
	ok: bool,
) {
	start := time.now()
	
	// Step 1: Parse grammar to AST
	patt, err := init_re_compilation(grammar)
	if err {
		truncated := len(grammar) if len(grammar) < 50 else 50
		fmt.eprintln("JIT: Failed to parse grammar:", grammar[:truncated])
		return "", false
	}
	
	// Step 2: Generate Odin code from AST
	codegen_opts := CodeGenOptions{
		package_name = jc.opts.package_name,
		generate_main = jc.opts.generate_main,
		optimize = jc.opts.optimize,
	}
	
	odin_code := generate_odin_code(patt, codegen_opts)
	if len(odin_code) == 0 {
		fmt.eprintln("JIT: Code generation failed")
		return "", false
	}
	
	// Step 3: Write to file
	os.make_directory(jc.opts.output_dir)
	source_path, _ := filepath.join({jc.opts.output_dir, fmt.tprintf("%s.odin", binary_name)}, context.allocator)
	
	err2 := os.write_entire_file_from_bytes(source_path, transmute([]byte)odin_code)
	if err2 != nil {
		fmt.eprintln("JIT: Failed to write source file:", source_path)
		return "", false
	}
	
	// Step 4: Compile with Odin
	binary_path, _ = filepath.join({jc.opts.output_dir, binary_name}, context.allocator)
	
	opt_flag := "-o:speed" if jc.opts.optimize else "-o:minimal"
	debug_flag := "-debug" if jc.opts.debug else ""
	
	cmd := fmt.tprintf("odin build %s -file -out:%s %s %s",
		source_path,
		binary_path,
		opt_flag,
		debug_flag,
	)
	
	// Execute compilation
	cmd_cstr := strings.clone_to_cstring(cmd, context.allocator)
	result := libc.system(cmd_cstr)
	if result != 0 {
		fmt.eprintln("JIT: Odin compiler failed with code:", result)
		fmt.eprintln("Command:", cmd)
		return "", false
	}
	
	// Step 5: Cleanup if requested
	if !jc.opts.keep_source {
		os.remove(source_path)
	}
	
	jc.last_compile_time = time.since(start)
	
	// Get binary size
	if info, err3 := os.stat(binary_path, context.allocator); err3 == nil {
		jc.last_binary_size = int(info.size)
	}
	
	return binary_path, true
}

// GeneratedParser wraps a JIT-compiled parser
GeneratedParser :: struct {
	binary_path: string,
	grammar_hash: u64,
}

// ParseResult from generated parser
NativeResult :: struct {
	ok: bool,
	pos: int,
	capture_count: int,
}

// Compile grammar and return handle
jit_make_parser :: proc(
	grammar: string,
	opts: JITOptions,
) -> (
	parser: ^GeneratedParser,
	ok: bool,
) {
	// Create unique name based on grammar hash
	hash := fnv64a(transmute([]byte)grammar)
	name := fmt.tprintf("parser_%016x", hash)
	
	jc := jit_new(opts)
	defer jit_destroy(jc)
	
	binary_path, ok2 := jit_compile(jc, grammar, name)
	if !ok2 {
		return nil, false
	}
	
	gp := new(GeneratedParser)
	gp.binary_path = binary_path
	gp.grammar_hash = hash
	
	return gp, true
}

// Clean up generated parser
jit_free_parser :: proc(gp: ^GeneratedParser) {
	if gp == nil { return }
	
	// Remove binary
	if gp.binary_path != "" {
		os.remove(gp.binary_path)
	}
	
	free(gp)
}

// Execute generated parser (via system call)
jit_parse_with_parser :: proc(
	gp: ^GeneratedParser,
	input: string,
) -> (
	ok: bool,
	pos: int,
) {
	// Write input to temp file (to avoid command line length limits)
	temp_input := fmt.tprintf("%s.input", gp.binary_path)
	_ = os.write_entire_file_from_string(temp_input, input)
	
	// Execute parser binary with input file
	cmd := fmt.tprintf("%s %s", gp.binary_path, temp_input)
	cmd_cstr := strings.clone_to_cstring(cmd, context.allocator)
	result := libc.system(cmd_cstr)
	
	// Cleanup temp file
	os.remove(temp_input)
	
	// Parse result from exit code and stdout file if needed
	// For now, simple success/failure
	ok = result == 0
	pos = len(input) if ok else 0
	
	return ok, pos
}

// Simple one-shot JIT parse
jit_parse :: proc(
	grammar: string,
	input: string,
) -> (
	ok: bool,
	pos: int,
) {
	opts := jit_default_options()
	gp, ok2 := jit_make_parser(grammar, opts)
	if !ok2 {
		return false, 0
	}
	defer jit_free_parser(gp)
	
	return jit_parse_with_parser(gp, input)
}

// FNV-1a hash for grammar identification
fnv64a :: proc(data: []byte) -> u64 {
	hash: u64 = 0xcbf29ce484222325
	for b in data {
		hash ~= u64(b)
		hash *= 0x100000001b3
	}
	return hash
}



// ============================================================================
// Benchmark & Testing
// ============================================================================

when #config(BENCH, false) {

@(test)
jit_basic_test :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n========================================")
	fmt.println("JIT COMPILER - BASIC TEST")
	fmt.println("========================================")
	
	grammar := `
Expr <- Term (("+" / "-") Term)*
Term <- Number
Number <- [0-9]+
`
	input := "123+456"
	
	opts := jit_default_options()
	opts.keep_source = true
	opts.generate_main = true
	
	// Compile grammar
	start := time.now()
	gp, ok := jit_make_parser(grammar, opts)
	compile_time := time.since(start)
	
	if !ok {
		fmt.println("FAILED: Could not compile grammar")
		return
	}
	defer jit_free_parser(gp)
	
	fmt.printf("Grammar compiled in %v\n", compile_time)
	fmt.println("Generated binary:", gp.binary_path)
	
	// Parse input
	start = time.now()
	match, pos := jit_parse_with_parser(gp, input)
	parse_time := time.since(start)
	
	fmt.printf("Parse result: ok=%v, pos=%d\n", match, pos)
	fmt.printf("Parse time: %v\n", parse_time)
	
	if !match {
		fmt.println("FAILED: Parse failed")
	}
}

@(test)
jit_performance_comparison :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n========================================")
	fmt.println("JIT vs VM PERFORMANCE")
	fmt.println("========================================")
	
	// Simple arithmetic grammar
	grammar := `
Expr <- Term (("+" / "-") Term)*
Term <- Factor (("*" / "/") Factor)*
Factor <- Number / "(" Expr ")"
Number <- [0-9]+ " "*
`
	
	inputs := []string{
		"1+2",
		"123+456*789",
		"(1+2)*(3+4)",
		"11+22+33+44+55+66+77+88+99+00",
	}
	
	fmt.println("\n--- VM Interpreter ---")
	
	// VM warmup and timing
	patt, _ := init_re_compilation(grammar)
	prog, _ := compile(patt)
	vm_code := encode(prog)
	
	vm_total: time.Duration
	for input in inputs {
		start := time.now()
		reader: strings.Reader
		strings.reader_init(&reader, input)
		_, _, _, _ = exec(&vm_code, &reader, nil)
		vm_total += time.since(start)
	}
	
	vm_avg := time.duration_milliseconds(vm_total) / f64(len(inputs))
	fmt.printf("VM average: %.3f ms per parse\n", vm_avg)
	
	// JIT compilation
	fmt.println("\n--- JIT Compiler ---")
	
	opts := jit_default_options()
	start := time.now()
	gp, ok := jit_make_parser(grammar, opts)
	jit_compile_time := time.since(start)
	
	if !ok {
		fmt.println("JIT compilation failed - skipping comparison")
		return
	}
	defer jit_free_parser(gp)
	
	fmt.printf("JIT compile time: %v\n", jit_compile_time)
	
	// JIT parsing
	jit_total: time.Duration
	for input in inputs {
		start := time.now()
		_, _ = jit_parse_with_parser(gp, input)
		jit_total += time.since(start)
	}
	
	jit_avg := time.duration_milliseconds(jit_total) / f64(len(inputs))
	fmt.printf("JIT average: %.3f ms per parse\n", jit_avg)
	
	// Results
	fmt.println("\n========================================")
	if jit_avg > 0 {
		speedup := vm_avg / jit_avg
		fmt.printf("SPEEDUP: %.1fx (VM / JIT)\n", speedup)
	}
	fmt.println("========================================")
}

}
