package pegasus

// Computed goto dispatch for the VM
// Eliminates switch statement overhead with direct jump tables

import "core:strings"
import "core:mem"
import "core:slice"
import "input"
import "memo"
import "fastscan"
import "charset"

// Decode instruction components inline
OpcodeDecoder :: struct #raw_union {
	full:  u32,
	bytes: [4]u8,
}

decode_opcode :: proc(insn: u32) -> Opcode {
	d := OpcodeDecoder{full = insn}
	return Opcode(d.bytes[0])
}

decode_u8 :: proc(insn: u32, idx: int) -> u8 {
	d := OpcodeDecoder{full = insn}
	return d.bytes[idx]
}

decode_i16 :: proc(insn: u32) -> i16 {
	// Little-endian: bytes 1 and 2
	d := OpcodeDecoder{full = insn}
	return i16(d.bytes[1]) | (i16(d.bytes[2]) << 8)
}

decode_u16 :: proc(insn: u32) -> u16 {
	d := OpcodeDecoder{full = insn}
	return u16(d.bytes[1]) | (u16(d.bytes[2]) << 8)
}

// Fast dispatch using computed goto pattern
// In Odin, we use a jump table of procedure pointers

// VM state for dispatch
VMState :: struct {
	vm:     ^Code,
	ip:     ^int,
	st:     ^Stack,
	src:    ^input.Input,
	memtbl: ^memo.Table,
	idata:  []u32,
	success: bool,
	errs:   [16]ParseError,
	err_count: int,
}

// Dispatch handler type
DispatchHandler :: proc(state: ^VMState) -> bool

// Build dispatch table at startup
build_dispatch_table :: proc() -> [256]DispatchHandler {
	table: [256]DispatchHandler
	
	// Initialize all to end handler
	for i in 0..<256 {
		table[i] = handle_end
	}
	
	// Set specific handlers
	table[u8(Opcode.Char)] = handle_char
	table[u8(Opcode.Any)] = handle_any
	table[u8(Opcode.Span)] = handle_span
	table[u8(Opcode.End)] = handle_end
	table[u8(Opcode.Jump)] = handle_jump
	table[u8(Opcode.Call)] = handle_call
	table[u8(Opcode.Return)] = handle_return
	table[u8(Opcode.BackCommit)] = handle_backtrack
	table[u8(Opcode.MemoOpen)] = handle_memo_open
	table[u8(Opcode.MemoClose)] = handle_memo_close
	table[u8(Opcode.MemoTreeOpen)] = handle_memo_tree
	table[u8(Opcode.CaptureBegin)] = handle_capture
	table[u8(Opcode.CaptureEnd)] = handle_capture
	table[u8(Opcode.Commit)] = handle_commit
	table[u8(Opcode.Fail)] = handle_fail
	table[u8(Opcode.FailTwice)] = handle_fail_twice
	table[u8(Opcode.Choice)] = handle_choice
	table[u8(Opcode.CheckBegin)] = handle_empty_check
	table[u8(Opcode.CheckEnd)] = handle_empty_check
	
	return table
}

// Global dispatch table (initialized once)
DISPATCH_TABLE: [256]DispatchHandler
DISPATCH_INITIALIZED: bool = false

dispatch_table_init :: proc() {
	DISPATCH_TABLE = build_dispatch_table()
}

// Opcode handlers
handle_char :: proc(state: ^VMState) -> bool {
	// Multi-byte literal optimization
	start_ip := state.ip^
	literal_len := 0
	max_literal := 16
	scan_ip := start_ip
	literal: [16]byte
	
	idata := state.idata
	
	for literal_len < max_literal && scan_ip < len(idata) {
		next_op := decode_opcode(idata[scan_ip])
		if next_op != .Char {
			break
		}
		if scan_ip + 1 >= len(idata) {
			break
		}
		literal[literal_len] = decode_u8(idata[scan_ip + 1], 0)
		literal_len += 1
		scan_ip += 2
	}
	
	if literal_len > 1 {
		remaining := input.remaining_chunk(state.src)
		if len(remaining) >= literal_len {
			match := true
			for i in 0..<literal_len {
				if remaining[i] != literal[i] {
					match = false
					break
				}
			}
			if match {
				input.advance(state.src, literal_len)
				state.ip^ = scan_ip
				return true
			}
		}
		state.success = false
		return false
	} else {
		ch := decode_u8(idata[state.ip^ + 1], 0)
		state.ip^ += 2
		b, ok := input.peek(state.src)
		if ok && b == ch {
			input.advance(state.src, 1)
			return true
		}
		state.success = false
		return false
	}
}

