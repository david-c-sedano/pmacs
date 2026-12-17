package pegasus

// Arena-based allocation for high-performance parsing
// Eliminates per-operation allocations during parsing

import "core:mem/virtual"
import "core:mem"
import "memo"

// ParseArena provides bump allocation for all parse-time data
// Reduces GC pressure and improves cache locality
ParseArena :: struct {
	base: virtual.Arena,
	// Pre-sized pools for common allocations
	capture_pool:   CapturePool,
	stack_pool:     StackPool,
	cap_array_pool: CapArrayPool,
}

// Size constants tuned for typical JS parsing
MAX_CAPTURES_PER_PARSE :: 10_000
MAX_STACK_DEPTH :: 1_000
MAX_CAP_ARRAYS :: 5_000

// CapturePool pre-allocates capture structures
CapturePool :: struct {
	prealloc: []memo.Capture,
	used:     int,
}

// CapArrayPool for capture arrays (the dynamic arrays inside StackEntry)
CapArrayPool :: struct {
	arrays: [MAX_CAP_ARRAYS][dynamic]^memo.Capture,
	used:   int,
}

// StackPool for backtracking stack entries
StackPool :: struct {
	prealloc: []StackPoolEntry,
	used:     int,
}

// StackPoolEntry mirrors StackEntry for pool allocation
StackPoolEntry :: struct {
	stype:      StackKind,
	ret:        int,
	btrack:     StackBacktrack,
	memoized:   StackMemo,
	capt_start: int,  // Index into arena capture list
	capt_count: int,  // Number of captures
}

// CapturePool API
capture_pool_init :: proc(pool: ^CapturePool, arena: ^virtual.Arena) {
	base, _ := virtual.arena_alloc(arena, size_of(memo.Capture) * MAX_CAPTURES_PER_PARSE, align_of(memo.Capture))
	pool.prealloc = mem.slice_ptr(cast(^memo.Capture)raw_data(base), MAX_CAPTURES_PER_PARSE)
	pool.used = 0
}

capture_pool_acquire :: proc(pool: ^CapturePool, arena: ^virtual.Arena) -> ^memo.Capture {
	if pool.used < len(pool.prealloc) {
		cap := &pool.prealloc[pool.used]
		pool.used += 1
		return cap
	}
	// Fall back to arena allocation
	base, _ := virtual.arena_alloc(arena, size_of(memo.Capture), align_of(memo.Capture))
	return cast(^memo.Capture)raw_data(base)
}

capture_pool_reset :: proc(pool: ^CapturePool) {
	pool.used = 0
}

// StackPool API
stack_pool_init :: proc(pool: ^StackPool, arena: ^virtual.Arena) {
	base, _ := virtual.arena_alloc(arena, size_of(StackPoolEntry) * MAX_STACK_DEPTH, align_of(StackPoolEntry))
	pool.prealloc = mem.slice_ptr(cast(^StackPoolEntry)raw_data(base), MAX_STACK_DEPTH)
	pool.used = 0
}

stack_pool_acquire :: proc(pool: ^StackPool, arena: ^virtual.Arena) -> ^StackPoolEntry {
	if pool.used < len(pool.prealloc) {
		entry := &pool.prealloc[pool.used]
		pool.used += 1
		return entry
	}
	base, _ := virtual.arena_alloc(arena, size_of(StackPoolEntry), align_of(StackPoolEntry))
	return cast(^StackPoolEntry)raw_data(base)
}

stack_pool_reset :: proc(pool: ^StackPool) {
	pool.used = 0
}

// CapArrayPool API
cap_array_pool_init :: proc(pool: ^CapArrayPool) {
	pool.used = 0
	// Arrays initialized on demand
}

cap_array_pool_acquire :: proc(pool: ^CapArrayPool, arena: ^virtual.Arena) -> [dynamic]^memo.Capture {
	if pool.used < MAX_CAP_ARRAYS {
		arr := &pool.arrays[pool.used]
		pool.used += 1
		// Always initialize on first use - zero-sized array indicates uninitialized
		// We track via a separate flag or just always re-make if empty
		if len(arr) == 0 {
			arr^ = make([dynamic]^memo.Capture, virtual.arena_allocator(arena))
		} else {
			clear(arr)
		}
		return arr^
	}
	// Fallback
	return make([dynamic]^memo.Capture, virtual.arena_allocator(arena))
}

cap_array_pool_reset :: proc(pool: ^CapArrayPool) {
	pool.used = 0
}

// ParseArena API
parse_arena_init :: proc(a: ^ParseArena, block_size: int = 16 * 1024 * 1024) -> bool {
	err := virtual.arena_init_growing(&a.base, uint(block_size))
	if err != .None {
		return false
	}
	capture_pool_init(&a.capture_pool, &a.base)
	stack_pool_init(&a.stack_pool, &a.base)
	cap_array_pool_init(&a.cap_array_pool)
	return true
}

parse_arena_destroy :: proc(a: ^ParseArena) {
	virtual.arena_destroy(&a.base)
}

parse_arena_reset :: proc(a: ^ParseArena) {
	virtual.arena_free_all(&a.base)
	capture_pool_reset(&a.capture_pool)
	stack_pool_reset(&a.stack_pool)
	cap_array_pool_reset(&a.cap_array_pool)
}

// Bump allocation from arena
parse_arena_alloc :: proc(a: ^ParseArena, size, align: int) -> rawptr {
	base, _ := virtual.arena_alloc(&a.base, uint(size), uint(align))
	return raw_data(base)
}

// Get arena allocator
parse_arena_allocator :: proc(a: ^ParseArena) -> mem.Allocator {
	return virtual.arena_allocator(&a.base)
}

// Helper: Allocate capture from arena
arena_capture_new :: proc(a: ^ParseArena, id, start, length: int, children: []^memo.Capture) -> ^memo.Capture {
	cap := capture_pool_acquire(&a.capture_pool, &a.base)
	cap.id = i32(id)
	cap.typ = .Node
	cap.off = start
	cap.length = length
	cap.children = children
	cap.ment = nil
	return cap
}

// Helper: Allocate stack entry from pool
arena_stack_push :: proc(a: ^ParseArena, kind: StackKind) -> ^StackPoolEntry {
	entry := stack_pool_acquire(&a.stack_pool, &a.base)
	entry.stype = kind
	entry.capt_start = 0
	entry.capt_count = 0
	return entry
}
