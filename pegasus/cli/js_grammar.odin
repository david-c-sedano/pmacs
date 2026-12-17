package main

import "core:os"
import "core:strings"

// JS_GRAMMAR contains the complete ES2025 JavaScript grammar
// Loaded at startup from grammars/javascript.peg
JS_GRAMMAR: string

// js_grammar_init loads the JavaScript grammar from file
// Call this at program startup
js_grammar_init :: proc() -> bool {
	// Try to load from file first
	data, err := os.read_entire_file_from_path("grammars/javascript.peg", context.allocator)
	if err == nil {
		JS_GRAMMAR = string(data)
		return true
	}
	
	// Fallback: use embedded grammar
	JS_GRAMMAR = JS_GRAMMAR_FALLBACK
	return true
}

// js_grammar_free cleans up the grammar string
js_grammar_free :: proc() {
	// Only delete if it was loaded from file
	// (embedded string doesn't need cleanup)
}

// JS_GRAMMAR_FALLBACK is a simplified but functional JavaScript grammar
// Used when the full grammar file is not available
JS_GRAMMAR_FALLBACK :: `Program <- SourceElements?
SourceElements <- SourceElement (S SourceElement)*
SourceElement <- FunctionDeclaration / Statement

FunctionDeclaration <- "function" S Identifier S "(" S ParameterList? S ")" S Block
FunctionExpression <- "function" S Identifier? S "(" S ParameterList? S ")" S Block
ParameterList <- Identifier (S "," S Identifier)*

Statement <- Block / VariableStatement / EmptyStatement / ExpressionStatement / 
             IfStatement / IterationStatement / ContinueStatement / BreakStatement /
             ReturnStatement / WithStatement / SwitchStatement / ThrowStatement /
             TryStatement / DebuggerStatement

Block <- "{" S StatementList? S "}"
StatementList <- Statement (S Statement)*

VariableStatement <- Var S VariableDeclarationList S eos
VariableDeclarationList <- VariableDeclaration (S "," S VariableDeclaration)*
VariableDeclaration <- Identifier (S "=" S AssignmentExpression)?

EmptyStatement <- ";"
ExpressionStatement <- Expression S eos

IfStatement <- "if" S "(" S Expression S ")" S Statement (S "else" S Statement)?

IterationStatement <- DoWhile / While / For
DoWhile <- "do" S Statement S "while" S "(" S Expression S ")" S eos
While <- "while" S "(" S Expression S ")" S Statement
For <- "for" S "(" S ForSpec S ")" S Statement
ForSpec <- Var S Identifier S "in" S Expression
         / Expression? S ";" S Expression? S ";" S Expression?

ContinueStatement <- "continue" S Identifier? S eos
BreakStatement <- "break" S Identifier? S eos
ReturnStatement <- "return" S Expression? S eos
WithStatement <- "with" S "(" S Expression S ")" S Statement
SwitchStatement <- "switch" S "(" S Expression S ")" S CaseBlock
CaseBlock <- "{" S CaseClause* S DefaultClause? S CaseClause* S "}"
CaseClause <- "case" S Expression S ":" S StatementList?
DefaultClause <- "default" S ":" S StatementList?
ThrowStatement <- "throw" S Expression S eos
TryStatement <- "try" S Block S Catch S Finally? / "try" S Block S Finally
Catch <- "catch" S "(" S Identifier S ")" S Block / "catch" S Block
Finally <- "finally" S Block
DebuggerStatement <- "debugger" S eos

Expression <- AssignmentExpression (S "," S AssignmentExpression)*
AssignmentExpression <- ConditionalExpression / LeftHandSideExpression S "=" S AssignmentExpression
ConditionalExpression <- LogicalORExpression (S "?" S AssignmentExpression S ":" S AssignmentExpression)?
LogicalORExpression <- LogicalANDExpression (S "||" S LogicalANDExpression)*
LogicalANDExpression <- BitwiseORExpression (S "&&" S BitwiseORExpression)*
BitwiseORExpression <- BitwiseXORExpression (S "|" S BitwiseXORExpression)*
BitwiseXORExpression <- BitwiseANDExpression (S "^" S BitwiseANDExpression)*
BitwiseANDExpression <- EqualityExpression (S "&" S EqualityExpression)*
EqualityExpression <- RelationalExpression (S ("===" / "!==" / "==" / "!=") S RelationalExpression)*
RelationalExpression <- ShiftExpression (S ("<=" / ">=" / "<" / ">" / "instanceof" / "in") S ShiftExpression)*
ShiftExpression <- AdditiveExpression (S ("<<" / ">>" / ">>>") S AdditiveExpression)*
AdditiveExpression <- MultiplicativeExpression (S ("+" / "-") S MultiplicativeExpression)*
MultiplicativeExpression <- UnaryExpression (S ("*" / "/" / "%") S UnaryExpression)*
UnaryExpression <- PostfixExpression / ("delete" / "void" / "typeof" / "++" / "--" / "+" / "-" / "~" / "!") S UnaryExpression
PostfixExpression <- LeftHandSideExpression S ("++" / "--")?
LeftHandSideExpression <- CallExpression / NewExpression
NewExpression <- MemberExpression / "new" S NewExpression
CallExpression <- MemberExpression S Arguments / CallExpression S Arguments / CallExpression S "[" S Expression S "]" / CallExpression S "." S Identifier
MemberExpression <- PrimaryExpression / MemberExpression S "[" S Expression S "]" / MemberExpression S "." S Identifier / "new" S MemberExpression S Arguments
Arguments <- "(" S ArgumentList? S ")"
ArgumentList <- AssignmentExpression (S "," S AssignmentExpression)*

PrimaryExpression <- "this" / Identifier / Literal / ArrayLiteral / ObjectLiteral / "(" S Expression S ")"

ArrayLiteral <- "[" S ElementList? S "]"
ElementList <- AssignmentExpression (S "," S AssignmentExpression?)*

ObjectLiteral <- "{" S PropertyList? S "}"
PropertyList <- Property (S "," S Property)*
Property <- PropertyName S ":" S AssignmentExpression / PropertyName S "(" S ")" S Block
PropertyName <- Identifier / StringLiteral / NumericLiteral

Literal <- NullLiteral / BooleanLiteral / NumericLiteral / StringLiteral / RegularExpressionLiteral
NullLiteral <- "null"
BooleanLiteral <- "true" / "false"
NumericLiteral <- DecimalLiteral / HexIntegerLiteral
DecimalLiteral <- DecimalDigits "\." DecimalDigits? ExponentPart? / "." DecimalDigits ExponentPart? / DecimalDigits ExponentPart?
HexIntegerLiteral <- "0x" HexDigits / "0X" HexDigits
StringLiteral <- "\"" DoubleStringCharacters? "\"" / "'" SingleStringCharacters? "'"
RegularExpressionLiteral <- "/" RegularExpressionBody "/" IdentifierPart*

DecimalDigits <- [0-9]+
HexDigits <- [0-9a-fA-F]+
ExponentPart <- [eE] [+-]? DecimalDigits
DoubleStringCharacters <- DoubleStringCharacter+
SingleStringCharacters <- SingleStringCharacter+
DoubleStringCharacter <- [^"\\] / "\\" EscapeSequence
SingleStringCharacter <- [^'\\] / "\\" EscapeSequence
EscapeSequence <- CharacterEscapeSequence / "0" / HexEscapeSequence / UnicodeEscapeSequence
CharacterEscapeSequence <- SingleEscapeCharacter / NonEscapeCharacter
SingleEscapeCharacter <- ["'\\bfnrtv]
NonEscapeCharacter <- [^\\\n\r]
HexEscapeSequence <- "x" HexDigit HexDigit
UnicodeEscapeSequence <- "u" HexDigit HexDigit HexDigit HexDigit
HexDigit <- [0-9a-fA-F]
RegularExpressionBody <- RegularExpressionFirstChar RegularExpressionChar*
RegularExpressionFirstChar <- [^\\\[/\n\r] / "\\" NonTerminator / RegularExpressionClass
RegularExpressionChar <- [^\\\[/\n\r] / "\\" NonTerminator / RegularExpressionClass
RegularExpressionClass <- "[" RegularExpressionClassChar* "]"
RegularExpressionClassChar <- [^\\\]/\n\r] / "\\" NonTerminator
NonTerminator <- [^\n\r]

Identifier <- IdentifierName
IdentifierName <- IdentifierStart IdentifierPart*
IdentifierStart <- [a-zA-Z$_] / "\\" UnicodeEscapeSequence
IdentifierPart <- IdentifierStart / [0-9]

Var <- "var"
S <- [ \t\n\r]*
eos <- [;\n] / &"}" / !.
`
