package pegasus

// AST Construction for Pegasus
// Builds a complete Abstract Syntax Tree during parsing
// This enables: syntax highlighting, error reporting, refactoring, incremental parsing

import "core:fmt"
import "core:strings"

// ASTNodeType identifies the kind of AST node
ASTNodeType :: enum {
    // Program structure
    Program,
    Statement,
    Expression,
    
    // Declarations
    FunctionDecl,
    VariableDecl,
    ClassDecl,
    
    // Statements  
    Block,
    IfStmt,
    WhileStmt,
    ForStmt,
    ReturnStmt,
    ExpressionStmt,
    EmptyStmt,
    
    // Expressions
    BinaryExpr,
    UnaryExpr,
    CallExpr,
    MemberExpr,
    AssignmentExpr,
    ConditionalExpr,
    
    // Literals and identifiers
    Identifier,
    NumberLiteral,
    StringLiteral,
    BooleanLiteral,
    NullLiteral,
    UndefinedLiteral,
    ObjectLiteral,
    ArrayLiteral,
    Property,
    
    // Patterns (for PEG-specific)
    Pattern,
    GrammarRule,
    Sequence,
    Alternative,
    Star,
    Plus,
    Optional,
    And,
    Not,
}

// Source location for error reporting and IDE features
SourceSpan :: struct {
    start_line: int,
    start_col: int,
    end_line: int,
    end_col: int,
    start_byte: int,
    end_byte: int,
}

// ASTNode represents a node in the abstract syntax tree
ASTNode :: struct {
    type: ASTNodeType,
    span: SourceSpan,
    text: string,           // Raw text from source
    
    // Node-specific data
    string_value: string,   // For identifiers and string literals
    number_value: f64,      // For number literals  
    bool_value: bool,       // For boolean literals
    op: string,             // For binary/unary expressions: "+", "-", "=", etc.
    
    // Tree structure
    parent: ^ASTNode,
    children: [dynamic]^ASTNode,
    
    // For incremental parsing
    id: int,                // Unique node ID
    changed: bool,          // Marked during incremental re-parse
    reusable: bool,         // Can be reused from previous parse
}

// ASTBuilder constructs the AST during parsing
ASTBuilder :: struct {
    nodes: [dynamic]^ASTNode,
    root: ^ASTNode,
    next_id: int,
    source: string,
    line_starts: [dynamic]int,  // Byte offsets of line starts for line/col calculation
}

// Initialize AST builder
ast_builder_init :: proc(builder: ^ASTBuilder, source: string) {
    builder.source = source
    builder.next_id = 1
    
    // Pre-compute line starts for fast line/col lookup
    append(&builder.line_starts, 0)  // Line 1 starts at byte 0
    for i := 0; i < len(source); i += 1 {
        if source[i] == '\n' {
            append(&builder.line_starts, i + 1)
        }
    }
}

// Clean up AST builder
ast_builder_destroy :: proc(builder: ^ASTBuilder) {
    for node in builder.nodes {
        ast_node_destroy(node)
    }
    delete(builder.nodes)
    delete(builder.line_starts)
}

// Create a new AST node
ast_node_create :: proc(builder: ^ASTBuilder, type: ASTNodeType, start_byte, end_byte: int) -> ^ASTNode {
    node := new(ASTNode)
    node.type = type
    node.id = builder.next_id
    builder.next_id += 1
    
    // Calculate source span
    node.span = calculate_span(builder, start_byte, end_byte)
    
    // Extract raw text
    if start_byte >= 0 && end_byte <= len(builder.source) && start_byte < end_byte {
        node.text = builder.source[start_byte:end_byte]
    }
    
    append(&builder.nodes, node)
    return node
}

// Destroy AST node and its children
ast_node_destroy :: proc(node: ^ASTNode) {
    if node == nil {
        return
    }
    for child in node.children {
        ast_node_destroy(child)
    }
    delete(node.children)
    free(node)
}

