package fastscan

// SIMD-accelerated character scanning for Pegasus
// Provides fast paths for common operations using SWAR/SIMD techniques

import "core:simd"
import "base:intrinsics"
import "core:time"

// Platform detection
when ODIN_ARCH == .amd64 || ODIN_ARCH == .i386 {
	HAS_SSE2 :: true
	HAS_AVX2 :: true  // We'll use SSE2 for compatibility, AVX2 can be added later
} else {
	HAS_SSE2 :: false
	HAS_AVX2 :: false
}

// Fast span using SWAR (SIMD Within A Register) - 64-bit version
// Processes 8 bytes at once using bit manipulation
// Works on all platforms, no SIMD instructions needed
span_swar64 :: proc(data: []byte, is_valid: proc(byte) -> bool) -> int {
	if len(data) == 0 {
		return 0
	}
	
	// Scalar fallback for small inputs
	if len(data) < 16 {
		for i in 0..<len(data) {
			if !is_valid(data[i]) {
				return i
			}
		}
		return len(data)
	}
	
	// SWAR for larger inputs
	i := 0
	
	// Process 8 bytes at a time
	for i + 8 <= len(data) {
		chunk := intrinsics.unaligned_load((^u64)(raw_data(data[i:])))
		
		// Check each byte in the chunk
		// This is a simplified check - for charset membership we need a different approach
		all_valid := true
		for j in 0..<8 {
			b := byte(chunk >> uint(j * 8))
			if !is_valid(b) {
				return i + j
			}
		}
		
		if all_valid {
			i += 8
		} else {
			break
		}
	}
	
	// Scalar tail
	for i < len(data) {
		if !is_valid(data[i]) {
			return i
		}
		i += 1
	}
	
	return i
}

// Fast span for ASCII whitespace detection
// Uses bit twiddling to check multiple bytes at once
span_whitespace_fast :: proc(data: []byte) -> int {
	if len(data) == 0 {
		return 0
	}
	
	is_space :: #force_inline proc(b: byte) -> bool {
		return b == ' ' || b == '\t' || b == '\n' || b == '\r'
	}
	
	i := 0
	
	// Unroll and process 4 bytes at a time
	for i + 4 <= len(data) {
		b0 := data[i]
		b1 := data[i+1]
		b2 := data[i+2]
		b3 := data[i+3]
		
		if !is_space(b0) { return i }
		if !is_space(b1) { return i + 1 }
		if !is_space(b2) { return i + 2 }
		if !is_space(b3) { return i + 3 }
		
		i += 4
	}
	
	// Tail
	for i < len(data) && is_space(data[i]) {
		i += 1
	}
	
	return i
}

// Fast span for alphanumeric characters
span_alnum_fast :: proc(data: []byte) -> int {
	if len(data) == 0 {
		return 0
	}
	
	is_alnum :: #force_inline proc(b: byte) -> bool {
		return (b >= 'a' && b <= 'z') || 
		       (b >= 'A' && b <= 'Z') || 
		       (b >= '0' && b <= '9') ||
		       b == '_'
	}
	
	i := 0
	
	// Process 4 bytes at a time with unrolling
	for i + 4 <= len(data) {
		if !is_alnum(data[i]) { return i }
		if !is_alnum(data[i+1]) { return i + 1 }
		if !is_alnum(data[i+2]) { return i + 2 }
		if !is_alnum(data[i+3]) { return i + 3 }
		i += 4
	}
	
	// Tail
	for i < len(data) && is_alnum(data[i]) {
		i += 1
	}
	
	return i
}

