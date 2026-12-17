package pegasus

// Incremental Parsing for Pegasus
// Re-parses only changed regions, reusing unchanged AST subtrees
// This is Tree-sitter's secret sauce for fast IDE performance

import "core:fmt"
import "core:strings"

// Edit represents a change to the source text
Edit :: struct {
    start_byte: int,     // Start of change
    old_end_byte: int,   // End of old text (before change)
    new_end_byte: int,   // End of new text (after change)
    
    start_line: int,     // Line where edit starts
    start_col: int,      // Column where edit starts
}

// IncrementalParser manages the incremental parsing state
IncrementalParser :: struct {
    // Previous parse state
    old_ast: ^ASTNode,
    old_source: string,
    
    // Current parse state
    new_source: string,
    new_ast: ^ASTNode,
    
    // Edit tracking
    edits: [dynamic]Edit,
    
    // Reuse statistics
    nodes_reused: int,
    nodes_created: int,
    bytes_reused: int,
    bytes_reparsed: int,
}

// Initialize incremental parser
incremental_init :: proc(parser: ^IncrementalParser) {
    parser.edits = make([dynamic]Edit)
}

// Clean up incremental parser
incremental_destroy :: proc(parser: ^IncrementalParser) {
    delete(parser.edits)
    // Note: old_ast and new_ast are managed separately
}

// Record an edit (called on every keystroke in an IDE)
incremental_edit :: proc(parser: ^IncrementalParser, edit: Edit) {
    append(&parser.edits, edit)
}

// Find the first affected node in the old AST
// This is where we need to start re-parsing
find_first_affected :: proc(parser: ^IncrementalParser) -> ^ASTNode {
    if parser.old_ast == nil || len(parser.edits) == 0 {
        return nil
    }
    
    // Get the earliest edit position
    earliest_edit := parser.edits[0]
    for edit in parser.edits {
        if edit.start_byte < earliest_edit.start_byte {
            earliest_edit = edit
        }
    }
    
    // Find the deepest node that contains the edit position
    return find_node_at_position(parser.old_ast, earliest_edit.start_byte)
}

// Find the deepest AST node at a given byte position
find_node_at_position :: proc(node: ^ASTNode, byte_pos: int) -> ^ASTNode {
    if node == nil {
        return nil
    }
    
    // Check if position is within this node
    if byte_pos < node.span.start_byte || byte_pos > node.span.end_byte {
        return nil
    }
    
    // Check children - find the deepest containing node
    deepest := node
    for child in node.children {
        if child.span.start_byte <= byte_pos && child.span.end_byte >= byte_pos {
            candidate := find_node_at_position(child, byte_pos)
            if candidate != nil && candidate != child {
                deepest = candidate
            }
        }
    }
    
    return deepest
}

// Check if a node can be reused (is unchanged and not affected by edits)
can_reuse_node :: proc(parser: ^IncrementalParser, node: ^ASTNode) -> bool {
    if node == nil {
        return false
    }
    
    // Check if any edit affects this node
    for edit in parser.edits {
        // Edit overlaps with node if:
        // - Edit start is within node, OR
        // - Edit end is within node, OR
        // - Edit completely contains node
        edit_affects_node := 
            (edit.start_byte >= node.span.start_byte && edit.start_byte <= node.span.end_byte) ||
            (edit.old_end_byte >= node.span.start_byte && edit.old_end_byte <= node.span.end_byte) ||
            (edit.start_byte <= node.span.start_byte && edit.old_end_byte >= node.span.end_byte)
        
        if edit_affects_node {
            return false
        }
    }
    
    // Also check if text content is identical
    if len(node.text) > 0 {
        old_text := parser.old_source[node.span.start_byte:node.span.end_byte]
        if len(parser.new_source) >= node.span.end_byte {
            new_text := parser.new_source[node.span.start_byte:node.span.end_byte]
            if old_text != new_text {
                return false
            }
        }
    }
    
    return true
}

