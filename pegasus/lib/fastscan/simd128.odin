package fastscan

// 128-bit SIMD (NEON on ARM, SSE on x86) character scanning
// Processes 16 bytes at once for 2x throughput vs SWAR (8 bytes)

import "core:simd"
import "base:intrinsics"
import "core:time"

// 16-byte vector types
Vec16 :: #simd[16]u8

// Check if bytes are ASCII digits using SIMD
// Returns 0-16: count of consecutive digits starting from position 0
simd_count_digits :: proc(data: []byte) -> int {
	if len(data) < 16 {
		// Scalar fallback for small inputs
		count := 0
		for count < len(data) {
			b := data[count]
			if b < '0' || b > '9' {
				break
			}
			count += 1
		}
		return count
	}
	
	// Load 16 bytes into SIMD register
	v := intrinsics.unaligned_load((^Vec16)(raw_data(data)))
	
	// Create comparison vectors for '0' and '9'
	zero := Vec16{0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30}
	nine := Vec16{0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39}
	
	// Compare: v >= '0' && v <= '9'
	ge_zero := simd.lanes_ge(v, zero)
	le_nine := simd.lanes_le(v, nine)
	is_digit := ge_zero & le_nine
	
	// Extract 16-bit mask (each byte's MSB)
	mask := simd.extract_msbs(is_digit)
	mask_u16 := transmute(u16)mask
	
	// If all 16 are digits, return 16
	if mask_u16 == 0xFFFF {
		return 16
	}
	
	// Count trailing ones (consecutive digits from start)
	// Invert to find first zero
	inv_mask := ~mask_u16
	if inv_mask == 0 {
		return 16
	}
	
	// Count trailing zeros in inverted mask = count of consecutive ones
	return int(intrinsics.count_trailing_zeros(inv_mask))
}

// Check if bytes are ASCII lowercase
simd_count_lower :: proc(data: []byte) -> int {
	if len(data) < 16 {
		count := 0
		for count < len(data) {
			b := data[count]
			if b < 'a' || b > 'z' {
				break
			}
			count += 1
		}
		return count
	}
	
	v := intrinsics.unaligned_load((^Vec16)(raw_data(data)))
	
	a := Vec16{0x61, 0x61, 0x61, 0x61, 0x61, 0x61, 0x61, 0x61, 0x61, 0x61, 0x61, 0x61, 0x61, 0x61, 0x61, 0x61}
	z := Vec16{0x7A, 0x7A, 0x7A, 0x7A, 0x7A, 0x7A, 0x7A, 0x7A, 0x7A, 0x7A, 0x7A, 0x7A, 0x7A, 0x7A, 0x7A, 0x7A}
	
	ge_a := simd.lanes_ge(v, a)
	le_z := simd.lanes_le(v, z)
	is_lower := ge_a & le_z
	
	mask := simd.extract_msbs(is_lower)
	mask_u16 := transmute(u16)mask
	
	if mask_u16 == 0xFFFF {
		return 16
	}
	
	inv_mask := ~mask_u16
	if inv_mask == 0 {
		return 16
	}
	
	return int(intrinsics.count_trailing_zeros(inv_mask))
}

// Check if bytes are ASCII uppercase
simd_count_upper :: proc(data: []byte) -> int {
	if len(data) < 16 {
		count := 0
		for count < len(data) {
			b := data[count]
			if b < 'A' || b > 'Z' {
				break
			}
			count += 1
		}
		return count
	}
	
	v := intrinsics.unaligned_load((^Vec16)(raw_data(data)))
	
	A := Vec16{0x41, 0x41, 0x41, 0x41, 0x41, 0x41, 0x41, 0x41, 0x41, 0x41, 0x41, 0x41, 0x41, 0x41, 0x41, 0x41}
	Z := Vec16{0x5A, 0x5A, 0x5A, 0x5A, 0x5A, 0x5A, 0x5A, 0x5A, 0x5A, 0x5A, 0x5A, 0x5A, 0x5A, 0x5A, 0x5A, 0x5A}
	
	ge_A := simd.lanes_ge(v, A)
	le_Z := simd.lanes_le(v, Z)
	is_upper := ge_A & le_Z
	
	mask := simd.extract_msbs(is_upper)
	mask_u16 := transmute(u16)mask
	
	if mask_u16 == 0xFFFF {
		return 16
	}
	
	inv_mask := ~mask_u16
	if inv_mask == 0 {
		return 16
	}
	
	return int(intrinsics.count_trailing_zeros(inv_mask))
}

