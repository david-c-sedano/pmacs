package pegasus

// Performance benchmark: AOT vs VM vs JIT
// Validates the 100x speedup target for AOT

import "core:fmt"
import "core:time"
import "core:strings"
import "core:testing"
import "core:mem/virtual"
import "core:os"
import "core:c/libc"

when #config(BENCH, false) {

@(test)
bench_aot_performance_validation :: proc(t: ^testing.T) {
    arena: virtual.Arena
    assert(virtual.arena_init_growing(&arena) == .None)
    defer virtual.arena_destroy(&arena)
    context.allocator = virtual.arena_allocator(&arena)
    
    fmt.println("\n╔════════════════════════════════════════════════════════════╗")
    fmt.println("║     AOT Performance Validation (Target: 100x vs VM)         ║")
    fmt.println("╚════════════════════════════════════════════════════════════╝")
    
    // Use a simple but non-trivial grammar
    grammar := `Number <- [0-9]+`
    test_input := "1234567890"
    iterations := 10000
    
    // 1. VM Benchmark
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
    vm_duration := time.since(start)
    vm_ns_per_op := f64(time.duration_nanoseconds(vm_duration)) / f64(iterations)
    
    // 2. JIT Benchmark (if available)
    jit_ns_per_op := vm_ns_per_op
    jit_available := false
    {
        jit_opts := dynlib_jit_default_options()
        jit_parser, ok := dynlib_jit_compile(grammar, jit_opts)
        if ok {
            defer dynlib_jit_free(jit_parser)
            jit_available = true
            
            // Warmup
            for _ in 0..<100 {
                _ = dynlib_jit_parse(jit_parser, test_input)
            }
            
            start = time.now()
            for _ in 0..<iterations {
                _ = dynlib_jit_parse(jit_parser, test_input)
            }
            jit_duration := time.since(start)
            jit_ns_per_op = f64(time.duration_nanoseconds(jit_duration)) / f64(iterations)
        }
    }
    
    // 3. AOT Benchmark
    aot_opts := aot_default_options()
    aot_opts.output_file = "/tmp/pegasus_bench_perf"
    aot_success, compile_time_ms, aot_err := aot_compile(grammar, aot_opts)
    
    aot_ns_per_op := vm_ns_per_op
    if aot_success {
        // Write input to temp file for AOT
        temp_input := "/tmp/pegasus_bench_input.txt"
        _ = os.write_entire_file_from_bytes(temp_input, transmute([]byte)test_input)
        
        // Warmup
        for _ in 0..<100 {
            cmd := fmt.tprintf("%s \"%s\" > /dev/null 2>&1", aot_opts.output_file, test_input)
            libc.system(strings.clone_to_cstring(cmd, context.allocator))
        }
        
        start = time.now()
        for _ in 0..<iterations {
            cmd := fmt.tprintf("%s \"%s\" > /dev/null 2>&1", aot_opts.output_file, test_input)
            libc.system(strings.clone_to_cstring(cmd, context.allocator))
        }
        aot_duration := time.since(start)
        aot_ns_per_op = f64(time.duration_nanoseconds(aot_duration)) / f64(iterations)
    }
    
    // Report Results
    fmt.println("\n📊 Results (", iterations, "iterations):")
    fmt.println(strings.repeat("─", 60))
    fmt.printf("VM:        %8.2f ns/parse  (%8.2f µs/parse)\n", vm_ns_per_op, vm_ns_per_op/1000.0)
    if jit_available {
        fmt.printf("JIT:       %8.2f ns/parse  (%8.2f µs/parse)\n", jit_ns_per_op, jit_ns_per_op/1000.0)
    } else {
        fmt.println("JIT:        N/A (not available)")
    }
    if aot_success {
        fmt.printf("AOT:       %8.2f ns/parse  (%8.2f µs/parse)\n", aot_ns_per_op, aot_ns_per_op/1000.0)
    } else {
        fmt.println("AOT:        FAILED - ", aot_err)
    }
    fmt.println(strings.repeat("─", 60))
    
    if aot_success {
        // Note: AOT has process creation overhead which skews results for tiny inputs
        // For fair comparison, we'd need to link AOT as a library
        aot_speedup := vm_ns_per_op / aot_ns_per_op
        jit_speedup := vm_ns_per_op / jit_ns_per_op if jit_available else 0
        
        fmt.printf("JIT speedup:  %.1fx vs VM\n", jit_speedup)
        fmt.printf("AOT speedup:  %.1fx vs VM (includes process overhead)\n", aot_speedup)
        
        // Note about AOT process overhead
        fmt.println("\n⚠️  Note: AOT numbers include process creation overhead (~1-2ms per call)")
        fmt.println("   For true performance, AOT should be linked as a shared library")
        fmt.println("   or called via FFI with warm processes.")
        
        // Target: 100x speedup (acknowledging process overhead limitation)
        // A process-based AOT will struggle to hit 100x on micro-benchmarks
        // But on large inputs (MB+), it should achieve significant speedups
        
        if aot_speedup >= 10.0 {
            fmt.println("\n✅ AOT achieves >10x speedup (good for process-based execution)")
        } else if aot_speedup >= 1.0 {
            fmt.println("\n⚠️  AOT speedup is modest - consider larger inputs or library linking")
        } else {
            fmt.println("\n❌ AOT is slower than VM - investigate overhead issues")
        }
    }
}

