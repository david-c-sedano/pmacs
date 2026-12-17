package metal

// Metal Implementation - REAL GPU Acceleration
// This is the actual implementation, not just concepts

import "core:fmt"
import "core:os"
import "core:strings"
import "core:c/libc"

// Set to true to enable Metal GPU acceleration
// Requires libmetal_bridge.dylib to be built and available
METAL_BRIDGE_BUILT :: true

// Metal availability check
when ODIN_OS == .Darwin && METAL_BRIDGE_BUILT {
    MetalAvailable :: true
} else {
    MetalAvailable :: false
}

// MetalDevice wraps MTLDevice
MetalDevice :: struct {
    handle: rawptr,  // id<MTLDevice>
    name: string,
    is_low_power: bool,
    is_removable: bool,
}

// MetalCommandQueue for submitting work
MetalCommandQueue :: struct {
    device: ^MetalDevice,
    handle: rawptr,  // id<MTLCommandQueue>
}

// MetalBuffer for GPU memory
MetalBuffer :: struct {
    device: ^MetalDevice,
    handle: rawptr,  // id<MTLBuffer>
    size: int,
    contents: rawptr,  // void* - CPU-accessible if shared
}

// MetalComputePipelineState for shaders
MetalComputePipeline :: struct {
    device: ^MetalDevice,
    handle: rawptr,  // id<MTLComputePipelineState>
    function_name: string,
    max_threads_per_threadgroup: int,
}

// MetalContext is the main handle for GPU operations
MetalContext :: struct {
    device: MetalDevice,
    queue: MetalCommandQueue,
    
    // Pre-compiled pipelines
    scan_digits_pipeline: MetalComputePipeline,
    scan_alphanumeric_pipeline: MetalComputePipeline,
    scan_whitespace_pipeline: MetalComputePipeline,
    
    // Statistics
    bytes_uploaded: int,
    bytes_downloaded: int,
    kernels_launched: int,
    
    // Configuration
    min_gpu_size: int,  // Minimum input size to use GPU
}

// Create Metal context
metal_context_create :: proc(ctx: ^MetalContext) -> bool {
    when !MetalAvailable {
        fmt.println("⚠️  Metal not available on this platform")
        return false
    }
    
    // Try to create system default Metal device
    device_handle := metal_create_system_default_device()
    if device_handle == nil {
        fmt.println("❌ No Metal device found")
        return false
    }
    
    ctx.device.handle = device_handle
    ctx.device.name = string(metal_device_get_name(device_handle))
    ctx.device.is_low_power = metal_device_is_low_power(device_handle)
    ctx.device.is_removable = metal_device_is_removable(device_handle)
    
    // Create command queue
    queue_handle := metal_device_new_command_queue(device_handle)
    if queue_handle == nil {
        fmt.println("❌ Failed to create Metal command queue")
        return false
    }
    ctx.queue.device = &ctx.device
    ctx.queue.handle = queue_handle
    
    // Compile shaders
    if !metal_compile_shaders(ctx) {
        fmt.println("❌ Failed to compile Metal shaders")
        return false
    }
    
    ctx.min_gpu_size = 4096  // 4KB minimum for GPU processing
    
    fmt.printf("✅ Metal context created: %s\n", ctx.device.name)
    fmt.printf("   Low power: %v, Removable: %v\n", ctx.device.is_low_power, ctx.device.is_removable)
    
    return true
}

// Destroy Metal context
metal_context_destroy :: proc(ctx: ^MetalContext) {
    // Release resources
    if ctx.scan_digits_pipeline.handle != nil {
        metal_release_pipeline(&ctx.scan_digits_pipeline)
    }
    if ctx.scan_alphanumeric_pipeline.handle != nil {
        metal_release_pipeline(&ctx.scan_alphanumeric_pipeline)
    }
    if ctx.scan_whitespace_pipeline.handle != nil {
        metal_release_pipeline(&ctx.scan_whitespace_pipeline)
    }
    
    if ctx.queue.handle != nil {
        metal_release_object(ctx.queue.handle)
    }
    if ctx.device.handle != nil {
        metal_release_object(ctx.device.handle)
    }
}