handle_any :: proc(state: ^VMState) -> bool {
	state.ip^ += 1
	b, ok := input.peek(state.src)
	if ok {
		input.advance(state.src, 1)
		return true
	}
	state.success = false
	return false
}

handle_span :: proc(state: ^VMState) -> bool {
	set_id := decode_u8(state.idata[state.ip^ + 1], 0)
	state.ip^ += 2
	set := &state.vm.sets[set_id]
	
	// SIMD fast path
	class := detect_simd_class(set)
	if class != .None {
		remaining := input.remaining_chunk(state.src)
		if len(remaining) >= SIMD_MIN_SIZE {
			n := simd_span(state.src, class)
			if n > 0 {
				return true
			}
		}
	}
	
	// Fallback
	for {
		b, ok := input.peek(state.src)
		if !ok || !charset.has(set, b) {
			break
		}
		input.advance(state.src, 1)
	}
	return true
}

handle_end :: proc(state: ^VMState) -> bool {
	state.ip^ += 1
	return false  // End execution
}

handle_jump :: proc(state: ^VMState) -> bool {
	disp := int(decode_i16(state.idata[state.ip^]))
	state.ip^ += disp
	return true
}

handle_call :: proc(state: ^VMState) -> bool {
	target := decode_u16(state.idata[state.ip^])
	state.ip^ += 3
	
	entry := StackEntry{
		stype = .Ret,
		ret = state.ip^,
	}
	append(&state.st.entries, entry)
	state.ip^ = int(target)
	return true
}

handle_return :: proc(state: ^VMState) -> bool {
	state.ip^ += 1
	if len(state.st.entries) == 0 {
		return false
	}
	
	top := pop(&state.st.entries)
	if top.stype == .Ret {
		state.ip^ = top.ret
		return true
	}
	
	// Should not reach here for Return
	return false
}

handle_backtrack :: proc(state: ^VMState) -> bool {
	off := decode_u8(state.idata[state.ip^ + 1], 0)
	newip := decode_u16(state.idata[state.ip^ + 2])
	state.ip^ += 3
	
	entry := StackEntry{
		stype = .Btrack,
		btrack = {ip = int(newip), off = input.pos(state.src) - int(off)},
	}
	append(&state.st.entries, entry)
	return true
}

handle_memo_open :: proc(state: ^VMState) -> bool {
	id := int(i16(decode_u16(state.idata[state.ip^])))
	state.ip^ += 3
	
	// Check memo table
	pos := input.pos(state.src)
	entry := memo.table_get(state.memtbl, id, pos)
	
	if entry != nil && entry.examined > 0 {
		// Memo hit
		if entry.length > 0 {
			input.advance(state.src, entry.length)
			return true
		} else {
			state.success = false
			return false
		}
	}
	
	// Memo miss - push marker
	memo_entry := StackEntry{
		stype = .Memo,
		memoized = {id = i16(id), pos = pos, count = len(state.st.capt)},
	}
	append(&state.st.entries, memo_entry)
	return true
}

handle_memo_close :: proc(state: ^VMState) -> bool {
	id := int(i16(decode_u16(state.idata[state.ip^])))
	state.ip^ += 3
	
	// Pop memo marker and store result
	if len(state.st.entries) > 0 {
		top := pop(&state.st.entries)
		if top.stype == .Memo {
			pos := top.memoized.pos
			back := input.pos(state.src) - pos
			
			capt_count := len(state.st.capt) - top.memoized.count
			captures: []^memo.Capture
			if capt_count > 0 {
				captures = state.st.capt[top.memoized.count:]
			}
			
			examined := max(state.src.furthest, input.pos(state.src)) - pos + 1
			memo.table_put(state.memtbl, id, pos, back, examined, capt_count, captures)
		}
	}
	return true
}

