package main

import "core:os"
import "core:strings"
import "../lib/memo"

// escape_for_display replaces control characters with visible representations.
escape_for_display :: proc(s: string) -> string {
	buf := strings.builder_make()
	for ch in s {
		switch ch {
		case '\n':
			strings.write_string(&buf, "\\n")
		case '\r':
			strings.write_string(&buf, "\\r")
		case '\t':
			strings.write_string(&buf, "\\t")
		case:
			strings.write_rune(&buf, ch)
		}
	}
	return strings.to_string(buf)
}

// collect_children returns the logical children of a capture, flattening Dummy nodes.
collect_children :: proc(c: ^memo.Capture) -> []^memo.Capture {
	if c == nil || len(c.children) == 0 {
		return nil
	}

	result: [dynamic]^memo.Capture
	for child in c.children {
		if child.typ == .Dummy {
			inner := collect_children(child)
			append(&result, ..inner)
		} else {
			append(&result, child)
		}
	}
	return result[:]
}

// read_stdin reads all bytes from stdin using chunked reads.
read_stdin :: proc() -> string {
	buf: [dynamic]u8
	chunk: [4096]u8
	for {
		n, err := os.read(os.stdin, chunk[:])
		if n > 0 {
			append(&buf, ..chunk[:n])
		}
		if err != nil || n == 0 {
			break
		}
	}
	return string(buf[:])
}