// Check if bytes are whitespace (space, tab, newline, carriage return)
simd_count_whitespace :: proc(data: []byte) -> int {
	if len(data) < 16 {
		count := 0
		for count < len(data) {
			b := data[count]
			if !(b == ' ' || b == '\t' || b == '\n' || b == '\r') {
				break
			}
			count += 1
		}
		return count
	}
	
	v := intrinsics.unaligned_load((^Vec16)(raw_data(data)))
	
	// Whitespace: 0x20 (space), 0x09 (tab), 0x0A (newline), 0x0D (CR)
	space := Vec16{0x20, 0x20, 0x20, 0x20, 0x20, 0x20, 0x20, 0x20, 0x20, 0x20, 0x20, 0x20, 0x20, 0x20, 0x20, 0x20}
	tab := Vec16{0x09, 0x09, 0x09, 0x09, 0x09, 0x09, 0x09, 0x09, 0x09, 0x09, 0x09, 0x09, 0x09, 0x09, 0x09, 0x09}
	newline := Vec16{0x0A, 0x0A, 0x0A, 0x0A, 0x0A, 0x0A, 0x0A, 0x0A, 0x0A, 0x0A, 0x0A, 0x0A, 0x0A, 0x0A, 0x0A, 0x0A}
	cr := Vec16{0x0D, 0x0D, 0x0D, 0x0D, 0x0D, 0x0D, 0x0D, 0x0D, 0x0D, 0x0D, 0x0D, 0x0D, 0x0D, 0x0D, 0x0D, 0x0D}
	
	is_space := simd.lanes_eq(v, space)
	is_tab := simd.lanes_eq(v, tab)
	is_newline := simd.lanes_eq(v, newline)
	is_cr := simd.lanes_eq(v, cr)
	
	is_ws := is_space | is_tab | is_newline | is_cr
	
	mask := simd.extract_msbs(is_ws)
	mask_u16: u16 = transmute(u16)mask
	
	if mask_u16 == 0xFFFF {
		return 16
	}
	
	inv_mask: u16 = ~mask_u16
	if inv_mask == 0 {
		return 16
	}
	
	return int(intrinsics.count_trailing_zeros(inv_mask))
}

// Span using 128-bit SIMD (16 bytes at a time)
// Returns total count of consecutive matching characters
span_digit_simd128 :: proc(data: []byte) -> int {
	if len(data) < 32 {
		return span_digit_fast(data)  // Use SWAR for small inputs
	}
	
	i := 0
	
	// Process 16 bytes at a time with SIMD
	for i + 16 <= len(data) {
		count := simd_count_digits(data[i:])
		if count < 16 {
			return i + count
		}
		i += 16
	}
	
	// Tail: try SWAR for remaining 8+ bytes
	if i + 8 <= len(data) {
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

span_lower_simd128 :: proc(data: []byte) -> int {
	if len(data) < 32 {
		return span_lower_fast(data)
	}
	
	i := 0
	for i + 16 <= len(data) {
		count := simd_count_lower(data[i:])
		if count < 16 {
			return i + count
		}
		i += 16
	}
	
	for i < len(data) {
		b := data[i]
		if b < 'a' || b > 'z' {
			return i
		}
		i += 1
	}
	return i
}

span_upper_simd128 :: proc(data: []byte) -> int {
	if len(data) < 32 {
		return span_upper_fast(data)
	}
	
	i := 0
	for i + 16 <= len(data) {
		count := simd_count_upper(data[i:])
		if count < 16 {
			return i + count
		}
		i += 16
	}
	
	for i < len(data) {
		b := data[i]
		if b < 'A' || b > 'Z' {
			return i
		}
		i += 1
	}
	return i
}

span_whitespace_simd128 :: proc(data: []byte) -> int {
	if len(data) < 32 {
		return span_whitespace_fast(data)
	}
	
	i := 0
	for i + 16 <= len(data) {
		count := simd_count_whitespace(data[i:])
		if count < 16 {
			return i + count
		}
		i += 16
	}
	
	for i < len(data) {
		b := data[i]
		if !(b == ' ' || b == '\t' || b == '\n' || b == '\r') {
			return i
		}
		i += 1
	}
	return i
}

// High-level SIMD128 span selector
span_simd128 :: proc(data: []byte, class: CharClass) -> int {
	switch class {
	case .Digit:
		return span_digit_simd128(data)
	case .Lower:
		return span_lower_simd128(data)
	case .Upper:
		return span_upper_simd128(data)
	case .Whitespace:
		return span_whitespace_simd128(data)
	case .Alpha:
		// Combine lower + upper
		lower := span_lower_simd128(data)
		upper := span_upper_simd128(data)
		if lower > 0 { return lower }
		return upper
	case .Alnum:
		// Use existing alnum implementation
		return span_alnum_fast(data)
	}
	return 0
}

// Benchmark: SIMD128 vs SWAR
benchmark_simd128_vs_swar :: proc(data: []byte, iterations: int) -> (swar_ms, simd_ms: f64) {
	// SWAR benchmark
	start := time.now()
	for _ in 0..<iterations {
		_ = span_digit_fast(data)
	}
	swar_ms = time.duration_milliseconds(time.since(start))
	
	// SIMD128 benchmark
	start = time.now()
	for _ in 0..<iterations {
		_ = span_digit_simd128(data)
	}
	simd_ms = time.duration_milliseconds(time.since(start))
	
	return
}
