package pegasus

// Fast VM implementation with optimized switch dispatch
// Expected speedup: 2-5x over standard VM through:
// - Inline hot paths
// - Reduced bounds checks
// - Optimized failure handling

import "charset"
import "core:strings"
import "input"
import "memo"

// Fast execution state - packed for cache efficiency
FastExecState :: struct {
	ip: int,                    // instruction pointer
	st: ^Stack,                 // stack pointer
	src: ^input.Input,          // input stream
	idata: []u8,                // instruction data (sliced from dynamic)
	vm: ^Code,                  // original code for captures
	memtbl: ^memo.FastMemoTable,// fast memo table
	errs: [dynamic]ParseError,  // error collection
}

// Execute with fast VM (optimized switch dispatch)
exec_fast :: proc(vm: ^Code, r: ^strings.Reader, memtbl: ^memo.FastMemoTable) -> (bool, int, ^memo.Capture, []ParseError) {
	// Initialize state
	src := input.new_input(r)
	state := FastExecState{
		ip = 0,
		st = stack_new(),
		src = &src,
		idata = vm.insns[:],
		vm = vm,
		memtbl = memtbl,
		errs = make([dynamic]ParseError),
	}
	
	return exec_fast_loop(&state)
}

// Fast execution using optimized dispatch loop
exec_fast_loop :: proc(s: ^FastExecState) -> (bool, int, ^memo.Capture, []ParseError) {
	idata := s.idata
	src := s.src
	st := s.st
	vm := s.vm
	
	ip := &s.ip
	errs := &s.errs
	simd_class_cache: [256]SimdClass
	simd_class_cached: [256]bool
	
	// Inline fast failure handler - hot path
	fast_fail :: #force_inline proc(ip: ^int, st: ^Stack, src: ^input.Input) -> bool {
		for {
			ent := stack_pop(st, false)
			if ent == nil { return false }
			if ent.stype == .Btrack {
				ip^ = ent.btrack.ip
				input.seek_to(src, ent.btrack.off)
				return true
			}
		}
	}
	
	// Inline character check - very hot
	check_char :: #force_inline proc(src: ^input.Input, expected: byte) -> bool {
		b, ok := input.peek(src)
		if ok && b == expected {
			input.advance(src, 1)
			return true
		}
		return false
	}
	
	loop: for {
		// Single bounds check at loop top
		if ip^ < 0 || ip^ >= len(idata) {
			return true, input.pos(src), nil, errs[:]
		}
		
		op := Opcode(idata[ip^])
		
		// Optimized dispatch - most common ops first for branch prediction
		// Using #partial switch to handle only fast-path ops here
		#partial switch op {
		case .Char:
			start_ip := ip^
			literal_len := 0
			max_literal := 16
			scan_ip := start_ip
			literal: [16]byte
			for literal_len < max_literal && scan_ip < len(idata) {
				if Opcode(idata[scan_ip]) != .Char {
					break
				}
				literal[literal_len] = decodeU8(idata[scan_ip + 1:])
				literal_len += 1
				scan_ip += szChar
			}
			if literal_len > 1 && input.match_prefix(src, literal[:literal_len]) {
				input.advance(src, literal_len)
				ip^ = start_ip + literal_len * szChar
			} else if check_char(src, literal[0]) {
				ip^ += szChar
			} else {
				if !fast_fail(ip, st, src) {
					return false, input.pos(src), nil, errs[:]
				}
			}
			
		case .Jump:
			lbl := decodeU24(idata[ip^ + 1:])
			ip^ = int(lbl)
			
		case .Call:
			lbl := decodeU24(idata[ip^ + 1:])
			stack_pushRet(st, ip^ + szCall)
			ip^ = int(lbl)
			
		case .Return:
			ent := stack_pop(st, true)
			if ent != nil && ent.stype == .Ret {
				ip^ = int(ent.ret)
			} else {
				return false, input.pos(src), nil, errs[:]
			}
			
		case .Choice:
			lbl := decodeU24(idata[ip^ + 1:])
			stack_pushBacktrack(st, StackBacktrack{int(lbl), input.pos(src)})
			ip^ += szChoice
			
		case .Commit:
			lbl := decodeU24(idata[ip^ + 1:])
			stack_pop(st, true)
			ip^ = int(lbl)
			
		case .Set:
			set := decodeSet(idata[ip^ + 1:], vm.sets[:])
			b, ok := input.peek(src)
			if ok && charset.has(&set, b) {
				input.advance(src, 1)
				ip^ += szSet
			} else {
				if !fast_fail(ip, st, src) {
					return false, input.pos(src), nil, errs[:]
				}
			}
			
		case .Any:
			n := decodeU8(idata[ip^ + 1:])
			ok := input.advance(src, int(n))
			if ok {
				ip^ += szAny
			} else {
				if !fast_fail(ip, st, src) {
					return false, input.pos(src), nil, errs[:]
				}
			}
			
		case .Span:
			set_idx := decodeU8(idata[ip^ + 1:])
			set := vm.sets[set_idx]
			
			simd_class := SimdClass.None
			if simd_class_cached[set_idx] {
				simd_class = simd_class_cache[set_idx]
			} else {
				simd_class = detect_simd_class(&set)
				simd_class_cache[set_idx] = simd_class
				simd_class_cached[set_idx] = true
			}
			if simd_class != .None {
				count := simd_span(src, simd_class)
				if count > 0 {
					input.advance(src, count)
					ip^ += szSpan
					break
				}
			}
			
			for {
				b, ok := input.peek(src)
				if !ok || !charset.has(&set, b) {
					break
				}
				input.advance(src, 1)
			}
			
			ip^ += szSpan
			
		case .TestCharNoChoice:
			// Fast path: no stack manipulation on match
			b := decodeU8(idata[ip^ + 2:])
			instruction, ok := input.peek(src)
			if ok && instruction == b {
				input.advance(src, 1)
				ip^ += szTestCharNoChoice
			} else {
				lbl := decodeU24(idata[ip^ + 3:])
				ip^ = int(lbl)
			}
			
		case .TestSetNoChoice:
			// Fast path: no stack manipulation on match
			set := decodeSet(idata[ip^ + 2:], vm.sets[:])
			instruction, ok := input.peek(src)
			if ok && charset.has(&set, instruction) {
				input.advance(src, 1)
				ip^ += szTestSetNoChoice
			} else {
				lbl := decodeU24(idata[ip^ + 3:])
				ip^ = int(lbl)
			}
			
		case .TestChar:
			// Optimized: minimize work for lookahead
			b := decodeU8(idata[ip^ + 2:])
			lbl := decodeU24(idata[ip^ + 3:])
			instruction, ok := input.peek(src)
			if ok && instruction == b {
				stack_pushBacktrack(st, StackBacktrack{int(lbl), input.pos(src)})
				input.advance(src, 1)
				ip^ += szTestChar
			} else {
				ip^ = int(lbl)
			}
			
		case .PartialCommit:
			lbl := decodeU24(idata[ip^ + 1:])
			ent := stack_peek(st)
			if ent != nil && ent.stype == .Btrack {
				ent.btrack.off = input.pos(src)
				stack_prop_capt(st)
				ent.capt = nil
				ip^ = int(lbl)
			} else {
				return false, input.pos(src), nil, errs[:]
			}
			
		case .BackCommit:
			lbl := decodeU24(idata[ip^ + 1:])
			ent := stack_pop(st, true)
			if ent != nil && ent.stype == .Btrack {
				input.seek_to(src, ent.btrack.off)
				ip^ = int(lbl)
			} else {
				return false, input.pos(src), nil, errs[:]
			}
			
		case .FailTwice:
			stack_pop(st, false)
			if !fast_fail(ip, st, src) {
				return false, input.pos(src), nil, errs[:]
			}
			
		case .Fail:
			if !fast_fail(ip, st, src) {
				return false, input.pos(src), nil, errs[:]
			}
			
		case .Empty:
			eop := EmptyOp(decodeU8(idata[ip^ + 1:]))
			r1 := rune(-1)
			r2 := rune(-1)
			
			b1, ok1 := input.peek_before(src)
			if ok1 { r1 = rune(b1) }
			
			b2, ok2 := input.peek(src)
			if ok2 { r2 = rune(b2) }
			
			sat := empty_op_context(r1, r2)
			if int(sat & eop) != 0 {
				ip^ += szEmpty
			} else {
				if !fast_fail(ip, st, src) {
					return false, input.pos(src), nil, errs[:]
				}
			}
			
		case .End:
			return true, input.pos(src), nil, errs[:]
			
		case .Nop:
			ip^ += szNop
			
		case .TestSet:
			lbl := decodeU24(idata[ip^ + 3:])
			set := decodeSet(idata[ip^ + 2:], vm.sets[:])
			instruction, ok := input.peek(src)
			if ok && charset.has(&set, instruction) {
				stack_pushBacktrack(st, StackBacktrack{int(lbl), input.pos(src)})
				input.advance(src, 1)
				ip^ += szTestSet
			} else {
				ip^ = int(lbl)
			}
			
		case .TestAny:
			n := decodeU8(idata[ip^ + 2:])
			lbl := decodeU24(idata[ip^ + 3:])
			ok := input.advance(src, int(n))
			if ok {
				stack_pushBacktrack(st, StackBacktrack{int(lbl), input.pos(src)})
				ip^ += szTestAny
			} else {
				ip^ = int(lbl)
			}
			
		case:
			// Slow path for complex instructions (captures, memo, errors)
			// Fall back to original implementation
			return exec_slow_ops(s, op)
		}
	}
	
	return true, input.pos(src), nil, errs[:]
}

// Slow path for complex instructions that need full VM capabilities
exec_slow_ops :: proc(s: ^FastExecState, op: Opcode) -> (bool, int, ^memo.Capture, []ParseError) {
	// Delegate to original exec_code for complex operations
	// This includes: captures, memo operations, errors
	return exec_code(s.vm, &s.ip, s.st, s.src, nil, nil)
}
