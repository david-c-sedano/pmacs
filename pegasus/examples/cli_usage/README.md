# Pegasus CLI Usage Examples

This directory contains example files demonstrating various Pegasus CLI features.

## Quick Start

```bash
# Build the CLI
task build

# Basic usage examples
./bin/pegasus examples/cli_usage/hello.js
./bin/pegasus examples/cli_usage/sample.json --json
./bin/pegasus examples/cli_usage/math.peg
```

## File Types

| Example | Type | Command |
|---------|------|---------|
| `hello.js` | JavaScript | `./bin/pegasus hello.js` |
| `module.mjs` | ES Module | `./bin/pegasus module.mjs --treesitter` |
| `sample.json` | JSON | `./bin/pegasus sample.json --json` |
| `math.peg` | PEG Grammar | `./bin/pegasus math.peg` |
| `simple.html` | HTML | `./bin/pegasus simple.html` |
| `config.txt` | Plain text | `./bin/pegasus config.txt` |

## Output Formats

```bash
# Standard tree output
./bin/pegasus hello.js

# JSON output
./bin/pegasus hello.js --json

# Tree-sitter compatible format
./bin/pegasus hello.js --treesitter

# Combined: JSON + Tree-sitter
./bin/pegasus hello.js --json --treesitter

# Show only tree (no code snippets)
./bin/pegasus hello.js --tree

# Hide source code in output
./bin/pegasus hello.js --no-code
```

## Comparison with Tree-sitter

```bash
# Compare Pegasus output with tree-sitter
./compare_with_treesitter.sh examples/cli_usage/hello.js
```
