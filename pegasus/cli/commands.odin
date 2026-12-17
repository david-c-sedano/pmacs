package main

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"
import pegasus "../lib"
import "../lib/memo"

// ParseOptions holds output formatting options
ParseOptions :: struct {
	json:       bool,
	tree_only:  bool,
	no_code:    bool,
	treesitter: bool,
}

// parse_command handles "pegasus parse <file> [grammar]"
parse_command :: proc(args: []string, opts: ParseOptions = {}) {
	file_path := args[0]

	// Check file exists
	if !os.exists(file_path) {
		fmt.eprintf("Error: File not found: %s\n", file_path)
		os.exit(1)
	}

	// Read input file
	data, err := os.read_entire_file_from_path(file_path, context.allocator)
	if err != nil {
		fmt.eprintf("Error reading file: %v\n", err)
		os.exit(1)
	}
	defer delete(data)

	// Determine grammar
	grammar := ""
	ext := ""
	if len(args) >= 2 {
		// Grammar provided as second argument
		gram_bytes, gram_err := os.read_entire_file_from_path(args[1], context.allocator)
		if gram_err != nil {
			fmt.eprintfln("cannot read grammar file: %s", args[1])
			os.exit(2)
		}
		defer delete(gram_bytes)
		grammar = string(gram_bytes)
		ext = ".peg"  // Default when grammar is provided
	} else {
		// Auto-detect grammar from extension
		if dot_idx := strings.last_index(file_path, "."); dot_idx >= 0 {
			ext = file_path[dot_idx:]
		}
		
		// Always use the standard JavaScript grammar
		// The --treesitter flag activates post-processing, not a different grammar
		grammar = detect_grammar(ext)
		
		if grammar == "" {
			fmt.eprintf("Error: Cannot auto-detect grammar for extension: %s\n", ext)
			fmt.eprintln("Provide a .peg grammar file as second argument.")
			os.exit(1)
		}
	}

	// Parse with timing
	start := time.now()
	ok, pos, capt, errs := pegasus.match(grammar, string(data))
	duration := time.since(start)

	// Handle grammar errors
	if len(errs) > 0 {
		for e in errs {
			fmt.eprintfln("grammar error: %s", e.message)
		}
		os.exit(2)
	}

	// Output results
	names := pegasus.get_capture_names()

	print_parse_results(ParseResult{
		file_path = file_path,
		grammar_name = grammar_name(ext),
		total = len(data),
		pos = pos,
		duration = duration,
		ok = ok,
		capt = capt,
		names = names,
		data = data,
	}, opts)

	if !ok {
		os.exit(1)
	}
}

// parse_direct handles "pegasus <file>" (shorthand mode)
parse_direct :: proc(file_path: string, opts: ParseOptions = {}) {
	// Check file exists
	if !os.exists(file_path) {
		fmt.eprintf("Error: File not found: %s\n", file_path)
		os.exit(1)
	}

	// Read input file
	data, err := os.read_entire_file_from_path(file_path, context.allocator)
	if err != nil {
		fmt.eprintf("Error reading file: %v\n", err)
		os.exit(1)
	}
	defer delete(data)

	// Auto-detect grammar
	ext := ""
	if dot_idx := strings.last_index(file_path, "."); dot_idx >= 0 {
		ext = file_path[dot_idx:]
	}

	// Always use the standard grammar detection
	// The --treesitter flag activates post-processing, not a different grammar
	grammar := detect_grammar(ext)
	
	if grammar == "" {
		fmt.eprintf("Error: Cannot auto-detect grammar for extension: %s\n", ext)
		fmt.eprintln("Usage: pegasus parse <file> [grammar.peg]")
		os.exit(1)
	}

	// Parse with timing
	start := time.now()
	ok, pos, capt, errs := pegasus.match(grammar, string(data))
	duration := time.since(start)

	// Handle grammar errors
	if len(errs) > 0 {
		for e in errs {
			fmt.eprintfln("grammar error: %s", e.message)
		}
		os.exit(2)
	}

	// Output results
	names := pegasus.get_capture_names()

	print_parse_results(ParseResult{
		file_path = file_path,
		grammar_name = grammar_name(ext),
		total = len(data),
		pos = pos,
		duration = duration,
		ok = ok,
		capt = capt,
		names = names,
		data = data,
	}, opts)

	if !ok {
		os.exit(1)
	}
}