// Reuse a node and all its children (they're all unchanged)
reuse_subtree :: proc(parser: ^IncrementalParser, old_node: ^ASTNode, 
                     new_parent: ^ASTNode, builder: ^ASTBuilder) -> ^ASTNode {
    if old_node == nil {
        return nil
    }
    
    // Create a shallow copy of the node (reuse it)
    new_node := new(ASTNode)
    new_node^ = old_node^  // Copy all fields
    
    // Update parent reference
    new_node.parent = new_parent
    
    // Clear children - we'll either reuse or recreate them
    new_node.children = make([dynamic]^ASTNode)
    
    // Update span for byte offset shifts
    byte_shift := 0
    for edit in parser.edits {
        if edit.start_byte <= old_node.span.start_byte {
            byte_shift += (edit.new_end_byte - edit.old_end_byte)
        }
    }
    new_node.span.start_byte += byte_shift
    new_node.span.end_byte += byte_shift
    
    // Recursively reuse children
    for child in old_node.children {
        if can_reuse_node(parser, child) {
            new_child := reuse_subtree(parser, child, new_node, builder)
            append(&new_node.children, new_child)
        }
        // If child can't be reused, we'll re-parse it later
    }
    
    parser.nodes_reused += 1
    parser.bytes_reused += (old_node.span.end_byte - old_node.span.start_byte)
    
    return new_node
}

// Incremental parse - the main entry point
incremental_parse :: proc(parser: ^IncrementalParser, 
                       grammar: Pattern,
                       jit_parser: ^DynLibParser) -> ^ASTNode {
    // Reset stats
    parser.nodes_reused = 0
    parser.nodes_created = 0
    parser.bytes_reused = 0
    parser.bytes_reparsed = 0
    
    // If no previous parse or no edits, do full parse
    if parser.old_ast == nil || len(parser.edits) == 0 {
        return full_parse(parser, grammar, jit_parser)
    }
    
    // Find where we need to start re-parsing
    affected_node := find_first_affected(parser)
    if affected_node == nil {
        // No affected node found - reuse entire tree
        return parser.old_ast
    }
    
    // Calculate what we can reuse before the affected node
    // and what we need to re-parse
    
    // Build new AST incrementally
    builder: ASTBuilder
    ast_builder_init(&builder, parser.new_source)
    defer ast_builder_destroy(&builder)
    
    // Create root
    new_root := ast_node_create(&builder, .Program, 0, len(parser.new_source))
    
    // Reuse nodes before affected region
    reuse_nodes_before(parser, parser.old_ast, affected_node.span.start_byte, 
                       new_root, &builder)
    
    // Re-parse affected region
    reparse_affected_region(parser, affected_node, new_root, &builder, jit_parser)
    
    // Reuse nodes after affected region
    reuse_nodes_after(parser, parser.old_ast, affected_node.span.end_byte,
                      new_root, &builder)
    
    // Update state for next incremental parse
    parser.old_ast = new_root
    parser.old_source = parser.new_source
    clear(&parser.edits)
    
    return new_root
}

// Full parse (non-incremental fallback)
full_parse :: proc(parser: ^IncrementalParser, 
                   grammar: Pattern,
                   jit_parser: ^DynLibParser) -> ^ASTNode {
    builder: ASTBuilder
    ast_builder_init(&builder, parser.new_source)
    
    // Parse with JIT and build AST
    result := dynlib_jit_parse(jit_parser, parser.new_source)
    
    if !result.ok {
        ast_builder_destroy(&builder)
        return nil
    }
    
    // Create root node representing the parsed region
    root := ast_node_create(&builder, .Program, 0, result.pos)
    
    // TODO: Build full AST by capturing more detailed structure
    // For now, create a simple token-level AST
    build_token_ast(&builder, root, parser.new_source)
    
    parser.old_ast = root
    parser.old_source = parser.new_source
    parser.nodes_created += len(builder.nodes)
    parser.bytes_reparsed += len(parser.new_source)
    
    return root
}

