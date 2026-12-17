package main

// Pegasus CLI - Unified version combining lib/main.odin and cmd/pegasus/main.odin

import "core:fmt"
import "core:os"
import "core:strings"

// parse_flags extracts flags from args and returns (remaining_args, options)
parse_flags :: proc(args: []string) -> (remaining: [dynamic]string, opts: ParseOptions) {
	remaining = make([dynamic]string, context.allocator)
	
	for arg in args {
		switch arg {
		case "--json", "-j":
			opts.json = true
		case "--tree", "-t":
			opts.tree_only = true
		case "--no-code", "-nc":
			opts.no_code = true
		case "--treesitter", "-ts":
			opts.treesitter = true
		case:
			append(&remaining, arg)
		}
	}
	
	return remaining, opts
}

main :: proc() {
	// Initialize grammars (loads JS grammar from file if available)
	grammars_init()
	
	if len(os.args) < 2 {
		print_help()
		return
	}

	command := os.args[1]

	switch command {
	case "parse", "p":
		// Remove command from args and parse remaining
		if len(os.args) < 3 {
			fmt.eprintln("Usage: pegasus parse <file> [grammar.peg] [--json] [--tree] [--no-code]")
			os.exit(1)
		}
		remaining, opts := parse_flags(os.args[2:])
		parse_command(remaining[:], opts)
	case "version", "v", "--version":
		fmt.printf("Pegasus CLI v%s\n", VERSION)
	case "help", "h", "--help", "-h":
		print_help()
	case:
		// Try direct file parsing (auto-detect mode)
		// Check if command is a flag (shouldn't happen in position 1, but handle gracefully)
		if strings.has_prefix(command, "--") {
			fmt.eprintln("Error: Expected a file path, got a flag:", command)
			fmt.eprintln("Usage: pegasus <file> [--json] [--tree] [--no-code]")
			os.exit(1)
		}
		// Parse flags from remaining args
		remaining, opts := parse_flags(os.args[2:])
		// We don't use remaining here since command is the file
		// But we pass opts to parse_direct
		parse_direct(command, opts)
	}
}