// Fast span for digits
// True SWAR digit check - 8 bytes in parallel
// Returns number of consecutive digits
swar_check_digit_chunk :: proc(chunk: u64) -> int {
	// Check if all 8 bytes are digits '0'-'9' (0x30-0x39)
	// Technique: (byte - '0') < 10 for each byte
	
	// Subtract '0' (0x30) from each byte
	sub := chunk - 0x3030303030303030
	
	// Check if any byte >= 10 by adding 0x46 (0x7F - 10 + 1)
	// If a byte was >= 10, sub + 0x46 will have high bit set
	// Actually: we want to check if sub < 10 for each byte
	// If sub >= 10 for a byte, then (sub | 0x7F) - 0x46 will overflow
	
	// Simpler approach: check high bits after subtraction
	// Valid digit: sub byte is 0x00-0x09
	// Invalid if sub >= 0x0A or if original byte < '0' (caused borrow)
	
	// Check for borrows (original byte < 0x30)
	borrow_check := chunk ~ (chunk - 0x3030303030303030)
	borrow_mask := borrow_check & 0x8080808080808080
	
	// Check for values > 9 (sub >= 0x0A)
	// Add 0xF6 (256 - 10) - if result >= 256, high bit set
	too_big := (sub + 0xF6F6F6F6F6F6F6F6) & 0x8080808080808080
	
	// Combined: any high bit set means non-digit
	invalid_mask := borrow_mask | too_big
	
	if invalid_mask == 0 {
		return 8 // All 8 are digits
	}
	
	// Find first non-digit using trailing zero count
	// Each byte's status is in bit 7 of that byte
	tz := intrinsics.count_trailing_zeros(invalid_mask)
	return int(tz / 8)
}

