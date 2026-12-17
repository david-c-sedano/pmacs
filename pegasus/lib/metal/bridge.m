// Metal C Bridge for Pegasus GPU Acceleration
// Wraps Objective-C Metal APIs in C functions callable from Odin

#import <Metal/Metal.h>
#import <Foundation/Foundation.h>
#include <stdlib.h>
#include <string.h>

// MARK: - Device

void* metal_create_system_default_device(void) {
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        return (__bridge_retained void*)device;
    }
}

const char* metal_device_get_name(void* device) {
    id<MTLDevice> mtlDevice = (__bridge id<MTLDevice>)device;
    return [[mtlDevice name] UTF8String];
}

bool metal_device_is_low_power(void* device) {
    id<MTLDevice> mtlDevice = (__bridge id<MTLDevice>)device;
    return [mtlDevice isLowPower];
}

bool metal_device_is_removable(void* device) {
    id<MTLDevice> mtlDevice = (__bridge id<MTLDevice>)device;
    return [mtlDevice isRemovable];
}

// MARK: - Command Queue

void* metal_device_new_command_queue(void* device) {
    id<MTLDevice> mtlDevice = (__bridge id<MTLDevice>)device;
    id<MTLCommandQueue> queue = [mtlDevice newCommandQueue];
    return (__bridge_retained void*)queue;
}

// MARK: - Buffer

typedef enum {
    MetalStorageModeShared = 0,
    MetalStorageModeManaged = 1,
    MetalStorageModePrivate = 2
} MetalStorageMode;

void* metal_device_new_buffer(void* device, unsigned long length, int options) {
    id<MTLDevice> mtlDevice = (__bridge id<MTLDevice>)device;
    MTLResourceOptions mtlOptions = MTLResourceStorageModeShared;
    
    switch (options) {
        case 0: mtlOptions = MTLResourceStorageModeShared; break;
        case 1: mtlOptions = MTLResourceStorageModeManaged; break;
        case 2: mtlOptions = MTLResourceStorageModePrivate; break;
    }
    
    id<MTLBuffer> buffer = [mtlDevice newBufferWithLength:length options:mtlOptions];
    return (__bridge_retained void*)buffer;
}

void* metal_buffer_contents(void* buffer) {
    id<MTLBuffer> mtlBuffer = (__bridge id<MTLBuffer>)buffer;
    return [mtlBuffer contents];
}

void metal_buffer_did_modify_range(void* buffer, unsigned long start, unsigned long length) {
    id<MTLBuffer> mtlBuffer = (__bridge id<MTLBuffer>)buffer;
    [mtlBuffer didModifyRange:NSMakeRange(start, length)];
}

// MARK: - Library

void* metal_device_new_library(void* device, const char* path) {
    @autoreleasepool {
        id<MTLDevice> mtlDevice = (__bridge id<MTLDevice>)device;
        NSString* nsPath = [NSString stringWithUTF8String:path];
        NSError* error = nil;
        
        id<MTLLibrary> library = [mtlDevice newLibraryWithFile:nsPath error:&error];
        
        if (error) {
            NSLog(@"Error loading Metal library: %@", error);
            return NULL;
        }
        
        return (__bridge_retained void*)library;
    }
}

void* metal_library_new_function(void* library, const char* name) {
    id<MTLLibrary> mtlLibrary = (__bridge id<MTLLibrary>)library;
    NSString* nsName = [NSString stringWithUTF8String:name];
    id<MTLFunction> function = [mtlLibrary newFunctionWithName:nsName];
    return (__bridge_retained void*)function;
}

// MARK: - Compute Pipeline

void* metal_device_new_compute_pipeline(void* device, void* function) {
    id<MTLDevice> mtlDevice = (__bridge id<MTLDevice>)device;
    id<MTLFunction> mtlFunction = (__bridge id<MTLFunction>)function;
    
    NSError* error = nil;
    id<MTLComputePipelineState> pipeline = [mtlDevice newComputePipelineStateWithFunction:mtlFunction error:&error];
    
    if (error) {
        NSLog(@"Error creating compute pipeline: %@", error);
        return NULL;
    }
    
    return (__bridge_retained void*)pipeline;
}

unsigned long metal_pipeline_max_threads(void* pipeline) {
    id<MTLComputePipelineState> mtlPipeline = (__bridge id<MTLComputePipelineState>)pipeline;
    return [mtlPipeline maxTotalThreadsPerThreadgroup];
}

// MARK: - Command Buffer & Encoder

void* metal_queue_command_buffer(void* queue) {
    id<MTLCommandQueue> mtlQueue = (__bridge id<MTLCommandQueue>)queue;
    id<MTLCommandBuffer> buffer = [mtlQueue commandBuffer];
    return (__bridge_retained void*)buffer;
}

