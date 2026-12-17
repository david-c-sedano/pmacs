package main

import "core:fmt"
import "core:os"
import "core:strings"
import "core:unicode"

// Rules that should get capture groups added
// These are the main structural rules that Tree-sitter would expose
RULES_TO_CAPTURE :: []string{
	"Program", "ScriptBody", "ModuleBody", "ModuleItem",
	"StatementList", "StatementListItem", "Statement",
	"Block", "VariableStatement", "VariableDeclarationList", "VariableDeclaration",
	"LexicalDeclaration", "BindingList", "LexicalBinding",
	"EmptyStatement", "ExpressionStatement", "IfStatement",
	"IterationStatement", "DoWhileStatement", "WhileStatement", "ForStatement",
	"ContinueStatement", "BreakStatement", "ReturnStatement",
	"WithStatement", "SwitchStatement", "CaseBlock", "CaseClause", "DefaultClause",
	"LabelledStatement", "ThrowStatement", "TryStatement", "Catch", "Finally",
	"DebuggerStatement",
	"Declaration", "HoistableDeclaration", "FunctionDeclaration",
	"GeneratorDeclaration", "AsyncFunctionDeclaration", "AsyncGeneratorDeclaration",
	"ClassDeclaration", "ClassTail", "ClassBody", "ClassElement",
	"MethodDefinition", "FieldDefinition",
	"ImportDeclaration", "ExportDeclaration",
	"Expression", "AssignmentExpression", "ConditionalExpression",
	"LogicalORExpression", "LogicalANDExpression",
	"BitwiseORExpression", "BitwiseXORExpression", "BitwiseANDExpression",
	"EqualityExpression", "RelationalExpression", "ShiftExpression",
	"AdditiveExpression", "MultiplicativeExpression", "ExponentiationExpression",
	"UnaryExpression", "PostfixExpression", "LeftHandSideExpression",
	"NewExpression", "MemberExpression", "CallExpression", "SuperCall", "ImportCall",
	"PrimaryExpression", "Arguments", "ArgumentList", "ArgumentItem",
	"ArrayLiteral", "ObjectLiteral", "PropertyList", "Property",
	"TemplateLiteral", "TemplateElement",
	"Identifier", "BindingIdentifier", "LabelIdentifier", "PrivateIdentifier",
	"Literal", "NullLiteral", "BooleanLiteral", "NumericLiteral", "StringLiteral",
	"RegularExpressionLiteral",
}

// Token rules that should be captured as leaf nodes
TOKEN_RULES :: []string{
	"FUNCTION", "CLASS", "VAR", "LET", "CONST", "IF", "ELSE", "WHILE", "DO", "FOR",
	"IN", "OF", "RETURN", "BREAK", "CONTINUE", "SWITCH", "CASE", "DEFAULT",
	"THROW", "TRY", "CATCH", "FINALLY", "WITH", "DEBUGGER", "IMPORT", "EXPORT",
	"AS", "FROM", "ASYNC", "AWAIT", "YIELD", "NEW", "THIS", "SUPER", "STATIC",
	"GET", "SET", "EXTENDS", "DELETE", "VOID", "TYPEOF", "INSTANCEOF",
	"LBRACE", "RBRACE", "LPAREN", "RPAREN", "LBRACKET", "RBRACKET",
	"SEMI", "COLON", "COMMA", "DOT", "DOTDOTDOT",
	"ASSIGN", "ARROW",
}

main :: proc() {
	if len(os.args) < 2 {
		fmt.println("Usage: add_captures <grammar.peg>")
		os.exit(1)
	}

	input_path := os.args[1]
	data, err := os.read_entire_file_from_path(input_path, context.allocator)
	if err != nil {
		fmt.eprintf("Error reading file: %v\n", err)
		os.exit(1)
	}

	input := string(data)
	lines := strings.split(input, "\n")

	output := strings.builder_make()

	for line in lines {
		trimmed := strings.trim_space(line)
		
		// Skip comments, empty lines, and continuation lines (starting with /)
		if len(trimmed) == 0 ||
		   strings.has_prefix(trimmed, "#") ||
		   strings.has_prefix(trimmed, "//") ||
		   (len(line) > 0 && line[0] == '/' && line[0] != '/') {
			strings.write_string(&output, line)
			strings.write_byte(&output, '\n')
			continue
		}

		// Check if this is a rule definition (contains <-)
		if !strings.contains(line, "<-") {
			strings.write_string(&output, line)
			strings.write_byte(&output, '\n')
			continue
		}

		// Parse the rule
		arrow_idx := strings.index(line, "<-")
		rule_name := strings.trim_space(line[:arrow_idx])
		rule_body := line[arrow_idx+2:]

		// Check if this rule should be captured
		should_capture := false
		for capture_rule in RULES_TO_CAPTURE {
			if rule_name == capture_rule {
				should_capture = true
				break
			}
		}

		if should_capture && !strings.contains(rule_body, "{") {
			// Add capture around the entire rule body
			new_line := fmt.tprintf("%s <- {%s}", rule_name, rule_body)
			strings.write_string(&output, new_line)
		} else {
			strings.write_string(&output, line)
		}
		strings.write_byte(&output, '\n')
	}

	output_path := fmt.tprintf("%s.captured.peg", strings.trim_suffix(input_path, ".peg"))
	err = os.write_entire_file(output_path, transmute([]u8)strings.to_string(output))
	if err != nil {
		fmt.eprintf("Error writing file: %v\n", err)
		os.exit(1)
	}

	fmt.printf("Generated: %s\n", output_path)
}
