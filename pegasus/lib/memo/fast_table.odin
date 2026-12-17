package memo

// Fast lock-free memoization table using open addressing hash table.
// Replaces the interval tree + mutex approach for O(1) lookups without contention.

import "core:sync"
import "core:mem"

// MemoEntry stores a single memoized parse result
// Packed into 16 bytes for cache-line efficiency
MemoEntry :: struct {
	key: u64,       // (rule_id << 32) | position
	result: u32,    // encoded: (success << 31) | (length << 15) | count
	pad: u32,       // alignment
}

// FastMemoTable uses open addressing with linear probing
// Thread-safe for readers, single-writer (or use thread-local tables)
FastMemoTable :: struct {
	entries: []MemoEntry,
	mask: u32,      // size - 1 for fast modulo
	count: u32,     // number of entries
	threshold: int, // minimum examined bytes to memoize
}

// Create a new fast memo table with capacity for ~2^16 entries (covers most cases)
// Can grow dynamically if needed
fast_table_new :: proc(threshold: int) -> ^FastMemoTable {
	t := new(FastMemoTable)
	t.threshold = threshold
	
	// Start with 64K entries, grow if needed
	size := u32(65536)
	t.entries = make([]MemoEntry, size)
	t.mask = size - 1
	t.count = 0
	
	return t
}

// Hash function: good mixing for (rule_id, position) pairs
fast_table_hash :: proc(id, pos: int) -> u32 {
	h := (u64(id) << 32) | u64(pos)
	// SplitMix64 mixing
	h = h + 0x9e3779b97f4a7c15
	h = (h ~ (h >> 30)) * 0xbf58476d1ce4e5b9
	h = (h ~ (h >> 27)) * 0x94d049bb133111eb
	h = h ~ (h >> 31)
	return u32(h)
}

// Lookup an entry - O(1), no locks needed for single-threaded use
fast_table_get :: proc(t: ^FastMemoTable, id, pos: int) -> (length, count: int, found: bool) {
	if t == nil || t.entries == nil {
		return 0, 0, false
	}
	
	hash := fast_table_hash(id, pos)
	idx := hash & t.mask
	
	// Linear probing with bound
	for probe in u32(0)..<t.mask {
		slot_idx := (idx + probe) & t.mask
		entry := &t.entries[slot_idx]
		
		// Empty slot - not found
		if entry.key == 0 {
			return 0, 0, false
		}
		
		// Match found
		expected_key := (u64(id) << 32) | u64(pos)
		if entry.key == expected_key {
			// Decode result
			r := entry.result
			length = int((r >> 15) & 0xFFFF)
			count = int(r & 0x7FFF)
			return length, count, true
		}
		
		// Continue probing
	}
	
	return 0, 0, false
}

// Insert an entry - single writer assumed, or use atomic CAS for concurrent
fast_table_put :: proc(t: ^FastMemoTable, id, pos, length, examined, count: int) -> bool {
	if t == nil || t.entries == nil {
		return false
	}
	
	// Only memoize if threshold met
	if examined < t.threshold {
		return false
	}
	
	// Cap length for encoding
	len_cap := length
	count_cap := count
	if len_cap > 0xFFFF { len_cap = 0xFFFF }
	if count_cap > 0x7FFF { count_cap = 0x7FFF }
	
	key := (u64(id) << 32) | u64(pos)
	hash := fast_table_hash(id, pos)
	idx := hash & t.mask
	
	// Linear probing
	for probe in u32(0)..<t.mask {
		slot_idx := (idx + probe) & t.mask
		entry := &t.entries[slot_idx]
		
		// Empty slot - insert here
		if entry.key == 0 {
			entry.key = key
			entry.result = (u32(len_cap) << 15) | u32(count_cap)
			t.count += 1
			return true
		}
		
		// Already exists - update if needed (rare)
		if entry.key == key {
			return false
		}
		
		// Continue probing
	}
	
	// Table full - skip (parsing still correct, just slower)
	return false
}

// Reset table (clear all entries)
fast_table_clear :: proc(t: ^FastMemoTable) {
	if t == nil || t.entries == nil {
		return
	}
	mem.zero_slice(t.entries)
	t.count = 0
}

// Destroy table and free memory
fast_table_destroy :: proc(t: ^FastMemoTable) {
	if t == nil {
		return
	}
	delete(t.entries)
	free(t)
}

// Stats for debugging
fast_table_stats :: proc(t: ^FastMemoTable) -> (capacity, used: int) {
	if t == nil {
		return 0, 0
	}
	return len(t.entries), int(t.count)
}

// Thread-local memo tables for parallel parsing
// Each thread gets its own table, no contention
ThreadLocalMemo :: struct {
	tables: []^FastMemoTable,
	thread_count: int,
}

tl_memo_new :: proc(thread_count: int, threshold: int) -> ^ThreadLocalMemo {
	tl := new(ThreadLocalMemo)
	tl.thread_count = thread_count
	tl.tables = make([]^FastMemoTable, thread_count)
	for i in 0..<thread_count {
		tl.tables[i] = fast_table_new(threshold)
	}
	return tl
}

tl_memo_get_for_thread :: proc(tl: ^ThreadLocalMemo, thread_id: int) -> ^FastMemoTable {
	if tl == nil || thread_id < 0 || thread_id >= tl.thread_count {
		return nil
	}
	return tl.tables[thread_id]
}

tl_memo_destroy :: proc(tl: ^ThreadLocalMemo) {
	if tl == nil {
		return
	}
	for t in tl.tables {
		fast_table_destroy(t)
	}
	delete(tl.tables)
	free(tl)
}