// Build a simple token-level AST
build_token_ast :: proc(builder: ^ASTBuilder, parent: ^ASTNode, source: string) {
    // Simple tokenization for demonstration
    // In production, this would be grammar-driven
    i := 0
    for i < len(source) {
        c := source[i]
        
        // Skip whitespace
        if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
            i += 1
            continue
        }
        
        start := i
        
        // Identifier
        if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' {
            for i < len(source) {
                c2 := source[i]
                if (c2 >= 'a' && c2 <= 'z') || (c2 >= 'A' && c2 <= 'Z') || 
                   (c2 >= '0' && c2 <= '9') || c2 == '_' {
                    i += 1
                } else {
                    break
                }
            }
            node := ast_node_create(builder, .Identifier, start, i)
            node.string_value = source[start:i]
            ast_node_add_child(parent, node)
            continue
        }
        
        // Number
        if c >= '0' && c <= '9' {
            for i < len(source) && ((source[i] >= '0' && source[i] <= '9') || source[i] == '.') {
                i += 1
            }
            node := ast_node_create(builder, .NumberLiteral, start, i)
            // TODO: Parse actual number value
            ast_node_add_child(parent, node)
            continue
        }
        
        // String
        if c == '"' || c == '\'' {
            quote := c
            i += 1
            for i < len(source) && source[i] != quote {
                i += 1
            }
            if i < len(source) {
                i += 1  // Include closing quote
            }
            node := ast_node_create(builder, .StringLiteral, start, i)
            node.string_value = source[start+1:i-1]  // Without quotes
            ast_node_add_child(parent, node)
            continue
        }
        
        // Symbol (single char)
        i += 1
        node := ast_node_create(builder, .Pattern, start, i)
        ast_node_add_child(parent, node)
    }
}

// Reuse nodes before the affected region
reuse_nodes_before :: proc(parser: ^IncrementalParser, old_root: ^ASTNode,
                           affected_start: int, new_root: ^ASTNode,
                           builder: ^ASTBuilder) {
    for child in old_root.children {
        if child.span.end_byte < affected_start && can_reuse_node(parser, child) {
            new_child := reuse_subtree(parser, child, new_root, builder)
            ast_node_add_child(new_root, new_child)
        }
    }
}

// Re-parse the affected region
reparse_affected_region :: proc(parser: ^IncrementalParser, affected: ^ASTNode,
                                new_root: ^ASTNode, builder: ^ASTBuilder,
                                jit_parser: ^DynLibParser) {
    // For now, just parse the entire affected region
    // In production, this would use grammar-specific incremental parsing
    
    start := affected.span.start_byte
    end := affected.span.end_byte
    
    // Adjust for byte shifts from edits
    for edit in parser.edits {
        if edit.start_byte <= start {
            shift := edit.new_end_byte - edit.old_end_byte
            start += shift
            end += shift
        }
    }
    
    // Clamp to valid range
    if start < 0 { start = 0 }
    if end > len(parser.new_source) { end = len(parser.new_source) }
    
    // Parse this region
    region := parser.new_source[start:end]
    result := dynlib_jit_parse(jit_parser, region)
    
    if result.ok {
        // Create a placeholder node for the reparsed region
        reparsed := ast_node_create(builder, .Pattern, start, start + result.pos)
        ast_node_add_child(new_root, reparsed)
        
        parser.bytes_reparsed += len(region)
    }
}

// Reuse nodes after the affected region
reuse_nodes_after :: proc(parser: ^IncrementalParser, old_root: ^ASTNode,
                          affected_end: int, new_root: ^ASTNode,
                          builder: ^ASTBuilder) {
    for child in old_root.children {
        if child.span.start_byte > affected_end && can_reuse_node(parser, child) {
            new_child := reuse_subtree(parser, child, new_root, builder)
            ast_node_add_child(new_root, new_child)
        }
    }
}

// Print incremental parsing statistics
incremental_print_stats :: proc(parser: ^IncrementalParser) {
    total_nodes := parser.nodes_reused + parser.nodes_created
    total_bytes := parser.bytes_reused + parser.bytes_reparsed
    
    fmt.println("\n📊 Incremental Parse Statistics:")
    fmt.printf("   Nodes reused: %d / %d (%.1f%%)\n",
               parser.nodes_reused, total_nodes,
               100.0 * f64(parser.nodes_reused) / f64(total_nodes) if total_nodes > 0 else 0)
    fmt.printf("   Nodes created: %d\n", parser.nodes_created)
    fmt.printf("   Bytes reused: %d / %d (%.1f%%)\n",
               parser.bytes_reused, total_bytes,
               100.0 * f64(parser.bytes_reused) / f64(total_bytes) if total_bytes > 0 else 0)
    fmt.printf("   Bytes reparsed: %d\n", parser.bytes_reparsed)
    
    if parser.bytes_reused > 0 {
        speedup := f64(total_bytes) / f64(parser.bytes_reparsed) if parser.bytes_reparsed > 0 else f64(total_bytes)
        fmt.printf("   Speedup: %.1fx vs full re-parse\n", speedup)
    }
}