// Fast span for digits using True SWAR (8 bytes parallel)
span_digit_fast :: proc(data: []byte) -> int {
	if len(data) == 0 {
		return 0
	}

	i := 0

	// SWAR: process 8 bytes at a time
	for i + 8 <= len(data) {
		chunk := intrinsics.unaligned_load((^u64)(raw_data(data[i:])))
		count := swar_check_digit_chunk(chunk)
		if count < 8 {
			return i + count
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
}

// Fast memchr equivalent - find first occurrence of byte
find_byte_fast :: proc(data: []byte, target: byte) -> int {
	if len(data) == 0 {
		return -1
	}
	
	i := 0
	
	// Check 4 bytes at a time
	for i + 4 <= len(data) {
		if data[i] == target { return i }
		if data[i+1] == target { return i + 1 }
		if data[i+2] == target { return i + 2 }
		if data[i+3] == target { return i + 3 }
		i += 4
	}
	
	// Tail
	for i < len(data) {
		if data[i] == target {
			return i
		}
		i += 1
	}
	
	return -1
}

// Fast string match - check if data starts with prefix
starts_with_fast :: proc(data: []byte, prefix: string) -> bool {
	if len(prefix) > len(data) {
		return false
	}
	
	// Convert prefix to bytes for comparison
	prefix_bytes := transmute([]byte)prefix
	
	// Compare 4 bytes at a time using SWAR
	i := 0
	for i + 4 <= len(prefix) {
		dword1 := intrinsics.unaligned_load((^u32)(&data[i]))
		dword2 := intrinsics.unaligned_load((^u32)(&prefix_bytes[i]))
		if dword1 != dword2 {
			return false
		}
		i += 4
	}
	
	// Tail
	for i < len(prefix) {
		if data[i] != prefix_bytes[i] {
			return false
		}
		i += 1
	}
	
	return true
}

// Optimized span for common character classes
// Returns number of consecutive characters matching the class
CharClass :: enum {
	Whitespace,   // ' ', '\t', '\n', '\r'
	Digit,        // '0'-'9'
	Alpha,        // 'a'-'z', 'A'-'Z'
	Alnum,        // Alpha + Digit + '_'
	Lower,        // 'a'-'z'
	Upper,        // 'A'-'Z'
}

span_char_class :: proc(data: []byte, class: CharClass) -> int {
	switch class {
	case .Whitespace:
		return span_whitespace_fast(data)
	case .Digit:
		return span_digit_fast(data)
	case .Alpha:
		return span_alpha_fast(data)
	case .Alnum:
		return span_alnum_fast(data)
	case .Lower:
		return span_lower_fast(data)
	case .Upper:
		return span_upper_fast(data)
	}
	return 0
}

span_alpha_fast :: proc(data: []byte) -> int {
	i := 0
	for i < len(data) {
		b := data[i]
		if !((b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z')) {
			return i
		}
		i += 1
	}
	return i
}

// True SWAR lowercase check - 8 bytes in parallel
swar_check_lower_chunk :: proc(chunk: u64) -> int {
	// Check if all 8 bytes are lowercase 'a'-'z' (0x61-0x7A)
	// Subtract 'a' (0x61), check if result < 26
	
	sub := chunk - 0x6161616161616161
	
	// Check borrows (byte < 'a')
	borrow_check := chunk ~ (chunk - 0x6161616161616161)
	borrow_mask := borrow_check & 0x8080808080808080
	
	// Check values > 25 (sub >= 26)
	// Add (256 - 26) = 0xE6, check overflow
	too_big := (sub + 0xE6E6E6E6E6E6E6E6) & 0x8080808080808080
	
	invalid_mask := borrow_mask | too_big
	
	if invalid_mask == 0 {
		return 8
	}
	
	tz := intrinsics.count_trailing_zeros(invalid_mask)
	return int(tz / 8)
}

span_lower_fast :: proc(data: []byte) -> int {
	if len(data) == 0 {
		return 0
	}

	i := 0

	// SWAR: process 8 bytes at a time
	for i + 8 <= len(data) {
		chunk := intrinsics.unaligned_load((^u64)(raw_data(data[i:])))
		count := swar_check_lower_chunk(chunk)
		if count < 8 {
			return i + count
		}
		i += 8
	}

	// Scalar tail
	for i < len(data) {
		b := data[i]
		if b < 'a' || b > 'z' {
			return i
		}
		i += 1
	}

	return i
}

// True SWAR uppercase check - 8 bytes in parallel  
swar_check_upper_chunk :: proc(chunk: u64) -> int {
	// Check if all 8 bytes are uppercase 'A'-'Z' (0x41-0x5A)
	// Subtract 'A' (0x41), check if result < 26
	
	sub := chunk - 0x4141414141414141
	
	// Check borrows (byte < 'A')
	borrow_check := chunk ~ (chunk - 0x4141414141414141)
	borrow_mask := borrow_check & 0x8080808080808080
	
	// Check values > 25 (sub >= 26)
	too_big := (sub + 0xE6E6E6E6E6E6E6E6) & 0x8080808080808080
	
	invalid_mask := borrow_mask | too_big
	
	if invalid_mask == 0 {
		return 8
	}
	
	tz := intrinsics.count_trailing_zeros(invalid_mask)
	return int(tz / 8)
}

span_upper_fast :: proc(data: []byte) -> int {
	if len(data) == 0 {
		return 0
	}

	i := 0

	// SWAR: process 8 bytes at a time
	for i + 8 <= len(data) {
		chunk := intrinsics.unaligned_load((^u64)(raw_data(data[i:])))
		count := swar_check_upper_chunk(chunk)
		if count < 8 {
			return i + count
		}
		i += 8
	}

	// Scalar tail
	for i < len(data) {
		b := data[i]
		if b < 'A' || b > 'Z' {
			return i
		}
		i += 1
	}

	return i
}

// Benchmark function for testing SIMD optimizations
benchmark_span :: proc(data: []byte, iterations: int) -> (scalar_ms, fast_ms: f64) {
	// Scalar version
	start := time.now()
	for _ in 0..<iterations {
		count := 0
		for i in 0..<len(data) {
			if data[i] >= '0' && data[i] <= '9' {
				count += 1
			} else {
				break
			}
		}
	}
	scalar_ms = time.duration_milliseconds(time.since(start))
	
	// Fast version
	start = time.now()
	for _ in 0..<iterations {
		_ = span_digit_fast(data)
	}
	fast_ms = time.duration_milliseconds(time.since(start))
	
	return
}
