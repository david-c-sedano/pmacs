package pegasus

// VM execution profiler - identifies hot paths for optimization
// Compile with -define:PROFILE_VM=true to enable

import "core:fmt"
import "core:time"
import "core:sync"

when #config(PROFILE_VM, false) {

// Profile counters for each opcode
OpcodeStats :: struct {
	count:        u64,        // Times executed
	total_ns:     u64,        // Total nanoseconds
	min_ns:       u64,        // Min execution time
	max_ns:       u64,        // Max execution time
	backtrack_count: u64,     // Times this caused backtrack
}

// Global stats (protected by mutex)
VM_PROFILE :: struct {
	stats:   [256]OpcodeStats,
	lock:    sync.Mutex,
	enabled: bool,
}

// Initialize profiling
vm_profile_init :: proc(p: ^VM_PROFILE) {
	sync.mutex_init(&p.lock)
	p.enabled = true
	for i in 0..<256 {
		p.stats[i].min_ns = ~u64(0)
	}
}

// Record opcode execution
vm_profile_record :: proc(p: ^VM_PROFILE, opcode: u8, elapsed_ns: u64, backtracked: bool) {
	if !p.enabled { return }
	
	sync.mutex_lock(&p.lock)
	defer sync.mutex_unlock(&p.lock)
	
	stat := &p.stats[opcode]
	stat.count += 1
	stat.total_ns += elapsed_ns
	if elapsed_ns < stat.min_ns {
		stat.min_ns = elapsed_ns
	}
	if elapsed_ns > stat.max_ns {
		stat.max_ns = elapsed_ns
	}
	if backtracked {
		stat.backtrack_count += 1
	}
}

// Print profiling report
vm_profile_report :: proc(p: ^VM_PROFILE, top_n: int = 10) {
	sync.mutex_lock(&p.lock)
	defer sync.mutex_unlock(&p.lock)
	
	fmt.println("\n╔══════════════════════════════════════════════════════════════════╗")
	fmt.println("║           VM OPCODE PROFILE REPORT                               ║")
	fmt.println("╠══════════════════════════════════════════════════════════════════╣")
	fmt.printf("║ %-12s | %10s | %12s | %10s | %8s\n",
		"Opcode", "Count", "Total(ms)", "Avg(µs)", "Btrack%")
	fmt.println("╠══════════════════════════════════════════════════════════════════╣")
	
	// Find top N by total time
	IndexedStat :: struct {
		opcode: int,
		stat:   ^OpcodeStats,
	}
	
	indexed: [256]IndexedStat
	count := 0
	for i in 0..<256 {
		if p.stats[i].count > 0 {
			indexed[count] = IndexedStat{i, &p.stats[i]}
			count += 1
		}
	}
	
	// Simple bubble sort for top N
	for i in 0..<count {
		for j in i + 1..<count {
			if indexed[j].stat.total_ns > indexed[i].stat.total_ns {
				indexed[i], indexed[j] = indexed[j], indexed[i]
			}
		}
	}
	
	total_ops: u64 = 0
	total_time: u64 = 0
	
	for i in 0..<min(top_n, count) {
		idx := indexed[i]
		op_name := opcode_name(u8(idx.opcode))
		total_ms := f64(idx.stat.total_ns) / 1_000_000.0
		avg_us := f64(idx.stat.total_ns) / f64(idx.stat.count) / 1000.0
		bt_pct := f64(idx.stat.backtrack_count) * 100.0 / f64(idx.stat.count)
		
		fmt.printf("║ %-12s | %10d | %10.3f | %8.3f | %7.1f%%\n",
			op_name, idx.stat.count, total_ms, avg_us, bt_pct)
		
		total_ops += idx.stat.count
		total_time += idx.stat.total_ns
	}
	
	fmt.println("╠══════════════════════════════════════════════════════════════════╣")
	fmt.printf("║ Total profiled: %d opcodes, %.2f ms, %d operations\n",
		count, f64(total_time)/1_000_000.0, total_ops)
	fmt.println("╚══════════════════════════════════════════════════════════════════╝")
}

// Get opcode name from value
opcode_name :: proc(op: u8) -> string {
	switch Opcode(op) {
	case .Char:       return "Char"
	case .Any:        return "Any"
	case .Span:       return "Span"
	case .End:        return "End"
	case .Jump:       return "Jump"
	case .Call:       return "Call"
	case .Return:     return "Return"
	case .Backtrack:  return "Backtrack"
	case .MemoOpen:   return "MemoOpen"
	case .MemoClose:  return "MemoClose"
	case .MemoTree:   return "MemoTree"
	case .Mark:       return "Mark"
	case .Capture:    return "Capture"
	case .Commit:     return "Commit"
	case .Fail:       return "Fail"
	case .FailTwice:  return "FailTwice"
	case .Choice:     return "Choice"
	case .EmptyCheck: return "EmptyCheck"
	case:             return fmt.tprintf("Op%d", op)
	}
}

// Reset all counters
vm_profile_reset :: proc(p: ^VM_PROFILE) {
	sync.mutex_lock(&p.lock)
	defer sync.mutex_unlock(&p.lock)
	
	for i in 0..<256 {
		p.stats[i] = {}
		p.stats[i].min_ns = ~u64(0)
	}
}

} // when PROFILE_VM
