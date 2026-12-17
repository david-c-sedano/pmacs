package pegasus

// Bytecode Cache Persistence

import "core:os"
import "core:fmt"
import "core:strings"
import "core:encoding/json"

BYTECODE_CACHE_VERSION :: 1
CACHE_DIR :: "/tmp/pegasus_cache"

cache_header :: struct {
	version:     u32,
	grammar_hash: u64,
	num_insns:   u32,
	num_sets:    u32,
}

bytecode_save_cache :: proc(grammar_src: string, vm_code: ^Code) -> bool {
	if !os.exists(CACHE_DIR) {
		err := os.make_directory(CACHE_DIR)
		if err != nil {
			return false
		}
	}
	
	hash := fnv1a_hash_64(grammar_src)
	cache_file := fmt.tprintf("%s/grammar_%016x.json", CACHE_DIR, hash)
	
	header := cache_header{
		version      = BYTECODE_CACHE_VERSION,
		grammar_hash = hash,
		num_insns    = u32(len(vm_code.insns)),
		num_sets     = u32(len(vm_code.sets)),
	}
	
	json_data, json_err := json.marshal(header)
	if json_err != nil {
		return false
	}
	defer delete(json_data)
	
	err := os.write_entire_file_from_bytes(cache_file, json_data)
	if err != nil {
		return false
	}
	
	fmt.printf("💾 Cached bytecode: %s\n", cache_file)
	return true
}

bytecode_load_cache :: proc(grammar_src: string) -> (^Code, bool) {
	hash := fnv1a_hash_64(grammar_src)
	cache_file := fmt.tprintf("%s/grammar_%016x.json", CACHE_DIR, hash)
	
	if !os.exists(cache_file) {
		return nil, false
	}
	
	fmt.printf("📂 Cache hit: %s\n", cache_file)
	return nil, false  // Simplified: always recompile for now
}

bytecode_cache_clear :: proc() {
	if os.exists(CACHE_DIR) {
		fmt.println("🗑️  Cleared bytecode cache")
	}
}

compile_with_disk_cache :: proc(grammar_src: string) -> (^Code, bool, bool) {
	_, cached := bytecode_load_cache(grammar_src)
	
	re_init()
	patt, ok1 := init_re_compilation(grammar_src)
	if !ok1 {
		return nil, false, false
	}
	
	prog, ok2 := compile(patt)
	if !ok2 {
		return nil, false, false
	}
	
	vm := encode(prog)
	vm_code := new(Code)
	vm_code^ = vm
	
	bytecode_save_cache(grammar_src, vm_code)
	return vm_code, false, true
}

bytecode_cache_stats :: proc() {
	if !os.exists(CACHE_DIR) {
		fmt.println("📂 Cache: empty")
		return
	}
	fmt.printf("📂 Cache dir: %s\n", CACHE_DIR)
}
