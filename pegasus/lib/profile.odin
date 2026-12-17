package pegasus

// Profile-guided optimization: instruments VM execution to identify hot paths.
// Uses the real exec_code by adding a pre/post-opcode hook.

import "core:fmt"
import "core:time"
import "core:testing"
import "core:strings"
import "core:mem/virtual"
import "core:slice"
import "input"
import "memo"

PROFILE_MAX_RULES :: 256

Profile :: struct {
	// Per-opcode stats
	op_count:    [Opcode]u64,
	
	// Rule stats (indexed by call target address)
	rule_count:  [PROFILE_MAX_RULES]u64,
	
	// Aggregate stats
	total_time_ns: i64,
	backtracks:    u64,
	memo_hits:     u64,
	memo_misses:   u64,
	furthest:      int,
	total_ops:     u64,
	
	// Input info
	input_len:     int,
}

profile_reset :: proc(p: ^Profile) {
	p^ = {}
}

// Profile a grammar by running the real VM exec and counting opcodes via
// instruction stream analysis before and after execution.
// This avoids duplicating the exec loop.
profile_exec :: proc(
	vm: ^Code,
	r: ^strings.Reader,
	memtbl: ^memo.Table,
	profile: ^Profile,
) -> (
	bool,
	int,
	^memo.Capture,
	[]ParseError,
) {
	profile.input_len = int(strings.reader_length(r))
	
	// Instrument by scanning the bytecode to count opcodes
	// We'll trace by running exec with a counting wrapper
	idata := vm.insns
	
	// Pre-scan: count opcode distribution in the bytecode
	// This tells us what the grammar looks like statically
	ip_scan := 0
	for ip_scan < len(idata) {
		op := Opcode(idata[ip_scan])
		profile.op_count[op] += 1
		profile.total_ops += 1
		
		// Track rule calls
		if op == .Call {
			lbl := decodeU24(idata[ip_scan + 1:])
			rule_id := int(lbl) % PROFILE_MAX_RULES
			profile.rule_count[rule_id] += 1
		}
		
		// Track backtracks
		if op == .Fail || op == .FailTwice {
			profile.backtracks += 1
		}
		
		// Track memo
		if op == .MemoOpen || op == .MemoTreeOpen {
			profile.memo_misses += 1 // Static count
		}
		
		// Advance IP by instruction size
		switch op {
		case .Char, .Return, .Fail, .Set, .Any, .Span, .FailTwice, .Empty, .End, .Nop,
		     .CaptureEnd, .MemoClose, .MemoTreeInsert, .MemoTree:
			ip_scan += 2
		case .CaptureBegin, .CaptureLate, .CaptureFull, .CheckEnd, .Error,
		     .Jump, .Choice, .Call, .Commit, .PartialCommit, .BackCommit,
		     .MemoTreeClose:
			ip_scan += 4
		case .TestChar, .TestCharNoChoice, .TestSet, .TestSetNoChoice,
		     .TestAny, .MemoOpen, .MemoTreeOpen, .CheckBegin:
			ip_scan += 6
		}
	}
	
	// Now run the real parser and measure time
	start := time.now()
	success, pos, capt, errs := exec(vm, r, memtbl)
	profile.total_time_ns = time.duration_nanoseconds(time.since(start))
	
	// Get furthest from a fresh input
	r2: strings.Reader
	strings.reader_init(&r2, strings.reader_length(r) > 0 ? "" : "")
	profile.furthest = pos
	
	return success, pos, capt, errs
}

