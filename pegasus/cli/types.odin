package main

import "core:flags"
import "core:time"
import "../lib/memo"

VERSION :: "1.3.0"

// ParseResult contains all data needed to display parse results
ParseResult :: struct {
	file_path:    string,
	grammar_name: string,
	total:        int,
	pos:          int,
	duration:     time.Duration,
	ok:           bool,
	capt:         ^memo.Capture,
	names:        map[int]string,
	data:         []u8,
}

// Args defines CLI arguments for the parse command
Args :: struct {
	grammar:    string `args:"pos=0" usage:"Path to .peg grammar file (optional with auto-detect)."`,
	input:      string `args:"pos=1" usage:"Input string or file to parse."`,
	file:       string `args:"name=file" usage:"Read input from file."`,
	quiet:      bool   `args:"name=quiet" usage:"Suppress output, only set exit code."`,
	raw:        bool   `args:"name=raw" usage:"Show raw capture output without tree formatting."`,
	json:       bool   `args:"name=json" usage:"Output results as JSON."`,
	tree_only:  bool   `args:"name=tree" usage:"Show only the capture tree."`,
	no_code:    bool   `args:"name=no-code" usage:"Hide source code snippets in tree output."`,
	treesitter: bool   `args:"name=treesitter" usage:"Use tree-sitter compatible node names."`,
}