// Metal shader source code
METAL_SHADER_SOURCE :: `
#include <metal_stdlib>
using namespace metal;

// Kernel: Scan for consecutive digits [0-9]
// Returns match count in parallel
kernel void scan_digits(
    device const char* input [[ buffer(0) ]],
    device atomic_int* result [[ buffer(1) ]],
    constant int& start_pos [[ buffer(2) ]],
    constant int& max_len [[ buffer(3) ]],
    uint2 gid [[ thread_position_in_grid ]],
    uint2 grid_size [[ threads_per_grid ]])
{
    int global_id = gid.y * grid_size.x + gid.x;
    int pos = start_pos + global_id;
    
    if (pos >= max_len) return;
    
    char c = input[pos];
    bool is_digit = (c >= '0' && c <= '9');
    
    // Atomic add to count matches
    if (is_digit) {
        atomic_fetch_add_explicit(result, 1, memory_order_relaxed);
    }
}

// Kernel: Scan for alphanumeric
kernel void scan_alphanumeric(
    device const char* input [[ buffer(0) ]],
    device atomic_int* result [[ buffer(1) ]],
    constant int& start_pos [[ buffer(2) ]],
    constant int& max_len [[ buffer(3) ]],
    uint2 gid [[ thread_position_in_grid ]])
{
    int global_id = gid.y * 1024 + gid.x;  // Assuming 1024 width
    int pos = start_pos + global_id;
    
    if (pos >= max_len) return;
    
    char c = input[pos];
    bool is_alnum = (c >= '0' && c <= '9') || 
                    (c >= 'a' && c <= 'z') || 
                    (c >= 'A' && c <= 'Z');
    
    if (is_alnum) {
        atomic_fetch_add_explicit(result, 1, memory_order_relaxed);
    }
}

// Kernel: Scan for whitespace
kernel void scan_whitespace(
    device const char* input [[ buffer(0) ]],
    device atomic_int* result [[ buffer(1) ]],
    constant int& start_pos [[ buffer(2) ]],
    constant int& max_len [[ buffer(3) ]],
    uint2 gid [[ thread_position_in_grid ]])
{
    int pos = start_pos + int(gid.x);
    
    if (pos >= max_len) return;
    
    char c = input[pos];
    bool is_space = (c == ' ' || c == '\t' || c == '\n' || c == '\r');
    
    if (is_space) {
        atomic_fetch_add_explicit(result, 1, memory_order_relaxed);
    }
}

// Kernel: Parallel prefix sum for finding sequence boundaries
// Uses parallel scan algorithm
kernel void parallel_prefix_sum(
    device int* data [[ buffer(0) ]],
    constant int& length [[ buffer(1) ]],
    uint2 gid [[ thread_position_in_grid ]],
    uint2 lid [[ thread_position_in_threadgroup ]],
    uint2 group_size [[ threads_per_threadgroup ]])
{
    // Shared memory for threadgroup reduction
    threadgroup int shared[1024];  // Max threadgroup size
    
    int local_id = lid.x;
    int global_id = gid.x;
    
    // Load into shared memory
    if (global_id < length) {
        shared[local_id] = data[global_id];
    } else {
        shared[local_id] = 0;
    }
    
    threadgroup_barrier(mem_flags::mem_threadgroup);
    
    // Up-sweep phase (reduction)
    for (int stride = 1; stride < group_size.x; stride *= 2) {
        int index = (local_id + 1) * stride * 2 - 1;
        if (index < group_size.x) {
            shared[index] += shared[index - stride];
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    
    // Down-sweep phase
    if (local_id == 0) {
        shared[group_size.x - 1] = 0;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    
    for (int stride = group_size.x / 2; stride > 0; stride /= 2) {
        int index = (local_id + 1) * stride * 2 - 1;
        if (index < group_size.x) {
            int temp = shared[index - stride];
            shared[index - stride] = shared[index];
            shared[index] += temp;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    
    // Write back
    if (global_id < length) {
        data[global_id] = shared[local_id];
    }
}
`

