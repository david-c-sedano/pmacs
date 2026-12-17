package pegasus

// Test parsing large files to identify the bottleneck

import "core:fmt"
import "core:strings"
import "core:testing"
import "core:mem/virtual"
import "core:os"
import "core:time"

// Reuse JSON grammar from test_complex_aot.odin
JSON_GRAMMAR_LARGE :: `
Json   <- Object / Array
Object <- "{" (Pair ("," Pair)*)? "}"
Pair   <- String ":" Value
Array  <- "[" (Value ("," Value)*)? "]"
Value  <- String / Number / Object / Array / "true" / "false" / "null"
String <- '"' [^"]* '"'
Number <- [0-9]+
`

@(test)
test_large_file_parsing :: proc(t: ^testing.T) {
    fmt.println("\n╔════════════════════════════════════════════════════════════════════╗")
    fmt.println("║     Large File Parsing Test - Finding the Bottleneck               ║")
    fmt.println("╚════════════════════════════════════════════════════════════════════╝")
    
    // Use working JSON grammar
    grammar := JSON_GRAMMAR_LARGE
    
    fmt.println("\n🧪 Testing compile with JSON grammar...")
    
    re_init()
    patt, parse_err := init_re_compilation(grammar)
    if parse_err {
        fmt.println("❌ Grammar parse failed")
        return
    }
    
    // Check what we got
    gn, ok := patt.(^GrammarNode)
    if !ok {
        fmt.printf("❌ Not a GrammarNode: %T\n", patt)
        return
    }
    fmt.printf("✅ GrammarNode with %d rules\n", len(gn.defs))
    for name, _ in gn.defs {
        fmt.printf("  Rule: %s\n", name)
    }
    
    // Try compile directly
    prog, compile_err := compile(patt)
    if compile_err {
        fmt.println("❌ Compile failed (has OpenCall)")
    } else {
        fmt.println("✅ Compile succeeded")
    }
}

@(test)
test_js_file_chunked :: proc(t: ^testing.T) {
    arena: virtual.Arena
    assert(virtual.arena_init_growing(&arena) == .None)
    defer virtual.arena_destroy(&arena)
    context.allocator = virtual.arena_allocator(&arena)
    
    fmt.println("\n╔════════════════════════════════════════════════════════════════════╗")
    fmt.println("║     Chunked JS File Parsing                                        ║")
    fmt.println("╚════════════════════════════════════════════════════════════════════╝")
    
    // Load a real JS file
    js_path := ".opencode/node_modules/zod/v4/core/api.js"
    file_data, file_err := os.read_entire_file_from_path(js_path, context.allocator)
    if file_err != os.ERROR_NONE {
        fmt.printf("❌ Could not load %s\n", js_path)
        return
    }
    defer delete(file_data, allocator = context.allocator)
    
    full_content := string(file_data)
    fmt.printf("📄 Full file: %d bytes\n", len(full_content))
    
    // Simple JS grammar
    grammar := `
Expr <- [a-zA-Z_][a-zA-Z0-9_]* / [0-9]+ / "{" / "}" / "(" / ")" / ";" / ":" / "," / "=" / "+" / "-" / "*" / "/" / "." / "'" / '"'
`
    
    re_init()
    patt, parse_err := init_re_compilation(grammar)
    if parse_err {
        fmt.println("❌ Grammar parse failed")
        return
    }
    
    prog, compile_ok := compile(patt)
    if !compile_ok {
        fmt.println("❌ Compile failed")
        return
    }
    
    vm_code := encode(prog)
    
    // Test with increasing chunks
    chunk_sizes := []int{100, 500, 1000, 2000, 5000, 10000, 20000}
    
    for chunk_size in chunk_sizes {
        if chunk_size > len(full_content) {
            break
        }
        
        chunk := full_content[:chunk_size]
        
        reader: strings.Reader
        strings.reader_init(&reader, chunk)
        start := time.now()
        _, pos, _, _ := exec(&vm_code, &reader, nil)
        elapsed := time.since(start)
        
        fmt.printf("  %6d bytes: parsed %d chars in %.3f ms\n", 
                   chunk_size, pos, time.duration_milliseconds(elapsed))
    }
}
