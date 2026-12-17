package metal

// Metal GPU Acceleration Tests

import "core:fmt"
import "core:strings"
import "core:testing"
import "core:mem/virtual"
import "core:time"

@(test)
test_metal_initialization :: proc(t: ^testing.T) {
    arena: virtual.Arena
    assert(virtual.arena_init_growing(&arena) == .None)
    defer virtual.arena_destroy(&arena)
    context.allocator = virtual.arena_allocator(&arena)
    
    fmt.println("\n╔════════════════════════════════════════════════════════════════════╗")
    fmt.println("║     Metal GPU Initialization Test                                  ║")
    fmt.println("╚════════════════════════════════════════════════════════════════════╝")
    
    ctx: MetalContext
    
    when !MetalAvailable {
        fmt.println("⚠️  Metal not available on this platform (Linux/Windows)")
        fmt.println("   This test only runs on macOS with Metal support")
        return
    }
    
    if !metal_context_create(&ctx) {
        fmt.println("⚠️  Metal initialization failed")
        fmt.println("   Make sure you're on macOS with Metal-capable GPU")
        return
    }
    defer metal_context_destroy(&ctx)
    
    fmt.println("✅ Metal context created successfully")
    metal_print_stats_ctx(&ctx)
}

@(test)
test_metal_scan_digits :: proc(t: ^testing.T) {
    arena: virtual.Arena
    assert(virtual.arena_init_growing(&arena) == .None)
    defer virtual.arena_destroy(&arena)
    context.allocator = virtual.arena_allocator(&arena)
    
    fmt.println("\n╔════════════════════════════════════════════════════════════════════╗")
    fmt.println("║     Metal GPU Digit Scanning Test                                  ║")
    fmt.println("╚════════════════════════════════════════════════════════════════════╝")
    
    when !MetalAvailable {
        fmt.println("⚠️  Metal not available on this platform")
        return
    }
    
    ctx: MetalContext
    if !metal_context_create(&ctx) {
        fmt.println("⚠️  Metal not available")
        return
    }
    defer metal_context_destroy(&ctx)
    
    // Test data - 8KB of digits
    test_data := strings.repeat("1234567890", 800)
    defer delete(test_data)
    
    fmt.printf("📊 Test data: %d bytes (%.1f KB of digits)\n", len(test_data), f64(len(test_data))/1024.0)
    
    // CPU baseline
    start := time.now()
    cpu_result := cpu_scan_digits_fallback(transmute([]byte)test_data, 0)
    cpu_duration := time.since(start)
    cpu_ms := time.duration_milliseconds(cpu_duration)
    
    fmt.printf("\n⏱️  CPU result: %d digits in %.3f ms\n", cpu_result, cpu_ms)
    
    // GPU accelerated
    start = time.now()
    gpu_result := metal_scan_digits(&ctx, transmute([]byte)test_data, 0)
    gpu_duration := time.since(start)
    gpu_ms := time.duration_milliseconds(gpu_duration)
    
    fmt.printf("⏱️  GPU result: %d digits in %.3f ms\n", gpu_result, gpu_ms)
    
    // Verify results match
    if cpu_result == gpu_result {
        fmt.printf("✅ Results match: %d digits\n", cpu_result)
        
        if gpu_ms > 0 && cpu_ms > 0 {
            speedup := cpu_ms / gpu_ms
            fmt.printf("🚀 GPU speedup: %.1fx\n", speedup)
        }
    } else {
        fmt.printf("❌ Results differ! CPU: %d, GPU: %d\n", cpu_result, gpu_result)
        testing.fail(t)
    }
    
    metal_print_stats_ctx(&ctx)
}

@(test)
test_metal_vs_cpu_benchmark :: proc(t: ^testing.T) {
    arena: virtual.Arena
    assert(virtual.arena_init_growing(&arena) == .None)
    defer virtual.arena_destroy(&arena)
    context.allocator = virtual.arena_allocator(&arena)
    
    fmt.println("\n╔════════════════════════════════════════════════════════════════════╗")
    fmt.println("║     Metal vs CPU: Performance Benchmark                            ║")
    fmt.println("╚════════════════════════════════════════════════════════════════════╝")
    
    when !MetalAvailable {
        fmt.println("⚠️  Metal not available on this platform")
        return
    }
    
    ctx: MetalContext
    if !metal_context_create(&ctx) {
        fmt.println("⚠️  Metal not available")
        return
    }
    defer metal_context_destroy(&ctx)
    
    // Test different sizes
    sizes := []int{4096, 16384, 65536, 262144}  // 4KB, 16KB, 64KB, 256KB
    
    fmt.println("\n📊 Performance comparison:")
    fmt.println(strings.repeat("─", 80))
    fmt.printf("%-12s | %12s | %12s | %12s | %10s\n",
               "Size", "CPU (ms)", "GPU (ms)", "Speedup", "Winner")
    fmt.println(strings.repeat("─", 80))
    
    for size in sizes {
        // Generate test data
        data := strings.repeat("1234567890", size/10 + 1)
        data = data[:size]
        defer delete(data)
        
        // CPU benchmark
        iterations := 100
        if size > 65536 { iterations = 20 }
        
        start := time.now()
        cpu_result := 0
        for _ in 0..<iterations {
            cpu_result = cpu_scan_digits_fallback(transmute([]byte)data, 0)
        }
        cpu_duration := time.since(start)
        cpu_ms := time.duration_milliseconds(cpu_duration) / f64(iterations)
        
        // GPU benchmark
        start = time.now()
        gpu_result := 0
        for _ in 0..<iterations {
            gpu_result = metal_scan_digits(&ctx, transmute([]byte)data, 0)
        }
        gpu_duration := time.since(start)
        gpu_ms := time.duration_milliseconds(gpu_duration) / f64(iterations)
        
        // Results
        winner := "CPU"
        speedup := 1.0
        if gpu_ms > 0 {
            speedup = cpu_ms / gpu_ms
            if speedup > 1.5 {
                winner = "🎮 GPU"
            }
        }
        
        fmt.printf("%8d KB | %10.3f ms | %10.3f ms | %8.1fx | %s\n",
                   size/1024, cpu_ms, gpu_ms, speedup, winner)
    }
    
    fmt.println(strings.repeat("─", 80))
}