void* metal_command_buffer_compute_encoder(void* cmd_buffer) {
    id<MTLCommandBuffer> mtlBuffer = (__bridge id<MTLCommandBuffer>)cmd_buffer;
    id<MTLComputeCommandEncoder> encoder = [mtlBuffer computeCommandEncoder];
    return (__bridge_retained void*)encoder;
}

void metal_command_buffer_commit(void* cmd_buffer) {
    id<MTLCommandBuffer> mtlBuffer = (__bridge id<MTLCommandBuffer>)cmd_buffer;
    [mtlBuffer commit];
}

void metal_command_buffer_wait_until_completed(void* cmd_buffer) {
    id<MTLCommandBuffer> mtlBuffer = (__bridge id<MTLCommandBuffer>)cmd_buffer;
    [mtlBuffer waitUntilCompleted];
}

// MARK: - Compute Encoder

void metal_encoder_set_compute_pipeline(void* encoder, void* pipeline) {
    id<MTLComputeCommandEncoder> mtlEncoder = (__bridge id<MTLComputeCommandEncoder>)encoder;
    id<MTLComputePipelineState> mtlPipeline = (__bridge id<MTLComputePipelineState>)pipeline;
    [mtlEncoder setComputePipelineState:mtlPipeline];
}

void metal_encoder_set_buffer(void* encoder, unsigned long index, void* buffer, unsigned long offset) {
    id<MTLComputeCommandEncoder> mtlEncoder = (__bridge id<MTLComputeCommandEncoder>)encoder;
    id<MTLBuffer> mtlBuffer = (__bridge id<MTLBuffer>)buffer;
    [mtlEncoder setBuffer:mtlBuffer offset:offset atIndex:index];
}

void metal_encoder_set_int(void* encoder, unsigned long index, int value) {
    id<MTLComputeCommandEncoder> mtlEncoder = (__bridge id<MTLComputeCommandEncoder>)encoder;
    [mtlEncoder setBytes:&value length:sizeof(int) atIndex:index];
}

void metal_encoder_dispatch_threads(void* encoder, unsigned long num_threads, unsigned long threads_per_group) {
    id<MTLComputeCommandEncoder> mtlEncoder = (__bridge id<MTLComputeCommandEncoder>)encoder;
    
    MTLSize threadsPerThreadgroup = MTLSizeMake(threads_per_group, 1, 1);
    MTLSize threadsPerGrid = MTLSizeMake(num_threads, 1, 1);
    
    [mtlEncoder dispatchThreads:threadsPerGrid threadsPerThreadgroup:threadsPerThreadgroup];
}

void metal_encoder_end_encoding(void* encoder) {
    id<MTLComputeCommandEncoder> mtlEncoder = (__bridge id<MTLComputeCommandEncoder>)encoder;
    [mtlEncoder endEncoding];
}

// MARK: - Object Lifecycle

void metal_retain_object(void* obj) {
    id mtlObj = (__bridge id)obj;
    // ARC handles retain automatically with __bridge_retained
    (void)mtlObj;
}

void metal_release_object(void* obj) {
    id mtlObj = (__bridge_transfer id)obj;
    // ARC releases automatically with __bridge_transfer
    (void)mtlObj;
}

// MARK: - Shader Compilation Helper

int metal_compile_shaders(const char* source_path, const char* output_path) {
    @autoreleasepool {
        NSString* srcPath = [NSString stringWithUTF8String:source_path];
        NSString* outPath = [NSString stringWithUTF8String:output_path];
        NSString* airPath = [outPath stringByAppendingString:@".air"];
        
        // Compile .metal to .air
        NSTask* compileTask = [[NSTask alloc] init];
        [compileTask setLaunchPath:@"/usr/bin/xcrun"];
        [compileTask setArguments:@[@"-sdk", @"macosx", @"metal", @"-c", srcPath, @"-o", airPath]];
        
        [compileTask launch];
        [compileTask waitUntilExit];
        
        if ([compileTask terminationStatus] != 0) {
            return -1;
        }
        
        // Create .metallib from .air
        NSTask* libTask = [[NSTask alloc] init];
        [libTask setLaunchPath:@"/usr/bin/xcrun"];
        [libTask setArguments:@[@"-sdk", @"macosx", @"metallib", airPath, @"-o", outPath]];
        
        [libTask launch];
        [libTask waitUntilExit];
        
        // Clean up .air file
        [[NSFileManager defaultManager] removeItemAtPath:airPath error:nil];
        
        return [libTask terminationStatus];
    }
}