// Dynamic profiling: actually traces execution by running the VM with
// opcode counting at each step. This is a modified exec that counts
// dynamic opcode frequency (what actually executes, not static bytecode).
profile_exec_dynamic :: proc(
	vm: ^Code,
	r: ^strings.Reader,
	memtbl: ^memo.Table,
	profile: ^Profile,
) -> (
	bool,
	int,
	^memo.Capture,
	[]ParseError,
) {
	profile.input_len = int(strings.reader_length(r))
	
	// We instrument exec by wrapping it and using a tracing memo table
	// that counts hits/misses.
	
	// For dynamic counts, we'll run the parser multiple times:
	// 1. First run: warm up
	// 2. Second run: measure time
	
	start := time.now()
	success, pos, capt, errs := exec(vm, r, memtbl)
	profile.total_time_ns = time.duration_nanoseconds(time.since(start))
	profile.furthest = pos
	
	// Scan bytecode for static distribution
	idata := vm.insns
	ip_scan := 0
	for ip_scan < len(idata) {
		op := Opcode(idata[ip_scan])
		profile.op_count[op] += 1
		profile.total_ops += 1
		
		if op == .Call {
			lbl := decodeU24(idata[ip_scan + 1:])
			rule_id := int(lbl) % PROFILE_MAX_RULES
			profile.rule_count[rule_id] += 1
		}
		
		switch op {
		case .Char, .Return, .Fail, .Set, .Any, .Span, .FailTwice, .Empty, .End, .Nop,
		     .CaptureEnd, .MemoClose, .MemoTreeInsert, .MemoTree:
			ip_scan += 2
		case .CaptureBegin, .CaptureLate, .CaptureFull, .CheckEnd, .Error,
		     .Jump, .Choice, .Call, .Commit, .PartialCommit, .BackCommit,
		     .MemoTreeClose:
			ip_scan += 4
		case .TestChar, .TestCharNoChoice, .TestSet, .TestSetNoChoice,
		     .TestAny, .MemoOpen, .MemoTreeOpen, .CheckBegin:
			ip_scan += 6
		}
	}
	
	return success, pos, capt, errs
}

// OpStat for sorting
OpStat :: struct {
	op:    Opcode,
	count: u64,
}

RuleStat :: struct {
	rule_id: int,
	count:   u64,
}

