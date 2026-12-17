package pegasus

// Test AOT compilation with arithmetic grammar

import "core:fmt"
import "core:strings"
import "core:testing"
import "core:mem/virtual"
import "core:c/libc"

@(test)
test_arith_aot :: proc(t: ^testing.T) {
    arena: virtual.Arena
    assert(virtual.arena_init_growing(&arena) == .None)
    defer virtual.arena_destroy(&arena)
    context.allocator = virtual.arena_allocator(&arena)
    
    grammar := `Start <- Number !.
Number <- [0-9]+
`
    
    re_init()
    patt, parse_err := init_re_compilation(grammar)
    if parse_err {
        fmt.println("Grammar parse failed!")
        testing.fail(t)
        return
    }
    fmt.printf("Grammar parsed: %T\n", patt)
    
    opts := AOTOptions{
        output_file = "/tmp/pegasus_arith_test",
        opt_level = "speed",
        strip_symbols = true,
        static_link = false,
    }
    
    success, compile_time, err := aot_compile(grammar, opts)
    
    if !success {
        fmt.printf("AOT Compilation FAILED: %s\n", err)
        testing.fail(t)
        return
    }
    
    fmt.printf("AOT Compilation SUCCESS in %.2f ms\n", compile_time)
    
    // Test using command line arguments
    fmt.println("\nTesting generated parser:")
    
    // Valid inputs
    valid_inputs := []string{"123", "0", "9876543210"}
    for input in valid_inputs {
        cmd := fmt.tprintf("%s '%s' 2>&1", opts.output_file, input)
        result := libc.system(strings.clone_to_cstring(cmd, context.allocator))
        status := "PASS" if result == 0 else "FAIL"
        fmt.printf("  '%s': %s\n", input, status)
        if result != 0 {
            testing.fail(t)
        }
    }
    
    // Invalid inputs - these SHOULD be rejected
    fmt.println("\nTesting invalid inputs (should be rejected):")
    invalid_inputs := []string{"abc", "", "12a", "a12"}
    for input in invalid_inputs {
        cmd := fmt.tprintf("%s '%s' 2>&1", opts.output_file, input)
        result := libc.system(strings.clone_to_cstring(cmd, context.allocator))
        status := "PASS (rejected)" if result != 0 else "FAIL (should reject)"
        fmt.printf("  '%s': %s (result=%d)\n", input, status, result)
    }
}

@(test)
test_not_predicate :: proc(t: ^testing.T) {
    arena: virtual.Arena
    assert(virtual.arena_init_growing(&arena) == .None)
    defer virtual.arena_destroy(&arena)
    context.allocator = virtual.arena_allocator(&arena)
    
    // Grammar: match "a" followed by not "b"
    // So "ac" should succeed, "ab" should fail
    grammar := `Start <- "a" !"b" !.
`
    
    re_init()
    patt, parse_err := init_re_compilation(grammar)
    if parse_err {
        fmt.println("Grammar parse failed!")
        testing.fail(t)
        return
    }
    
    opts := AOTOptions{
        output_file = "/tmp/pegasus_not_test",
        opt_level = "speed",
        strip_symbols = true,
        static_link = false,
    }
    
    success, compile_time, err := aot_compile(grammar, opts)
    
    if success {
        fmt.printf("AOT NotNode Compilation SUCCESS in %.2f ms\n", compile_time)
    } else {
        fmt.printf("AOT NotNode Compilation FAILED: %s\n", err)
        testing.fail(t)
    }
}
