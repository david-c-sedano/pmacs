# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.3.0] - 2025-04-15

### Added
- Tree-sitter compatible JSON output (`--treesitter` flag)
- Automatic node name mapping from Pegasus to Tree-sitter types
- Semantic field labels for complex expressions (function, arguments, object, property)
- Position encoding with line/column for every node
- Smart tree pruning: removes duplicate and wrapper nodes
- Tree-sitter compatibility test suite (`lib/test_treesitter_compat.odin`)
- CLI usage examples for different file types in `examples/cli_usage/`
- Comparison script `compare_with_treesitter.sh` for side-by-side output comparison

### Changed
- Optimized tree transformation with combined pruning passes
- Enhanced rule specificity scoring for better deduplication
- Single-pass children processing for improved performance

### Fixed
- Minor duplicate node removal in tree transformation
- Span boundary checking for string fragment creation

## [1.2.0] - 2025-04-15

### Added
- Modular CLI with responsive output and JS grammar support
- Responsive CLI output with dynamic width calculation
- Automatic version header centering in help output
- SemVer automatic version management with Conventional Commits
- Task commands: `task version`, `task version:bump`, `task release`

## [1.1.0] - 2024-04-15

### Added
- Modular CLI with responsive output boxes
- JavaScript (ES2025) grammar support with auto-detection
- PEG grammar auto-detection for .peg files
- JSON grammar support
- XML/HTML grammar support
- Direct file parsing: `pegasus <file>`
- Explicit parse command: `pegasus parse <file> [grammar.peg]`
- Beautiful boxed output for parse results
- Capture tree visualization with matched text
- Performance timing display

### Changed
- Refactored CLI into modular components (commands, output, types, utils)
- Unified parse result display with consistent formatting

## [1.0.0] - 2024-02-18

### Added
- Initial Pegasus CLI release
- Core PEG parsing engine with memoization
- VM-based pattern matching with optimizer
- GPU compute support (Metal on macOS)
- SIMD128 character scanning optimization
- AOT native code generation
- Incremental parsing for large files
- AST builder with capture names
- Comprehensive test suite
- Benchmark infrastructure

[Unreleased]: https://github.com/donosita/pegasus/compare/v1.2.0...HEAD
[1.2.0]: https://github.com/donosita/pegasus/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/donosita/pegasus/compare/v1.0.0-cli...v1.1.0
[1.0.0]: https://github.com/donosita/pegasus/releases/tag/v1.0.0-cli