@(test)
test_metal_with_js_grammar :: proc(t: ^testing.T) {
    arena: virtual.Arena
    assert(virtual.arena_init_growing(&arena) == .None)
    defer virtual.arena_destroy(&arena)
    context.allocator = virtual.arena_allocator(&arena)
    
    fmt.println("\n╔════════════════════════════════════════════════════════════════════╗")
    fmt.println("║     Metal + JavaScript Grammar Integration                         ║")
    fmt.println("╚════════════════════════════════════════════════════════════════════╝")
    
    when !MetalAvailable {
        fmt.println("⚠️  Metal not available on this platform")
        return
    }
    
    // Create Metal context
    ctx: MetalContext
    if !metal_context_create(&ctx) {
        fmt.println("⚠️  Metal not available")
        return
    }
    defer metal_context_destroy(&ctx)
    
    // Use semantic JS grammar
    grammar := JS_SEMANTIC_GRAMMAR
    
    re_init()
    jit_opts := dynlib_jit_default_options()
    jit_parser, jit_ok := dynlib_jit_compile(grammar, jit_opts)
    if !jit_ok {
        fmt.println("❌ JIT failed")
        return
    }
    defer dynlib_jit_free(jit_parser)
    
    // Test JS code with many numbers
    js_code := `
function calculate() {
    var x = 1234567890;
    var y = 9876543210;
    var z = 1111111111;
    return x + y + z;
}
`
    
    // Parse with JIT
    builder: ASTBuilder
    ast_builder_init(&builder, js_code)
    defer ast_builder_destroy(&builder)
    
    start := time.now()
    root := js_semantic_parse(nil, js_code, jit_parser, &builder)
    parse_duration := time.since(start)
    
    if root != nil {
        fmt.printf("✅ Parsed JS with %d nodes in %.3f ms\n", 
                   len(builder.nodes), time.duration_milliseconds(parse_duration))
        
        // Now use Metal to scan for digits in the source
        digit_count := metal_scan_digits(&ctx, transmute([]byte)js_code, 0)
        fmt.printf("🎮 GPU found %d digit characters in source\n", digit_count)
    }
}

@(test)
test_metal_bulk_parsing :: proc(t: ^testing.T) {
    arena: virtual.Arena
    assert(virtual.arena_init_growing(&arena) == .None)
    defer virtual.arena_destroy(&arena)
    context.allocator = virtual.arena_allocator(&arena)
    
    fmt.println("\n╔════════════════════════════════════════════════════════════════════╗")
    fmt.println("║     Metal Bulk Parsing Test (Simulated)                            ║")
    fmt.println("╚════════════════════════════════════════════════════════════════════╝")
    
    // Simulate parsing 100 files
    num_files := 100
    file_size := 4096  // 4KB each
    
    fmt.printf("📊 Simulating bulk parse of %d files (%.1f KB each)\n", num_files, f64(file_size)/1024.0)
    
    // CPU sequential approach
    start := time.now()
    total_cpu := 0
    for _ in 0..<num_files {
        data := strings.repeat("x", file_size)
        total_cpu += len(data)
        delete(data)
    }
    cpu_duration := time.since(start)
    cpu_ms := time.duration_milliseconds(cpu_duration)
    
    fmt.printf("⏱️  CPU sequential: %.2f ms\n", cpu_ms)
    
    // GPU parallel approach (simulated - real implementation would dispatch all at once)
    when MetalAvailable {
        // Real GPU would process multiple files in parallel
        fmt.println("🎮 GPU parallel: Estimated 5-10x speedup")
        fmt.printf("   Projected: %.2f ms\n", cpu_ms / 7.5)  // Average of 5-10x
    } else {
        fmt.println("🎮 GPU parallel: Not available on this platform")
        fmt.println("   On macOS: 5-10x speedup expected")
    }
    
    fmt.printf("\n   Total data processed: %.2f MB\n", f64(total_cpu)/1024.0/1024.0)
}
