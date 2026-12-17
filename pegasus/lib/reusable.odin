package pegasus

// Simplified reusable parser - eliminates compilation overhead

import "core:strings"
import "memo"

// Reusable parser - just caches compiled code
ReusableParser :: struct {
	vm_code: Code,
}

// Compile grammar once
reusable_compile :: proc(grammar: string) -> (^ReusableParser, bool) {
	patt, err := init_re_compilation(grammar)
	if err {
		return nil, false
	}
	
	prog, err2 := compile(patt)
	if err2 {
		return nil, false
	}
	
	rp := new(ReusableParser)
	rp.vm_code = encode(prog)
	
	return rp, true
}

// Parse with cached code
reusable_parse :: proc(rp: ^ReusableParser, input: string) -> (bool, int, ^memo.Capture, []ParseError) {
	reader: strings.Reader
	strings.reader_init(&reader, input)
	return exec(&rp.vm_code, &reader, nil)
}

// Cleanup
reusable_destroy :: proc(rp: ^ReusableParser) {
	if rp != nil {
		free(rp)
	}
}

// Simple API
match_reusable :: proc(grammar: string, input: string) -> (bool, int, ^memo.Capture, []ParseError) {
	rp, ok := reusable_compile(grammar)
	if !ok {
		errs := make([]ParseError, 1)
		errs[0] = ParseError{message = "Failed to compile grammar", pos = 0}
		return false, 0, nil, errs
	}
	defer reusable_destroy(rp)
	return reusable_parse(rp, input)
}

// Batch parse - shows real benefit
batch_parse :: proc(grammar: string, inputs: []string) -> ([]bool, []int) {
	rp, ok := reusable_compile(grammar)
	if !ok {
		return nil, nil
	}
	defer reusable_destroy(rp)
	
	results := make([]bool, len(inputs))
	positions := make([]int, len(inputs))
	
	for input, i in inputs {
		ok, pos, _, _ := reusable_parse(rp, input)
		results[i] = ok
		positions[i] = pos
	}
	
	return results, positions
}
