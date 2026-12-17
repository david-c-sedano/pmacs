package fastscan

// 256-bit SIMD (AVX2 on x86) character scanning
// Processes 32 bytes at once for 2x throughput vs SIMD128 (16 bytes)
// Note: Only available on x86_64 with AVX2 support

import "core:simd"
import "base:intrinsics"
import "core:time"
import "core:fmt"
import "core:strings"

// 32-byte vector type (only used on x86 with AVX2)
Vec32 :: #simd[32]u8

// Platform-specific SIMD256 implementation
// On x86 with AVX2: uses 32-byte vectors
// On other platforms: falls back to SIMD128

// Check if bytes are ASCII digits using 256-bit SIMD
simd256_count_digits :: proc(data: []byte) -> int {
	// Platform check at runtime for x86
	when ODIN_ARCH == .amd64 || ODIN_ARCH == .i386 {
		if len(data) < 32 {
			return simd_count_digits(data)
		}
		
		// Load 32 bytes
		v := intrinsics.unaligned_load((^Vec32)(raw_data(data)))
		
		// Broadcast comparison values
		zero := Vec32{0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30,
					0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30}
		nine := Vec32{0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39,
					0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39}
		
		// Compare: v >= '0' && v <= '9'
		ge_zero := simd.lanes_ge(v, zero)
		le_nine := simd.lanes_le(v, nine)
		is_digit := ge_zero & le_nine
		
		// Extract mask and count
		mask := simd.extract_msbs(is_digit)
		mask_u32: u32 = transmute(u32)mask
		
		if mask_u32 == 0xFFFFFFFF {
			return 32
		}
		
		inv_mask: u32 = ~mask_u32
		if inv_mask == 0 {
			return 32
		}
		
		return int(intrinsics.count_trailing_zeros(inv_mask))
	} else {
		// Fallback to SIMD128 on non-x86 platforms
		return simd_count_digits(data)
	}
}

// Span using 256-bit SIMD
span_digit_simd256 :: proc(data: []byte) -> int {
	when ODIN_ARCH == .amd64 || ODIN_ARCH == .i386 {
		if len(data) < 64 {
			return span_digit_simd128(data)
		}
		
		i := 0
		
		// Process 32 bytes at a time
		for i + 32 <= len(data) {
			count := simd256_count_digits(data[i:])
			if count < 32 {
				return i + count
			}
			i += 32
		}
		
		// Fall back to SIMD128 for remaining
		if i + 16 <= len(data) {
			count16 := simd_count_digits(data[i:])
			if count16 < 16 {
				return i + count16
			}
			i += 16
		}
		
		// Fall back to SWAR
		if i + 8 <= len(data) {
			chunk := intrinsics.unaligned_load((^u64)(raw_data(data[i:])))
			count8 := swar_check_digit_chunk(chunk)
			if count8 < 8 {
				return i + count8
			}
			i += 8
		}
		
		// Scalar tail
		for i < len(data) {
			b := data[i]
			if b < '0' || b > '9' {
				return i
			}
			i += 1
		}
		
		return i
	} else {
		// On non-x86, just use SIMD128
		return span_digit_simd128(data)
	}
}

// Auto-detect best SIMD level and use appropriate function
span_auto :: proc(data: []byte, class: CharClass) -> int {
	when ODIN_ARCH == .amd64 || ODIN_ARCH == .i386 {
		// On x86, try SIMD256 for digits, fall back to SIMD128
		if class == .Digit && len(data) >= 64 {
			return span_digit_simd256(data)
		}
	}
	// Default to SIMD128
	return span_simd128(data, class)
}

// Benchmark comparison between SIMD128 and SIMD256
benchmark_simd256 :: proc(data: []byte, iterations: int) {
	fmt.println("\n╔══════════════════════════════════════════════════════════╗")
	fmt.println("║           SIMD128 vs SIMD256 COMPARISON                  ║")
	fmt.println("╠══════════════════════════════════════════════════════════╣")
	
	// SIMD128 benchmark
	start := time.now()
	for _ in 0..<iterations {
		_ = span_digit_simd128(data)
	}
	simd128_ms := time.duration_milliseconds(time.since(start))
	
	// SIMD256 benchmark (or SIMD128 on non-x86)
	start = time.now()
	for _ in 0..<iterations {
		_ = span_digit_simd256(data)
	}
	simd256_ms := time.duration_milliseconds(time.since(start))
	
	speedup := simd128_ms / simd256_ms
	
	fmt.printf("%-12s | %10.2f ms\n", "SIMD128", simd128_ms)
	fmt.printf("%-12s | %10.2f ms | %.1fx\n", "SIMD256", simd256_ms, speedup)
	fmt.println("╚══════════════════════════════════════════════════════════╝")
}