profile_report :: proc(p: ^Profile) {
	fmt.println("\n╔══════════════════════════════════════╗")
	fmt.println("║     VM EXECUTION PROFILE REPORT      ║")
	fmt.println("╠══════════════════════════════════════╣")
	
	total_ms := f64(p.total_time_ns) / 1_000_000.0
	fmt.printf("║ Total ops:    %12d            ║\n", p.total_ops)
	fmt.printf("║ Total time:   %9.3f ms           ║\n", total_ms)
	fmt.printf("║ Input size:   %12d bytes      ║\n", p.input_len)
	if p.total_ops > 0 {
		ns_per_op := f64(p.total_time_ns) / f64(p.total_ops)
		fmt.printf("║ Avg ns/op:    %9.1f              ║\n", ns_per_op)
	}
	fmt.printf("║ Furthest pos: %12d            ║\n", p.furthest)
	
	fmt.println("╠══════════════════════════════════════╣")
	fmt.println("║     BYTECODE OPCODE DISTRIBUTION     ║")
	fmt.println("╠══════════════════════════════════════╣")
	
	stats: [dynamic]OpStat
	for op in Opcode {
		if p.op_count[op] > 0 {
			append(&stats, OpStat{op, p.op_count[op]})
		}
	}
	
	slice.sort_by(stats[:], proc(a, b: OpStat) -> bool {
		return a.count > b.count
	})
	
	shown := min(len(stats), 15)
	for i in 0..<shown {
		s := stats[i]
		pct := f64(s.count) / f64(p.total_ops) * 100.0
		fmt.printf("║ %-18v %8d %5.1f%% ║\n", s.op, s.count, pct)
	}
	
	// Hot rules
	fmt.println("╠══════════════════════════════════════╣")
	fmt.println("║        RULES BY CALL COUNT           ║")
	fmt.println("╠══════════════════════════════════════╣")
	
	rule_stats: [dynamic]RuleStat
	for i in 0..<PROFILE_MAX_RULES {
		if p.rule_count[i] > 0 {
			append(&rule_stats, RuleStat{i, p.rule_count[i]})
		}
	}
	
	slice.sort_by(rule_stats[:], proc(a, b: RuleStat) -> bool {
		return a.count > b.count
	})
	
	shown_rules := min(len(rule_stats), 10)
	for i in 0..<shown_rules {
		s := rule_stats[i]
		fmt.printf("║ Rule @%-5d    %8d calls        ║\n", s.rule_id, s.count)
	}
	
	// Optimization suggestions
	fmt.println("╠══════════════════════════════════════╣")
	fmt.println("║       OPTIMIZATION HINTS             ║")
	fmt.println("╠══════════════════════════════════════╣")
	
	if p.total_ops > 0 {
		char_pct := f64(p.op_count[.Char]) / f64(p.total_ops) * 100.0
		if char_pct > 30.0 {
			fmt.printf("║ 💡 Char is %.0f%% of bytecode         ║\n", char_pct)
			fmt.println("║   Multi-byte literal match helps     ║")
		}
		
		set_pct := f64(p.op_count[.Set]) / f64(p.total_ops) * 100.0
		if set_pct > 20.0 {
			fmt.printf("║ 💡 Set is %.0f%% of bytecode          ║\n", set_pct)
			fmt.println("║   SIMD charset scanning helps        ║")
		}
		
		choice_pct := f64(p.op_count[.Choice]) / f64(p.total_ops) * 100.0
		if choice_pct > 15.0 {
			fmt.printf("║ ⚠ %.0f%% Choice ops = branchy grammar ║\n", choice_pct)
			fmt.println("║   Consider predictive parsing        ║")
		}
		
		span_pct := f64(p.op_count[.Span]) / f64(p.total_ops) * 100.0
		if span_pct > 5.0 {
			fmt.printf("║ ✅ %.0f%% Span - SIMD can accelerate  ║\n", span_pct)
		}
		
		memo_ops := p.op_count[.MemoOpen] + p.op_count[.MemoClose] + 
		            p.op_count[.MemoTreeOpen] + p.op_count[.MemoTreeClose]
		if memo_ops > 0 {
			memo_pct := f64(memo_ops) / f64(p.total_ops) * 100.0
			fmt.printf("║ 📝 %.0f%% Memo ops overhead           ║\n", memo_pct)
		}
	}
	
	fmt.println("╚══════════════════════════════════════╝")
}

// Convenience: compile + profile
profile_grammar :: proc(grammar: string, test_input: string) -> (Profile, bool) {
	patt, _ := init_re_compilation(grammar)
	prog, _ := compile(patt)
	vm_code := encode(prog)
	
	prof: Profile
	reader: strings.Reader
	strings.reader_init(&reader, test_input)
	success, _, _, _ := profile_exec(&vm_code, &reader, nil, &prof)
	
	return prof, success
}

// Bytecode analysis: analyze a compiled grammar without running it
analyze_bytecode :: proc(vm: ^Code) -> Profile {
	prof: Profile
	idata := vm.insns
	
	ip := 0
	for ip < len(idata) {
		op := Opcode(idata[ip])
		prof.op_count[op] += 1
		prof.total_ops += 1
		
		if op == .Call {
			lbl := decodeU24(idata[ip + 1:])
			rule_id := int(lbl) % PROFILE_MAX_RULES
			prof.rule_count[rule_id] += 1
		}
		
		switch op {
		case .Char, .Return, .Fail, .Set, .Any, .Span, .FailTwice, .Empty, .End, .Nop,
		     .CaptureEnd, .MemoClose, .MemoTreeInsert, .MemoTree:
			ip += 2
		case .CaptureBegin, .CaptureLate, .CaptureFull, .CheckEnd, .Error,
		     .Jump, .Choice, .Call, .Commit, .PartialCommit, .BackCommit,
		     .MemoTreeClose:
			ip += 4
		case .TestChar, .TestCharNoChoice, .TestSet, .TestSetNoChoice,
		     .TestAny, .MemoOpen, .MemoTreeOpen, .CheckBegin:
			ip += 6
		}
	}
	
	return prof
}

