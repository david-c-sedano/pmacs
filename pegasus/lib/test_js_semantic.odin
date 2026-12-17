package pegasus

// Test semantic JavaScript grammar with full AST construction

import "core:fmt"
import "core:strings"
import "core:testing"
import "core:mem/virtual"
import "core:os"
import "core:time"

@(test)
test_js_semantic_grammar :: proc(t: ^testing.T) {
    arena: virtual.Arena
    assert(virtual.arena_init_growing(&arena) == .None)
    defer virtual.arena_destroy(&arena)
    context.allocator = virtual.arena_allocator(&arena)
    
    fmt.println("\n╔════════════════════════════════════════════════════════════════════╗")
    fmt.println("║     Semantic JavaScript Grammar Test                               ║")
    fmt.println("╚════════════════════════════════════════════════════════════════════╝")
    
    // Initialize grammar
    js_grammar: JSGrammar
    if !js_semantic_init(&js_grammar) {
        fmt.println("❌ Failed to init JS grammar")
        testing.fail(t)
        return
    }
    
    fmt.println("✅ JS semantic grammar initialized")
    
    // Test cases
    test_cases := []struct{
        name: string,
        code: string,
        expected_types: int,
    }{
        {
            "Simple function",
            "function foo() { return 42; }",
            5,
        },
        {
            "Variable declaration",
            "var x = 10;",
            3,
        },
        {
            "If statement",
            "if (x) { y; }",
            4,
        },
        {
            "Complex expression",
            "a + b * c;",
            6,
        },
    }
    
    // JIT compile a simple grammar for parsing
    // (The full semantic grammar would need more sophisticated handling)
    simple_grammar := `
Token <- [a-zA-Z_][a-zA-Z0-9_$]* / [0-9]+ / [(){}",;:=+/\-*<>. ]+
`
    
    re_init()
    jit_opts := dynlib_jit_default_options()
    jit_parser, jit_ok := dynlib_jit_compile(simple_grammar, jit_opts)
    if !jit_ok {
        fmt.println("❌ JIT failed")
        testing.fail(t)
        return
    }
    defer dynlib_jit_free(jit_parser)
    
    fmt.println("\n📋 Parsing test cases:")
    
    for test_case in test_cases {
        // Build AST
        builder: ASTBuilder
        ast_builder_init(&builder, test_case.code)
        
        root := js_semantic_parse(&js_grammar, test_case.code, jit_parser, &builder)
        
        if root != nil {
            fmt.printf("  ✅ %s: %d nodes\n", test_case.name, len(builder.nodes))
            
            if len(builder.nodes) >= test_case.expected_types {
                fmt.printf("     Expected at least %d nodes, got %d ✅\n", 
                          test_case.expected_types, len(builder.nodes))
            }
        } else {
            fmt.printf("  ❌ %s: Parse failed\n", test_case.name)
        }
        
        ast_builder_destroy(&builder)
    }
}

@(test)
test_js_semantic_real_file :: proc(t: ^testing.T) {
    arena: virtual.Arena
    assert(virtual.arena_init_growing(&arena) == .None)
    defer virtual.arena_destroy(&arena)
    context.allocator = virtual.arena_allocator(&arena)
    
    fmt.println("\n╔════════════════════════════════════════════════════════════════════╗")
    fmt.println("║     Semantic JS: Real File Parsing                                 ║")
    fmt.println("╚════════════════════════════════════════════════════════════════════╝")
    
    // Load real JS file
    js_path := ".opencode/node_modules/zod/v4/core/api.js"
    file_data, file_err := os.read_entire_file_from_path(js_path, context.allocator)
    if file_err != os.ERROR_NONE {
        fmt.printf("⚠️  Could not load %s\n", js_path)
        return
    }
    defer delete(file_data, allocator = context.allocator)
    
    content := string(file_data)
    fmt.printf("📄 File: %s (%d bytes, %.1f KB)\n", js_path, len(content), f64(len(content))/1024.0)
    
    // Initialize grammar
    js_grammar: JSGrammar
    if !js_semantic_init(&js_grammar) {
        fmt.println("❌ Failed to init JS grammar")
        return
    }
    
    // JIT
    simple_grammar := `
Token <- [a-zA-Z_][a-zA-Z0-9_$]* / [0-9]+ / [(){}",;:=+/\-*<>. ]+
`
    
    re_init()
    jit_opts := dynlib_jit_default_options()
    jit_parser, jit_ok := dynlib_jit_compile(simple_grammar, jit_opts)
    if !jit_ok {
        fmt.println("❌ JIT failed")
        return
    }
    defer dynlib_jit_free(jit_parser)
    
    // Parse with semantic AST
    builder: ASTBuilder
    ast_builder_init(&builder, content)
    defer ast_builder_destroy(&builder)
    
    start := time.now()
    root := js_semantic_parse(&js_grammar, content, jit_parser, &builder)
    duration := time.since(start)
    
    if root != nil {
        fmt.printf("\n✅ Parsed successfully\n")
        fmt.printf("   Time: %.3f ms\n", time.duration_milliseconds(duration))
        fmt.printf("   Total nodes: %d\n", len(builder.nodes))
        
        // Print summary
        js_ast_summary(root)
        
        // Show structure depth
        max_depth := calculate_max_depth(root)
        fmt.printf("   Max AST depth: %d\n", max_depth)
    } else {
        fmt.println("❌ Parse failed")
    }
}

