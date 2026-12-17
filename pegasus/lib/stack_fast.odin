package pegasus

// Fast stack implementation optimized for Choice/Commit backtracking
// Uses inline storage for shallow backtracking (most common case)
// Falls back to dynamic array for deep recursion

import "input"

// Fast backtrack entry - minimal size for hot path
FastBtrack :: struct {
	ip:  int,
	off: int,
}

// FastStack provides inline storage for first N backtrack entries
// This covers 90%+ of parsing scenarios without heap allocation
FastStack :: struct {
	// Inline storage for fast path (first 8 backtrack entries)
	inline:      [8]FastBtrack,
	inline_len:  int,
	
	// Overflow to dynamic array for deep backtracking
	overflow:    [dynamic]FastBtrack,
	
	// Captures are handled separately (less frequent)
	capt:        [dynamic]CaptureEntry,
}

CaptureEntry :: struct {
	captures: []int // capture IDs or indices
}

// Initialize a fast stack (heap allocates the dynamic arrays)
faststack_new :: proc() -> ^FastStack {
	s := new(FastStack)
	s.inline_len = 0
	s.overflow = make([dynamic]FastBtrack, 0, 8)
	s.capt = make([dynamic]CaptureEntry, 0)
	return s
}

// Push a backtrack entry - hot path
faststack_push_btrack :: #force_inline proc(s: ^FastStack, b: FastBtrack) {
	// Try inline first (fast path)
	if s.inline_len < len(s.inline) {
		s.inline[s.inline_len] = b
		s.inline_len += 1
		return
	}
	// Overflow to dynamic array
	append(&s.overflow, b)
}

// Pop a backtrack entry - hot path  
faststack_pop_btrack :: #force_inline proc(s: ^FastStack) -> (FastBtrack, bool) {
	// Try overflow first (LIFO - overflow was pushed after inline was full)
	if len(s.overflow) > 0 {
		return pop(&s.overflow), true
	}
	// Then try inline
	if s.inline_len > 0 {
		s.inline_len -= 1
		return s.inline[s.inline_len], true
	}
	return FastBtrack{}, false
}

// Fast failure handler using iterative approach
faststack_failure_handler :: #force_inline proc(
	s: ^FastStack,
	ip: ^int,
	src: ^input.Input,
) -> bool {
	for {
		bt, ok := faststack_pop_btrack(s)
		if !ok {
			return false // No more backtrack entries - match failed
		}
		// Restore state
		ip^ = bt.ip
		input.seek_to(src, bt.off)
		return true
	}
}

// Reset for reuse (keeps allocations)
faststack_reset :: proc(s: ^FastStack) {
	s.inline_len = 0
	clear(&s.overflow)
	clear(&s.capt)
}

// Destroy and free
faststack_destroy :: proc(s: ^FastStack) {
	delete(s.overflow)
	delete(s.capt)
	free(s)
}

// Stats for profiling
faststack_stats :: proc(s: ^FastStack) -> (inline_used: int, overflow_used: int) {
	return s.inline_len, len(s.overflow)
}