// Calculate line/column from byte offset
calculate_span :: proc(builder: ^ASTBuilder, start_byte, end_byte: int) -> SourceSpan {
    span: SourceSpan
    span.start_byte = start_byte
    span.end_byte = end_byte
    
    // Find line number for start
    for i := 0; i < len(builder.line_starts); i += 1 {
        if builder.line_starts[i] > start_byte {
            span.start_line = i  // Line is 1-indexed
            span.start_col = start_byte - builder.line_starts[i-1] + 1
            break
        }
    }
    if span.start_line == 0 {
        span.start_line = len(builder.line_starts)
        span.start_col = start_byte - builder.line_starts[len(builder.line_starts)-1] + 1
    }
    
    // Find line number for end
    for i := 0; i < len(builder.line_starts); i += 1 {
        if builder.line_starts[i] > end_byte {
            span.end_line = i
            span.end_col = end_byte - builder.line_starts[i-1] + 1
            break
        }
    }
    if span.end_line == 0 {
        span.end_line = len(builder.line_starts)
        span.end_col = end_byte - builder.line_starts[len(builder.line_starts)-1] + 1
    }
    
    return span
}

// Add child to parent
ast_node_add_child :: proc(parent, child: ^ASTNode) {
    if parent == nil || child == nil {
        return
    }
    child.parent = parent
    append(&parent.children, child)
}

// Print AST for debugging
ast_print :: proc(node: ^ASTNode, indent: int = 0) {
    if node == nil {
        return
    }
    
    prefix := strings.repeat("  ", indent)
    defer delete(prefix)
    
    fmt.printf("%s%s [%d:%d-%d:%d]",
        prefix,
        node.type,
        node.span.start_line,
        node.span.start_col,
        node.span.end_line,
        node.span.end_col)
    
    if len(node.text) > 0 && len(node.text) < 40 {
        fmt.printf(" \"%s\"", node.text)
    }
    fmt.println()
    
    for child in node.children {
        ast_print(child, indent + 1)
    }
}

// Convert AST to JSON for export
ast_to_json :: proc(node: ^ASTNode, builder: ^strings.Builder) {
    if node == nil {
        strings.write_string(builder, "null")
        return
    }
    
    fmt.sbprintf(builder, "{\n")
    fmt.sbprintf(builder, "  \"type\": \"%s\",\n", node.type)
    fmt.sbprintf(builder, "  \"span\": {\n")
    fmt.sbprintf(builder, "    \"start\": {\"line\": %d, \"column\": %d, \"byte\": %d},\n",
        node.span.start_line, node.span.start_col, node.span.start_byte)
    fmt.sbprintf(builder, "    \"end\": {\"line\": %d, \"column\": %d, \"byte\": %d}\n",
        node.span.end_line, node.span.end_col, node.span.end_byte)
    fmt.sbprintf(builder, "  },\n")
    
    if len(node.text) > 0 {
        escaped, _ := strings.replace_all(node.text, "\\", "\\\\")
        escaped, _ = strings.replace_all(escaped, "\"", "\\\"")
        escaped, _ = strings.replace_all(escaped, "\n", "\\n")
        fmt.sbprintf(builder, "  \"text\": \"%s\",\n", escaped)
        delete(escaped)
    }
    
    if len(node.children) > 0 {
        fmt.sbprintf(builder, "  \"children\": [\n")
        for child, i in node.children {
            ast_to_json(child, builder)
            if i < len(node.children) - 1 {
                fmt.sbprintf(builder, ",")
            }
            fmt.sbprintf(builder, "\n")
        }
        fmt.sbprintf(builder, "  ]\n")
    } else {
        // Remove trailing comma
        str := strings.to_string(builder^)
        if len(str) > 2 && str[len(str)-2] == ',' {
            // Truncate string by 2 chars
            new_str := str[:len(str)-2]
            strings.builder_reset(builder)
            fmt.sbprintf(builder, "%s\n", new_str)
        }
    }
    
    fmt.sbprintf(builder, "}")
}
