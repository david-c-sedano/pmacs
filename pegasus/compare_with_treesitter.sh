#!/bin/bash
# Compara output de Tree-sitter vs Pegasus lado a lado
# Uso: ./compare_with_treesitter.sh <archivo.js>

FILE="${1:-/tmp/test_compare.js}"

echo "=========================================="
echo "  Tree-sitter vs Pegasus"
echo "=========================================="
echo ""

# Tree-sitter (si está disponible)
echo "🌳 TREE-SITTER:"
echo "-----------------"
if command -v tree-sitter &> /dev/null; then
    tree-sitter parse "$FILE" 2>/dev/null || echo "(tree-sitter no disponible)"
else
    echo "(instala: npm install -g tree-sitter-cli)"
fi

echo ""
echo "🦄 PEGASUS (--treesitter):"
echo "--------------------------"
./bin/pegasus "$FILE" --json --treesitter 2>/dev/null | python3 -c '
import json, sys
data = json.load(sys.stdin)

def print_tree(node, indent=0):
    prefix = "  " * indent
    rule = node.get("rule", "unknown")
    field = node.get("field", "")
    start = node.get("start", [0, 0])
    end = node.get("end", [0, 0])
    field_str = f"{field}: " if field else ""
    print(f"{prefix}{field_str}{rule} [{start[0]},{start[1]}] - [{end[0]},{end[1]}]")
    for child in node.get("children", []):
        print_tree(child, indent + 1)

print_tree(data)
'

echo ""
echo "=========================================="
