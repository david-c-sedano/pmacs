package main

import "core:os"

// grammar_cache stores loaded grammars
grammar_cache: map[string]string

// detect_grammar returns grammar string based on file extension
// For JavaScript, loads the full ES2025 grammar from file or uses fallback
detect_grammar :: proc(ext: string) -> string {
	switch ext {
	case ".js", ".mjs", ".cjs", ".jsx":
		return get_js_grammar()
	case ".json":
		return JSON_GRAMMAR
	case ".peg", ".pegasus":
		return PEG_GRAMMAR
	case ".xml", ".html", ".htm":
		return XML_GRAMMAR
	case ".txt":
		return TEXT_GRAMMAR
	case "":
		return GENERIC_GRAMMAR
	}
	return ""
}

// get_js_grammar returns the JavaScript grammar, loading from file if available
get_js_grammar :: proc() -> string {
	// Check if already loaded
	if grammar, ok := grammar_cache["js"]; ok {
		return grammar
	}
	
	// Try to load from file
	data, err := os.read_entire_file_from_path("grammars/javascript.peg", context.allocator)
	if err == nil {
		grammar_cache["js"] = string(data)
		return grammar_cache["js"]
	}
	
	// Fallback to embedded simplified grammar
	return JS_GRAMMAR_FALLBACK
}

// get_js_grammar_treesitter returns the Tree-sitter compatible JavaScript grammar
get_js_grammar_treesitter :: proc() -> string {
	// Check if already loaded
	if grammar, ok := grammar_cache["js_treesitter"]; ok {
		return grammar
	}
	
	// Try to load from file
	data, err := os.read_entire_file_from_path("grammars/javascript_treesitter_compat.peg", context.allocator)
	if err == nil {
		grammar_cache["js_treesitter"] = string(data)
		return grammar_cache["js_treesitter"]
	}
	
	// Fallback to standard grammar
	return get_js_grammar()
}

// grammars_init initializes the grammar cache
grammars_init :: proc() {
	// Pre-load JS grammar at startup
	get_js_grammar()
}

// grammar_name returns display name for grammar type
grammar_name :: proc(ext: string) -> string {
	switch ext {
	case ".js", ".mjs", ".cjs", ".jsx": return "javascript"
	case ".json": return "json"
	case ".peg", ".pegasus": return "peg"
	case ".xml", ".html", ".htm": return "xml/html"
	case ".txt": return "text"
	case: return "generic"
	}
}

JSON_GRAMMAR :: `Value <- Object / Array / String / Number / True / False / Null
Object <- '{' (Pair (',' Pair)*)? '}'
Pair <- String ':' Value
Array <- '[' (Value (',' Value)*)? ']'
String <- '"' ([^"\] / '\' ["\/bfnrt])* '"'
Number <- '-'? ('0' / [1-9][0-9]*) ('.' [0-9]+)? ([eE][+-]?[0-9]+)?
True <- 'true'
False <- 'false'
Null <- 'null'
`

PEG_GRAMMAR :: `Grammar <- Definition+
Definition <- Identifier LEFTARROW Expression
Expression <- Sequence (SLASH Sequence)*
Sequence <- Prefix*
Prefix <- (AND / NOT)? Suffix
Suffix <- Primary (QUESTION / STAR / PLUS)?
Primary <- Identifier !LEFTARROW / OPEN Expression CLOSE / Literal / Class / DOT
Identifier <- [a-zA-Z_][a-zA-Z0-9_]*
Literal <- ['] ([^'])* ['] / ["] ([^"])* ["]
Class <- '[' ([^\]])* ']'
DOT <- '.'
AND <- '&'
NOT <- '!'
QUESTION <- '?'
STAR <- '*'
PLUS <- '+'
SLASH <- '/'
LEFTARROW <- '<-'
OPEN <- '('
CLOSE <- ')'
`

XML_GRAMMAR :: `Document <- (Tag / Text)*
Tag <- LT (!GT)* GT
Text <- (!LT .)+
LT <- '<'
GT <- '>'
`

TEXT_GRAMMAR :: `Text <- .+`

GENERIC_GRAMMAR :: `Any <- .+`