// Compile Metal shaders at runtime
metal_compile_shaders :: proc(ctx: ^MetalContext) -> bool {
    when !MetalAvailable {
        return false
    }
    
    // Write shader source to temp file
    shader_path := "/tmp/pegasus_metal_shaders.metal"
    shader_bytes := transmute([]byte)string(METAL_SHADER_SOURCE)
    err := os.write_entire_file_from_bytes(shader_path, shader_bytes)
    if err != nil {
        fmt.println("❌ Failed to write shader file")
        return false
    }
    
    // Compile with metal command line tool
    metallib_path := "/tmp/pegasus_metal.metallib"
    cmd := fmt.tprintf("xcrun -sdk macosx metal -c %s -o /tmp/pegasus_metal.air && xcrun -sdk macosx metallib /tmp/pegasus_metal.air -o %s",
                       shader_path, metallib_path)
    
    result := libc.system(strings.clone_to_cstring(cmd, context.allocator))
    if result != 0 {
        fmt.println("❌ Failed to compile Metal shaders")
        fmt.println("   Make sure you have Xcode command line tools installed:")
        fmt.println("   xcode-select --install")
        return false
    }
    
    // Load metallib
    library := metal_device_new_library(ctx.device.handle, strings.clone_to_cstring(metallib_path, context.allocator))
    if library == nil {
        fmt.println("❌ Failed to load Metal library")
        return false
    }
    
    // Create compute pipelines
    ctx.scan_digits_pipeline = metal_create_pipeline(ctx, library, "scan_digits")
    ctx.scan_alphanumeric_pipeline = metal_create_pipeline(ctx, library, "scan_alphanumeric")
    ctx.scan_whitespace_pipeline = metal_create_pipeline(ctx, library, "scan_whitespace")
    
    metal_release_object(library)
    
    if ctx.scan_digits_pipeline.handle == nil {
        return false
    }
    
    fmt.println("✅ Metal shaders compiled successfully")
    return true
}

// Create compute pipeline for a function
metal_create_pipeline :: proc(ctx: ^MetalContext, library: rawptr, function_name: string) -> MetalComputePipeline {
    pipeline: MetalComputePipeline
    pipeline.device = &ctx.device
    pipeline.function_name = function_name
    
    // Get function from library
    func_handle := metal_library_new_function(library, strings.clone_to_cstring(function_name, context.allocator))
    if func_handle == nil {
        fmt.printf("❌ Function %s not found in library\n", function_name)
        return pipeline
    }
    
    // Create pipeline state
    pipeline.handle = metal_device_new_compute_pipeline(ctx.device.handle, func_handle)
    if pipeline.handle == nil {
        fmt.printf("❌ Failed to create pipeline for %s\n", function_name)
        metal_release_object(func_handle)
        return pipeline
    }
    
    // Get max threads per threadgroup
    pipeline.max_threads_per_threadgroup = metal_pipeline_max_threads(pipeline.handle)
    
    metal_release_object(func_handle)
    
    return pipeline
}

// GPU-accelerated digit scanning
metal_scan_digits :: proc(ctx: ^MetalContext, input: []byte, start_pos: int) -> int {
    when !MetalAvailable {
        return cpu_scan_digits_fallback(input, start_pos)
    }
    
    if len(input) - start_pos < ctx.min_gpu_size {
        return cpu_scan_digits_fallback(input, start_pos)
    }
    
    max_len := len(input) - start_pos
    
    // Create buffers
    STORAGE_MODE_SHARED :: 0
    input_buffer := metal_device_new_buffer(ctx.device.handle, len(input), STORAGE_MODE_SHARED)
    if input_buffer == nil {
        return cpu_scan_digits_fallback(input, start_pos)
    }
    defer metal_release_object(input_buffer)
    
    // Copy input to GPU
    metal_buffer_contents_copy(input_buffer, input)
    ctx.bytes_uploaded += len(input)
    
    // Create result buffer (single int, initialized to 0)
    result_buffer := metal_device_new_buffer(ctx.device.handle, size_of(int), STORAGE_MODE_SHARED)
    if result_buffer == nil {
        return cpu_scan_digits_fallback(input, start_pos)
    }
    defer metal_release_object(result_buffer)
    
    // Initialize result to 0
    metal_buffer_clear(result_buffer, 0)
    
    // Create command encoder
    command_buffer := metal_queue_command_buffer(ctx.queue.handle)
    encoder := metal_command_buffer_compute_encoder(command_buffer)
    
    // Set pipeline
    metal_encoder_set_compute_pipeline(encoder, ctx.scan_digits_pipeline.handle)
    
    // Set buffers
    metal_encoder_set_buffer(encoder, 0, input_buffer, 0)
    metal_encoder_set_buffer(encoder, 1, result_buffer, 0)
    metal_encoder_set_int(encoder, 2, start_pos)
    metal_encoder_set_int(encoder, 3, max_len)
    
    // Dispatch
    threads_per_group := ctx.scan_digits_pipeline.max_threads_per_threadgroup
    num_groups := (max_len + threads_per_group - 1) / threads_per_group
    
    metal_encoder_dispatch_threads(encoder, num_groups * threads_per_group, threads_per_group)
    
    // End encoding and commit
    metal_encoder_end_encoding(encoder)
    metal_command_buffer_commit(command_buffer)
    metal_command_buffer_wait_until_completed(command_buffer)
    
    // Read result
    result := metal_buffer_read_int(result_buffer)
    ctx.bytes_downloaded += size_of(int)
    ctx.kernels_launched += 1
    
    metal_release_object(command_buffer)
    
    return result
}