handle_memo_tree :: proc(state: ^VMState) -> bool {
	// Simplified - delegate to standard handler
	state.ip^ += 2
	return true
}

handle_mark :: proc(state: ^VMState) -> bool {
	state.ip^ += 1
	return true
}

handle_capture :: proc(state: ^VMState) -> bool {
	id := decode_u8(state.idata[state.ip^ + 1], 0)
	state.ip^ += 2
	
	// Pop capture start marker
	if len(state.st.entries) > 0 && state.st.entries[len(state.st.entries) - 1].stype == .Capt {
		top := pop(&state.st.entries)
		start := top.memoized.pos
		back := input.pos(state.src) - start
		
		capt := memo.capture_new(int(id), start, back, nil)
		append(&state.st.capt, capt)
	}
	return true
}

handle_commit :: proc(state: ^VMState) -> bool {
	disp := int(decode_i16(state.idata[state.ip^]))
	state.ip^ += disp
	
	// Pop and discard top backtrack entry
	if len(state.st.entries) > 0 {
		pop(&state.st.entries)
	}
	return true
}

handle_fail :: proc(state: ^VMState) -> bool {
	state.success = false
	return false
}

handle_fail_twice :: proc(state: ^VMState) -> bool {
	// Pop two backtrack entries
	if len(state.st.entries) > 0 {
		pop(&state.st.entries)
	}
	if len(state.st.entries) > 0 {
		pop(&state.st.entries)
	}
	
	state.success = false
	return false
}

handle_choice :: proc(state: ^VMState) -> bool {
	disp := int(decode_i16(state.idata[state.ip^]))
	state.ip^ += 3
	
	entry := StackEntry{
		stype = .Btrack,
		btrack = {ip = state.ip^ + disp, off = input.pos(state.src)},
	}
	append(&state.st.entries, entry)
	return true
}

handle_empty_check :: proc(state: ^VMState) -> bool {
	flags := decode_u8(state.idata[state.ip^ + 1], 0)
	disp := int(decode_i16(state.idata[state.ip^ + 2]))
	state.ip^ += 4
	
	pos := input.pos(state.src)
	empty := true
	
	// Check empty assertions
	if (flags & 1) != 0 {  // %begin_line
		if pos > 0 {
			input.seek_to(state.src, pos - 1)
			b, ok := input.peek(state.src)
			if !ok || b != '\n' {
				empty = false
			}
			input.seek_to(state.src, pos)
		}
	}
	
	if empty {
		return true
	} else {
		state.ip^ += disp
		return true
	}
}

// Main dispatch loop using computed goto pattern
exec_dispatch :: proc(
	vm: ^Code,
	ip: ^int,
	st: ^Stack,
	src: ^input.Input,
	memtbl: ^memo.Table,
) -> (bool, int, ^memo.Capture, []ParseError) {
	// Initialize dispatch table on first call
	if !DISPATCH_INITIALIZED {
		DISPATCH_TABLE = build_dispatch_table()
		DISPATCH_INITIALIZED = true
	}
	
	// Convert insns from []u8 to []u32 for decoding
	idata := mem.slice_ptr(cast(^u32)raw_data(vm.insns), len(vm.insns) / 4)
	
	state := VMState{
		vm = vm,
		ip = ip,
		st = st,
		src = src,
		memtbl = memtbl,
		idata = idata,
		success = true,
		err_count = 0,
	}
	
	// Main dispatch loop
	for {
		if state.ip^ < 0 || state.ip^ >= len(state.idata) {
			break
		}
		
		opcode_val := decode_opcode(state.idata[state.ip^])
		handler := DISPATCH_TABLE[u8(opcode_val)]
		
		if !handler(&state) {
			break
		}
	}
	
	err_slice: []ParseError
	if state.err_count > 0 {
        //  NOTE(david): did this just to silence the warning
		err_slice = slice.clone(state.errs[:state.err_count])
	}
	
	return state.success, input.pos(src), nil, err_slice
}