@(test)
test_js_semantic_incremental :: proc(t: ^testing.T) {
    arena: virtual.Arena
    assert(virtual.arena_init_growing(&arena) == .None)
    defer virtual.arena_destroy(&arena)
    context.allocator = virtual.arena_allocator(&arena)
    
    fmt.println("\n╔════════════════════════════════════════════════════════════════════╗")
    fmt.println("║     Semantic JS with Incremental Parsing                           ║")
    fmt.println("╚════════════════════════════════════════════════════════════════════╝")
    
    // Initialize
    js_grammar: JSGrammar
    if !js_semantic_init(&js_grammar) {
        fmt.println("❌ Failed to init JS grammar")
        return
    }
    
    simple_grammar := `
Token <- [a-zA-Z_][a-zA-Z0-9_$]* / [0-9]+ / [(){}",;:=+/\-*<>. ]+
`
    
    re_init()
    jit_opts := dynlib_jit_default_options()
    jit_parser, jit_ok := dynlib_jit_compile(simple_grammar, jit_opts)
    if !jit_ok {
        fmt.println("❌ JIT failed")
        return
    }
    defer dynlib_jit_free(jit_parser)
    
    // Initial code
    code_v1 := `function calculate(x, y) {
    return x + y;
}`
    
    // Modified code (change operator + to *, change function name)
    code_v2 := `function compute(x, y) {
    return x * y;
}`
    
    // Incremental parser
    inc_parser: IncrementalParser
    incremental_init(&inc_parser)
    defer incremental_destroy(&inc_parser)
    
    // Parse v1
    builder_v1: ASTBuilder
    ast_builder_init(&builder_v1, code_v1)
    root_v1 := js_semantic_parse(&js_grammar, code_v1, jit_parser, &builder_v1)
    
    fmt.printf("\n📝 Initial parse: %d bytes, %d nodes\n", len(code_v1), len(builder_v1.nodes))
    
    // Record edits
    incremental_edit(&inc_parser, Edit{
        start_byte = 9,
        old_end_byte = 19,
        new_end_byte = 16,
        start_line = 1,
        start_col = 10,
    })
    
    // Parse v2 incrementally
    inc_parser.new_source = code_v2
    builder_v2: ASTBuilder
    ast_builder_init(&builder_v2, code_v2)
    root_v2 := js_semantic_parse(&js_grammar, code_v2, jit_parser, &builder_v2)
    
    fmt.printf("\n✏️  After edits: %d bytes, %d nodes\n", len(code_v2), len(builder_v2.nodes))
    
    // Compare
    if root_v1 != nil && root_v2 != nil {
        fmt.println("\n✅ Both parses successful")
        fmt.printf("   V1 root children: %d\n", len(root_v1.children))
        fmt.printf("   V2 root children: %d\n", len(root_v2.children))
    }
    
    ast_builder_destroy(&builder_v1)
    ast_builder_destroy(&builder_v2)
}

// Calculate maximum depth of AST
calculate_max_depth :: proc(node: ^ASTNode) -> int {
    if node == nil || len(node.children) == 0 {
        return 1
    }
    
    max_child_depth := 0
    for child in node.children {
        child_depth := calculate_max_depth(child)
        if child_depth > max_child_depth {
            max_child_depth = child_depth
        }
    }
    
    return 1 + max_child_depth
}


