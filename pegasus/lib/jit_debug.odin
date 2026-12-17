package pegasus

// Debug version of JIT to test code generation

import "core:fmt"
import "core:strings"
import "core:os"
import "core:path/filepath"
import "core:mem/virtual"

when #config(DEBUG_JIT, false) {

@(test)
jit_debug_codegen :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	fmt.println("\n========================================")
	fmt.println("JIT DEBUG - CODE GENERATION TEST")
	fmt.println("========================================")
	
	// Minimal grammar
	grammar := `Start <- "hello"`
	
	// Parse grammar
	patt, err := init_re_compilation(grammar)
	if err {
		fmt.println("Failed to parse grammar")
		return
	}
	
	// Generate code
	opts := CodeGenOptions{
		package_name = "test_parser",
		generate_main = false,
		optimize = false,
	}
	
	code := generate_odin_code(patt, opts)
	
	// Print the generated code
	fmt.println("\n--- GENERATED CODE ---")
	fmt.println(code)
	fmt.println("--- END CODE ---")
	
	// Save to file for inspection
	err2 := os.write_entire_file_from_string("generated/debug_test.odin", code)
	if err2 != nil {
		fmt.println("Failed to write file:", err2)
	}
}

}

import "core:testing"
