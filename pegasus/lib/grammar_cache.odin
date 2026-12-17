package pegasus

// Grammar Cache - Eliminates repeated grammar compilation

import "core:sync"
import "core:strings"
import "core:time"
import "core:fmt"

MAX_CACHE_ENTRIES :: 64

GrammarCacheEntry :: struct {
	grammar_hash: u64,
	grammar_src:  string,
	vm_code:      ^Code,
	jit_parser:   rawptr,
	last_used:    time.Time,
	hit_count:    u64,
	in_use:       bool,
}

GrammarCache :: struct {
	entries: [MAX_CACHE_ENTRIES]GrammarCacheEntry,
	lock:    sync.Mutex,
	count:   int,
	hits:    u64,
	misses:  u64,
}

global_grammar_cache: GrammarCache
global_cache_initialized: bool

grammar_cache_init :: proc() {
	if global_cache_initialized {
		return
	}
	// sync.Mutex is zero-initialized
	global_cache_initialized = true
}

fnv1a_hash_64 :: proc(data: string) -> u64 {
	h := u64(0xcbf29ce484222325)
	prime := u64(0x100000001b3)
	for i in 0..<len(data) {
		h ~= u64(data[i])
		h *= prime
	}
	return h
}

grammar_cache_get :: proc(grammar_src: string) -> (^Code, rawptr, bool) {
	if !global_cache_initialized {
		grammar_cache_init()
	}
	
	hash := fnv1a_hash_64(grammar_src)
	
	sync.mutex_lock(&global_grammar_cache.lock)
	defer sync.mutex_unlock(&global_grammar_cache.lock)
	
	for i in 0..<global_grammar_cache.count {
		entry := &global_grammar_cache.entries[i]
		if entry.grammar_hash == hash && entry.in_use {
			if entry.grammar_src == grammar_src {
				entry.last_used = time.now()
				entry.hit_count += 1
				global_grammar_cache.hits += 1
				return entry.vm_code, entry.jit_parser, true
			}
		}
	}
	
	global_grammar_cache.misses += 1
	return nil, nil, false
}

grammar_cache_put :: proc(grammar_src: string, vm_code: ^Code, jit_parser: rawptr = nil) {
	if !global_cache_initialized {
		grammar_cache_init()
	}
	
	hash := fnv1a_hash_64(grammar_src)
	
	sync.mutex_lock(&global_grammar_cache.lock)
	defer sync.mutex_unlock(&global_grammar_cache.lock)
	
	// Check if already exists
	for i in 0..<global_grammar_cache.count {
		entry := &global_grammar_cache.entries[i]
		if entry.grammar_hash == hash && entry.in_use {
			if entry.grammar_src == grammar_src {
				entry.vm_code = vm_code
				if jit_parser != nil {
					entry.jit_parser = jit_parser
				}
				entry.last_used = time.now()
				return
			}
		}
	}
	
	// Find slot (empty or LRU)
	insert_idx := global_grammar_cache.count
	
	if global_grammar_cache.count >= MAX_CACHE_ENTRIES {
		oldest_idx := -1
		oldest_time := time.now()
		
		for i in 0..<MAX_CACHE_ENTRIES {
			entry := &global_grammar_cache.entries[i]
			if !entry.in_use {
				oldest_idx = i
				break
			}
			if time.diff(entry.last_used, oldest_time) < 0 {
				oldest_time = entry.last_used
				oldest_idx = i
			}
		}
		
		if oldest_idx >= 0 {
			insert_idx = oldest_idx
			old_entry := &global_grammar_cache.entries[oldest_idx]
			delete(old_entry.grammar_src)
		} else {
			return
		}
	} else {
		global_grammar_cache.count += 1
	}
	
	entry := &global_grammar_cache.entries[insert_idx]
	entry.grammar_hash = hash
	entry.grammar_src = strings.clone(grammar_src)
	entry.vm_code = vm_code
	entry.jit_parser = jit_parser
	entry.last_used = time.now()
	entry.hit_count = 1
	entry.in_use = true
}

grammar_cache_stats :: proc() -> (hits, misses, count: u64) {
	sync.mutex_lock(&global_grammar_cache.lock)
	defer sync.mutex_unlock(&global_grammar_cache.lock)
	return global_grammar_cache.hits, global_grammar_cache.misses, u64(global_grammar_cache.count)
}

grammar_cache_clear :: proc() {
	sync.mutex_lock(&global_grammar_cache.lock)
	defer sync.mutex_unlock(&global_grammar_cache.lock)
	
	for i in 0..<global_grammar_cache.count {
		entry := &global_grammar_cache.entries[i]
		if entry.in_use {
			delete(entry.grammar_src)
		}
		entry.in_use = false
	}
	global_grammar_cache.count = 0
	global_grammar_cache.hits = 0
	global_grammar_cache.misses = 0
}

compile_cached :: proc(grammar_src: string, use_jit := false) -> (vm_code: ^Code, jit_parser: rawptr, from_cache: bool) {
	cached_vm, cached_jit, found := grammar_cache_get(grammar_src)
	if found {
		return cached_vm, cached_jit, true
	}
	
	re_init()
	patt, ok1 := init_re_compilation(grammar_src)
	if !ok1 {
		return nil, nil, false
	}
	
	prog, ok2 := compile(patt)
	if !ok2 {
		return nil, nil, false
	}
	
	vm := encode(prog)
	vm_code = new(Code)
	vm_code^ = vm
	
	if use_jit {
		jit_opts := dynlib_jit_default_options()
		parser, ok3 := dynlib_jit_compile(grammar_src, jit_opts)
		if ok3 {
			jit_parser = parser
		}
	}
	
	grammar_cache_put(grammar_src, vm_code, jit_parser)
	return vm_code, jit_parser, false
}

grammar_cache_print_stats :: proc() {
	hits, misses, count := grammar_cache_stats()
	total := hits + misses
	hit_rate := f64(0)
	if total > 0 {
		hit_rate = f64(hits) / f64(total) * 100.0
	}
	
	fmt.println("\n╔══════════════════════════════════════════════════════════╗")
	fmt.println("║           GRAMMAR CACHE STATISTICS                       ║")
	fmt.println("╠══════════════════════════════════════════════════════════╣")
	fmt.printf("║ Entries:     %3d / %d                                  ║\n", count, MAX_CACHE_ENTRIES)
	fmt.printf("║ Hits:         %6d                                     ║\n", hits)
	fmt.printf("║ Misses:       %6d                                     ║\n", misses)
	fmt.printf("║ Hit Rate:     %5.1f%%                                   ║\n", hit_rate)
	fmt.println("╚══════════════════════════════════════════════════════════╝")
}