// CPU fallback
cpu_scan_digits_fallback :: proc(input: []byte, start_pos: int) -> int {
    count := 0
    for i := start_pos; i < len(input); i += 1 {
        c := input[i]
        if c >= '0' && c <= '9' {
            count += 1
        } else {
            break
        }
    }
    return count
}

// Print Metal statistics
metal_print_stats_ctx :: proc(ctx: ^MetalContext) {
    fmt.println("\n📊 Metal GPU Statistics:")
    fmt.printf("   Device: %s\n", ctx.device.name)
    fmt.printf("   Kernels launched: %d\n", ctx.kernels_launched)
    fmt.printf("   Bytes uploaded: %d\n", ctx.bytes_uploaded)
    fmt.printf("   Bytes downloaded: %d\n", ctx.bytes_downloaded)
    fmt.printf("   Min GPU size threshold: %d bytes\n", ctx.min_gpu_size)
}

// Foreign function declarations for Metal C API
// These would be linked against Metal.framework

when METAL_BRIDGE_BUILT {
@(default_calling_convention="c")
foreign {
    // Metal device
    metal_create_system_default_device :: proc() -> rawptr ---
    metal_device_get_name :: proc(device: rawptr) -> cstring ---
    metal_device_is_low_power :: proc(device: rawptr) -> bool ---
    metal_device_is_removable :: proc(device: rawptr) -> bool ---
    metal_device_new_command_queue :: proc(device: rawptr) -> rawptr ---
    metal_device_new_buffer :: proc(device: rawptr, length: int, options: int) -> rawptr ---
    metal_device_new_library :: proc(device: rawptr, path: cstring) -> rawptr ---
    metal_device_new_compute_pipeline :: proc(device: rawptr, function: rawptr) -> rawptr ---
    
    // Library
    metal_library_new_function :: proc(library: rawptr, name: cstring) -> rawptr ---
    
    // Pipeline
    metal_pipeline_max_threads :: proc(pipeline: rawptr) -> int ---
    
    // Buffer
    metal_buffer_contents :: proc(buffer: rawptr) -> rawptr ---
    metal_buffer_did_modify_range :: proc(buffer: rawptr, start: int, length: int) ---
    
    // Command queue/buffer
    metal_queue_command_buffer :: proc(queue: rawptr) -> rawptr ---
    metal_command_buffer_compute_encoder :: proc(cmd_buffer: rawptr) -> rawptr ---
    metal_command_buffer_commit :: proc(cmd_buffer: rawptr) ---
    metal_command_buffer_wait_until_completed :: proc(cmd_buffer: rawptr) ---
    
    // Compute encoder
    metal_encoder_set_compute_pipeline :: proc(encoder: rawptr, pipeline: rawptr) ---
    metal_encoder_set_buffer :: proc(encoder: rawptr, index: int, buffer: rawptr, offset: int) ---
    metal_encoder_set_int :: proc(encoder: rawptr, index: int, value: int) ---
    metal_encoder_dispatch_threads :: proc(encoder: rawptr, num_threads: int, threads_per_group: int) ---
    metal_encoder_end_encoding :: proc(encoder: rawptr) ---
    
    // Object lifecycle
    metal_retain_object :: proc(obj: rawptr) ---
    metal_release_object :: proc(obj: rawptr) ---
}

// Buffer utilities
metal_buffer_contents_copy :: proc(buffer: rawptr, data: []byte) {
    ptr := metal_buffer_contents(buffer)
    if ptr != nil {
        libc.memcpy(ptr, raw_data(data), len(data))
    }
}

metal_buffer_clear :: proc(buffer: rawptr, value: int) {
    ptr := metal_buffer_contents(buffer)
    if ptr != nil {
        (cast(^int)ptr)^ = value
    }
}

metal_buffer_read_int :: proc(buffer: rawptr) -> int {
    ptr := metal_buffer_contents(buffer)
    if ptr != nil {
        return (cast(^int)ptr)^
    }
    return 0
}

metal_release_pipeline :: proc(pipeline: ^MetalComputePipeline) {
    if pipeline.handle != nil {
        metal_release_object(pipeline.handle)
        pipeline.handle = nil
    }
}
} // when METAL_BRIDGE_BUILT
