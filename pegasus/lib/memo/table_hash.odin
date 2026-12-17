package memo

// Hash-based memo table for O(1) lookups
// Replaces interval tree with direct hashing for better performance

import "core:sync"
import "core:time"

// FNV-1a hash constants
FNV_OFFSET_BASIS :: 0x811c9dc5
FNV_PRIME :: 0x01000193

// HashMemoTable uses open addressing with linear probing
HashMemoTable :: struct {
	entries:  []HashEntry,
	mask:     int,
	count:    int,
	lock:     sync.Mutex,
	threshold: int,
}

// HashEntry stores memoized parse result
// Empty slots have id == -1
HashEntry :: struct {
	id:        int,  // Rule ID, -1 means empty
	pos:       int,  // Position in input
	length:    int,  // Match length
	examined:  int,  // Bytes examined
	count:     int,  // Capture count
	captures:  []^Capture,
	hits:      int,  // LRU tracking
}

// Create new hash memo table
hash_table_new :: proc(threshold: int, initial_size: int = 16384) -> ^HashMemoTable {
	t := new(HashMemoTable)
	t.threshold = threshold
	// Power-of-2 size for fast modulo
	size := 1
	for size < initial_size {
		size *= 2
	}
	t.entries = make([]HashEntry, size)
	t.mask = size - 1
	
	// Mark all entries as empty
	for i in 0..<size {
		t.entries[i].id = -1
	}
	
	return t
}

// FNV-1a hash for (id, pos) pair
fnv1a_hash :: proc(id, pos: int) -> u32 {
	h := u32(FNV_OFFSET_BASIS)
	
	// Hash id
	h ~= u32(id & 0xFF)
	h *= FNV_PRIME
	h ~= u32((id >> 8) & 0xFF)
	h *= FNV_PRIME
	
	// Hash pos
	h ~= u32(pos & 0xFF)
	h *= FNV_PRIME
	h ~= u32((pos >> 8) & 0xFF)
	h *= FNV_PRIME
	h ~= u32((pos >> 16) & 0xFF)
	h *= FNV_PRIME
	
	return h
}

// Get memoized entry - O(1) average case
hash_table_get :: proc(t: ^HashMemoTable, id, pos: int) -> ^HashEntry {
	sync.mutex_lock(&t.lock)
	defer sync.mutex_unlock(&t.lock)
	
	h := fnv1a_hash(id, pos)
	idx := int(h) & t.mask
	
	// Linear probing
	for i in 0..<16 {  // Max probe depth
		entry := &t.entries[idx]
		if entry.id == -1 {
			return nil  // Empty slot, not found
		}
		if entry.id == id && entry.pos == pos {
			entry.hits += 1  // Update LRU
			return entry
		}
		idx = (idx + 1) & t.mask
	}
	
	return nil  // Not found after probing
}

// Put memoized entry - O(1) average case  
hash_table_put :: proc(
	t: ^HashMemoTable,
	id, pos, length, examined, count: int,
	captures: []^Capture,
) {
	if examined < t.threshold || length == 0 {
		return
	}
	
	sync.mutex_lock(&t.lock)
	defer sync.mutex_unlock(&t.lock)
	
	h := fnv1a_hash(id, pos)
	idx := int(h) & t.mask
	
	// Find slot (existing or empty)
	first_empty := -1
	min_hits := int(~u32(0))
	min_idx := -1
	
	for i in 0..<8 {  // Probe depth
		entry := &t.entries[idx]
		
		if entry.id == -1 {
			if first_empty == -1 {
				first_empty = idx
			}
			break
		}
		
		// Track LRU for eviction
		if entry.hits < min_hits {
			min_hits = entry.hits
			min_idx = idx
		}
		
		// Check if already exists (update)
		if entry.id == id && entry.pos == pos {
			entry.length = length
			entry.examined = examined
			entry.count = count
			entry.captures = captures
			return
		}
		
		idx = (idx + 1) & t.mask
	}
	
	// Insert into empty slot or evict LRU
	if first_empty != -1 {
		idx = first_empty
	} else if min_idx != -1 {
		idx = min_idx  // Evict least recently used
	} else {
		return  // Table full, drop entry
	}
	
	entry := &t.entries[idx]
	entry.id = id
	entry.pos = pos
	entry.length = length
	entry.examined = examined
	entry.count = count
	entry.captures = captures
	entry.hits = 1
	t.count += 1
}

// Apply edit (shift positions) - simplified version
hash_table_apply_edit :: proc(t: ^HashMemoTable, e: Edit) {
	sync.mutex_lock(&t.lock)
	defer sync.mutex_unlock(&t.lock)
	
	low := e.start
	high := e.end
	if low == high {
		high = low + 1
	}
	amt := e.len - (e.end - e.start)
	
	// Remove entries in affected range and shift others
	// Simplified: just clear affected entries
	for i in 0..<len(t.entries) {
		entry := &t.entries[i]
		if entry.id == -1 {
			continue
		}
		
		if entry.pos >= low && entry.pos < high {
			// Entry in deleted range - remove
			entry.id = -1
			t.count -= 1
		} else if entry.pos >= high {
			// Entry after edit - shift position
			entry.pos += amt
		}
	}
}

// Get all values (for debugging/testing)
hash_table_all_values :: proc(t: ^HashMemoTable) -> []^HashEntry {
	sync.mutex_lock(&t.lock)
	defer sync.mutex_unlock(&t.lock)
	
	// Create dynamic array to collect entries
	entries := make([dynamic]^HashEntry, 0, len(t.entries), context.allocator)
	for i in 0..<len(t.entries) {
		if t.entries[i].id != -1 {
			append(&entries, &t.entries[i])
		}
	}
	// Convert to slice
	return entries[:]
}

// Get load factor
hash_table_load_factor :: proc(t: ^HashMemoTable) -> f64 {
	sync.mutex_lock(&t.lock)
	defer sync.mutex_unlock(&t.lock)
	return f64(t.count) / f64(len(t.entries))
}

// Benchmark hash table vs interval tree
hash_table_benchmark :: proc(iterations: int) -> (hash_ns, tree_ns: f64) {
	// Create tables
	hash_tbl := hash_table_new(0, 65536)
	tree_tbl := new_table(0)
	
	// Populate both
	for i in 0..<1000 {
		hash_table_put(hash_tbl, i % 100, i * 10, 5, 10, 1, nil)
		table_put(tree_tbl, i % 100, i * 10, 5, 10, 1, nil)
	}
	
	// Benchmark hash table
	start := time.now()
	for _ in 0..<iterations {
		for i in 0..<1000 {
			_ = hash_table_get(hash_tbl, i % 100, i * 10)
		}
	}
	hash_ns = f64(time.since(start)) / f64(iterations)
	
	// Benchmark interval tree
	start = time.now()
	for _ in 0..<iterations {
		for i in 0..<1000 {
			_ = table_get(tree_tbl, i % 100, i * 10)
		}
	}
	tree_ns = f64(time.since(start)) / f64(iterations)
	
	return
}