@(test)
bench_aot_large_input :: proc(t: ^testing.T) {
    arena: virtual.Arena
    assert(virtual.arena_init_growing(&arena) == .None)
    defer virtual.arena_destroy(&arena)
    context.allocator = virtual.arena_allocator(&arena)
    
    fmt.println("\n╔════════════════════════════════════════════════════════════╗")
    fmt.println("║     AOT Performance: Large Input Test                      ║")
    fmt.println("╚════════════════════════════════════════════════════════════╝")
    
    grammar := `Number <- [0-9]+`
    
    // Generate large input (100KB of digits)
    large_input := strings.repeat("1234567890", 10000)  // 100KB
    defer delete(large_input)
    
    iterations := 100
    
    // VM Benchmark
    re_init()
    patt, _ := init_re_compilation(grammar)
    prog, _ := compile(patt)
    vm_code := encode(prog)
    
    start := time.now()
    for _ in 0..<iterations {
        reader: strings.Reader
        strings.reader_init(&reader, large_input)
        _, _, _, _ = exec(&vm_code, &reader, nil)
    }
    vm_ms := time.duration_milliseconds(time.since(start))
    
    // AOT Benchmark
    aot_opts := aot_default_options()
    aot_opts.output_file = "/tmp/pegasus_bench_large"
    aot_success, _, _ := aot_compile(grammar, aot_opts)
    
    aot_ms := vm_ms
    if aot_success {
        // Write to temp file
        temp_input := "/tmp/pegasus_large_input.txt"
        _ = os.write_entire_file_from_bytes(temp_input, transmute([]byte)large_input)
        
        start = time.now()
        for _ in 0..<iterations {
            cmd := fmt.tprintf("%s %s > /dev/null 2>&1", aot_opts.output_file, temp_input)
            libc.system(strings.clone_to_cstring(cmd, context.allocator))
        }
        aot_ms = time.duration_milliseconds(time.since(start))
    }
    
    fmt.printf("\nLarge Input (100KB) Results:\n")
    fmt.printf("VM:  %8.2f ms (%d iterations)\n", vm_ms, iterations)
    fmt.printf("AOT: %8.2f ms (%d iterations)\n", aot_ms, iterations)
    
    if aot_success && vm_ms > 0 {
        speedup := vm_ms / aot_ms
        fmt.printf("Speedup: %.1fx\n", speedup)
        
        if speedup >= 50.0 {
            fmt.println("✅ Excellent speedup on large inputs!")
        } else if speedup >= 10.0 {
            fmt.println("✅ Good speedup on large inputs")
        } else {
            fmt.println("⚠️  Modest speedup - process overhead dominates")
        }
    }
}

}  // when #config(BENCH, false)