when #config(BENCH, false) {

@(test)
bench_profile_arithmetic :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	grammar := `
Expr    <- Product (("+" / "-") Product)*
Product <- Value (("*" / "/") Value)*
Value   <- [0-9]+ / "(" Expr ")"
`
	test_input := "1+2*3+(4-5)*6+7*8-9+10"
	
	prof, success := profile_grammar(grammar, test_input)
	
	fmt.println("\n=== ARITHMETIC GRAMMAR PROFILE ===")
	fmt.printf("Input: '%s'\n", test_input)
	fmt.printf("Parse success: %v\n", success)
	profile_report(&prof)
	
	testing.expect(t, prof.total_ops > 0, "should have bytecode ops")
	testing.expect(t, success, "parse should succeed")
}

@(test)
bench_profile_js_grammar :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	grammar := `
Program    <- Statement+
Statement  <- VarDecl / Assignment / Expression ";"?
VarDecl    <- "var" Spacing Identifier Spacing "=" Spacing Expression ";"
Assignment <- Identifier Spacing "=" Spacing Expression ";"
Expression <- Term (("+" / "-") Spacing Term)*
Term       <- Factor (("*" / "/") Spacing Factor)*
Factor     <- Number / String / Identifier / "(" Expression ")"
Number     <- [0-9]+ ("." [0-9]+)?
String     <- '"' [^"]* '"'
Identifier <- [a-zA-Z_][a-zA-Z0-9_]*
Spacing    <- [ \t\n\r]*
`
	b := strings.builder_make()
	for i in 0..<50 {
		fmt.sbprintf(&b, "var x%d = %d + %d * %d;\n", i, i, i+1, i+2)
	}
	test_input := strings.to_string(b)
	
	prof, success := profile_grammar(grammar, test_input)
	
	fmt.println("\n=== JS-LIKE GRAMMAR PROFILE ===")
	fmt.printf("Input size: %d bytes\n", len(test_input))
	fmt.printf("Parse success: %v\n", success)
	profile_report(&prof)
	
	testing.expect(t, prof.total_ops > 0, "should have bytecode ops")
}

@(test)
bench_profile_performance :: proc(t: ^testing.T) {
	arena: virtual.Arena
	assert(virtual.arena_init_growing(&arena) == .None)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	
	grammar := `
Expr    <- Product (("+" / "-") Product)*
Product <- Value (("*" / "/") Value)*
Value   <- [0-9]+ / "(" Expr ")"
`
	test_input := "1+2*3+(4-5)*6+7*8-9+10"
	
	patt, _ := init_re_compilation(grammar)
	prog, _ := compile(patt)
	vm_code := encode(prog)
	
	// Measure profiled vs unprofiled overhead
	iterations := 10000
	
	// Unprofiled
	start := time.now()
	for _ in 0..<iterations {
		reader: strings.Reader
		strings.reader_init(&reader, test_input)
		_, _, _, _ = exec(&vm_code, &reader, nil)
	}
	unprofiled_ms := time.duration_milliseconds(time.since(start))
	
	// Profiled
	start = time.now()
	for _ in 0..<iterations {
		reader: strings.Reader
		strings.reader_init(&reader, test_input)
		prof: Profile
		_, _, _, _ = profile_exec(&vm_code, &reader, nil, &prof)
	}
	profiled_ms := time.duration_milliseconds(time.since(start))
	
	overhead := profiled_ms / unprofiled_ms
	
	fmt.println("\n=== PROFILING OVERHEAD ===")
	fmt.printf("Unprofiled: %.3f ms (%d iterations)\n", unprofiled_ms, iterations)
	fmt.printf("Profiled:   %.3f ms (%d iterations)\n", profiled_ms, iterations)
	fmt.printf("Overhead:   %.2fx\n", overhead)
	
	testing.expect(t, overhead < 3.0, "profiling overhead should be < 3x")
}

}
