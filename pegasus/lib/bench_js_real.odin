package pegasus

// Benchmark: Parse real JavaScript files with AOT, VM, and JIT

import "core:fmt"
import "core:time"
import "core:strings"
import "core:testing"
import "core:mem/virtual"
import "core:os"
import "core:c/libc"

when #config(BENCH, false) {

JS_FILE_PATH_1 :: ".opencode/node_modules/zod/v4/core/api.js"
JS_FILE_PATH_2 :: ".opencode/node_modules/zod/v4/core/checks.js"

@(test)
bench_js_real_files :: proc(t: ^testing.T) {
    arena: virtual.Arena
    assert(virtual.arena_init_growing(&arena) == .None)
    defer virtual.arena_destroy(&arena)
    context.allocator = virtual.arena_allocator(&arena)
    
    fmt.println("\n╔════════════════════════════════════════════════════════════════════╗")
    fmt.println("║     Real JavaScript File Parsing Benchmark                         ║")
    fmt.println("╚════════════════════════════════════════════════════════════════════╝")
    
    // Load JS files
    file1_data, file1_err := os.read_entire_file_from_path(JS_FILE_PATH_1, context.allocator)
    file2_data, file2_err := os.read_entire_file_from_path(JS_FILE_PATH_2, context.allocator)
    
    if file1_err != os.ERROR_NONE || file2_err != os.ERROR_NONE {
        fmt.println("⚠️  Could not load JS files, skipping benchmark")
        return
    }
    defer delete(file1_data, allocator = context.allocator)
    defer delete(file2_data, allocator = context.allocator)
    
    file1_content := string(file1_data)
    file2_content := string(file2_data)
    
    fmt.printf("\n📁 File 1: %s (%d bytes, ~%d lines)\n", JS_FILE_PATH_1, len(file1_content), strings.count(file1_content, "\n"))
    fmt.printf("📁 File 2: %s (%d bytes, ~%d lines)\n", JS_FILE_PATH_2, len(file2_content), strings.count(file2_content, "\n"))
    
    // Use the working JS grammar from test_js_real.odin
    grammar := `
Program     <- Statement*
Statement   <- VariableDecl / FunctionDecl / ExpressionStmt / Block / IfStmt / ReturnStmt / EmptyStmt
VariableDecl<- "var" / "let" / "const" Identifier ("=" Expression)? ";"
FunctionDecl<- "function" Identifier "(" ParamList? ")" Block
ParamList   <- Identifier ("," Identifier)*
Block       <- "{" Statement* "}"
IfStmt      <- "if" "(" Expression ")" Statement ("else" Statement)?
ReturnStmt  <- "return" Expression? ";"
ExpressionStmt<- Expression ";"
EmptyStmt   <- ";"

Expression  <- AssignmentExpr
AssignmentExpr<- Identifier "=" AssignmentExpr / ConditionalExpr
ConditionalExpr<- LogicalOrExpr ("?" Expression ":" Expression)?
LogicalOrExpr<- LogicalAndExpr ("||" LogicalAndExpr)*
LogicalAndExpr<- EqualityExpr ("&&" EqualityExpr)*
EqualityExpr<- RelationalExpr (("==" / "!=") RelationalExpr)*
RelationalExpr<- AdditiveExpr (("<" / ">" / "<=" / ">=") AdditiveExpr)*
AdditiveExpr<- MultiplicativeExpr (("+" / "-") MultiplicativeExpr)*
MultiplicativeExpr<- UnaryExpr (("*" / "/" / "%") UnaryExpr)*
UnaryExpr   <- ("!" / "-" / "+") UnaryExpr / PostfixExpr
PostfixExpr <- PrimaryExpr ("++" / "--")?
PrimaryExpr <- Identifier / Number / String / "true" / "false" / "null" / "undefined" / ObjectLiteral / ArrayLiteral / "(" Expression ")"

ObjectLiteral<- "{" (Property ("," Property)*)? "}"
Property    <- Identifier ":" Expression
ArrayLiteral<- "[" (Expression ("," Expression)*)? "]"

Identifier  <- [a-zA-Z_][a-zA-Z0-9_]*
Number      <- [0-9]+("."[0-9]+)?
String      <- '"' [^"]* '"' / "'" [^']* "'"
`
    
    // Initialize
    re_init()
    patt, parse_err := init_re_compilation(grammar)
    if parse_err {
        fmt.println("❌ Grammar parse failed")
        return
    }
    
    // Compile to VM
    prog, compile_ok := compile(patt)
    if !compile_ok {
        fmt.println("❌ Failed to compile to VM")
        return
    }
    vm_code := encode(prog)
    
    // Test with truncated content first (first 1000 chars)
    test_content := file1_content
    if len(test_content) > 1000 {
        test_content = test_content[:1000]
    }
    
    fmt.printf("\n🧪 Testing with truncated content (first %d chars):\n", len(test_content))
    fmt.printf("   Sample: %.60s...\n", test_content)
    
    // VM Benchmark
    iterations := 100
    start := time.now()
    vm_ok := true
    for _ in 0..<iterations {
        reader: strings.Reader
        strings.reader_init(&reader, test_content)
        _, _, match_len, _ := exec(&vm_code, &reader, nil)
        if match_len == nil {
            vm_ok = false
        }
    }
    vm_duration := time.since(start)
    vm_ms := time.duration_milliseconds(vm_duration) / f64(iterations)
    
    fmt.printf("\n📊 VM Results:\n")
    fmt.printf("   Time: %.3f ms/parse (%d iterations)\n", vm_ms, iterations)
    fmt.printf("   Success: %v\n", vm_ok)
    
    // JIT Benchmark
    jit_opts := dynlib_jit_default_options()
    jit_parser, jit_ok := dynlib_jit_compile(grammar, jit_opts)
    
    if jit_ok {
        defer dynlib_jit_free(jit_parser)
        
        // Warmup
        for _ in 0..<10 {
            _ = dynlib_jit_parse(jit_parser, test_content)
        }
        
        start = time.now()
        jit_parse_ok := true
        for _ in 0..<iterations {
            result := dynlib_jit_parse(jit_parser, test_content)
            if !result.ok {
                jit_parse_ok = false
            }
        }
        jit_duration := time.since(start)
        jit_ms := time.duration_milliseconds(jit_duration) / f64(iterations)
        
        fmt.printf("\n📊 JIT Results:\n")
        fmt.printf("   Time: %.3f ms/parse (%d iterations)\n", jit_ms, iterations)
        fmt.printf("   Success: %v\n", jit_parse_ok)
        if vm_ms > 0 && jit_ms > 0 {
            fmt.printf("   Speedup: %.1fx vs VM\n", vm_ms / jit_ms)
        }
    } else {
        fmt.println("\n⚠️  JIT not available")
    }
    
    // AOT Benchmark
    aot_opts := aot_default_options()
    aot_opts.output_file = "/tmp/pegasus_js_benchmark"
    aot_success, aot_compile_ms, aot_err := aot_compile(grammar, aot_opts)
    
    if aot_success {
        fmt.printf("\n📊 AOT Results:\n")
        fmt.printf("   Compile time: %.2f ms\n", aot_compile_ms)
        
        // Write test content to file
        temp_input := "/tmp/js_test_input.txt"
        _ = os.write_entire_file_from_bytes(temp_input, transmute([]byte)test_content)
        
        // Benchmark AOT execution
        start = time.now()
        aot_parse_ok := true
        for _ in 0..<iterations {
            cmd := fmt.tprintf("%s \"$(cat %s)\" > /dev/null 2>&1", aot_opts.output_file, temp_input)
            result := libc.system(strings.clone_to_cstring(cmd, context.allocator))
            if result != 0 {
                aot_parse_ok = false
            }
        }
        aot_duration := time.since(start)
        aot_ms := time.duration_milliseconds(aot_duration) / f64(iterations)
        
        fmt.printf("   Execution: %.3f ms/parse (%d iterations)\n", aot_ms, iterations)
        fmt.printf("   Success: %v\n", aot_parse_ok)
        if vm_ms > 0 && aot_ms > 0 {
            speedup := vm_ms / aot_ms
            if speedup >= 1.0 {
                fmt.printf("   Speedup: %.1fx vs VM ✅\n", speedup)
            } else {
                fmt.printf("   Speedup: %.1fx vs VM ⚠️ (process overhead)\n", speedup)
            }
        }
    } else {
        fmt.printf("\n❌ AOT compilation failed: %s\n", aot_err)
    }
    
    // Summary
    fmt.println("\n╔════════════════════════════════════════════════════════════════════╗")
    fmt.println("║                         Summary                                    ║")
    fmt.println("╠════════════════════════════════════════════════════════════════════╣")
    fmt.printf("║ Input size: %d bytes (truncated from %d)\n", len(test_content), len(file1_content))
    fmt.printf("║ Grammar: JavaScript subset\n")
    fmt.println("╚════════════════════════════════════════════════════════════════════╝")
}

}  // when #config(BENCH, false)
