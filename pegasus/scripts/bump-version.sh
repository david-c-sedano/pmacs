#!/bin/bash
# SemVer automatic version bumper with Conventional Commits
# Usage: ./scripts/bump-version.sh [major|minor|patch|auto]

set -e

VERSION_FILE="cli/types.odin"
CHANGELOG="CHANGELOG.md"

# Get current version from source
get_current_version() {
    grep -o 'VERSION :: "[^"]*"' "$VERSION_FILE" | sed 's/VERSION :: "\(.*\)"/\1/'
}

# Parse version components
parse_version() {
    echo "$1" | sed -E 's/^([0-9]+)\.([0-9]+)\.([0-9]+).*/\1 \2 \3/'
}

# Bump version based on type
bump_version() {
    local version=$1
    local bump_type=$2
    
    read -r major minor patch <<< "$(parse_version "$version")"
    
    case "$bump_type" in
        major)
            echo "$((major + 1)).0.0"
            ;;
        minor)
            echo "$major.$((minor + 1)).0"
            ;;
        patch)
            echo "$major.$minor.$((patch + 1))"
            ;;
        *)
            echo "$version"
            ;;
    esac
}

# Analyze commits since last tag to determine bump type
analyze_commits() {
    local last_tag=${1:-"$(git describe --tags --abbrev=0 2>/dev/null || echo "")"}
    local range="${last_tag}..HEAD"
    
    if [ -z "$last_tag" ]; then
        range=""
    fi
    
    # Check for breaking changes
    if git log "$range" --oneline | grep -qE "^[a-f0-9]+\s*(\w+)(\(.+\))?!:|BREAKING CHANGE"; then
        echo "major"
        return
    fi
    
    # Check for features
    if git log "$range" --oneline | grep -qE "^[a-f0-9]+\s*feat(\(.+\))?:"; then
        echo "minor"
        return
    fi
    
    # Default to patch
    echo "patch"
}

# Update version in source file
update_version_file() {
    local new_version=$1
    sed -i.bak "s/VERSION :: \"[^\"]*\"/VERSION :: \"$new_version\"/" "$VERSION_FILE"
    rm -f "${VERSION_FILE}.bak"
    echo "✓ Updated $VERSION_FILE to v$new_version"
}

# Update CHANGELOG with new version entry
update_changelog() {
    local new_version=$1
    local date=$(date +%Y-%m-%d)
    
    # Add new version entry after ## [Unreleased]
    sed -i.bak "/## \[Unreleased\]/a\\
\\
## [$new_version] - $date" "$CHANGELOG"
    rm -f "${CHANGELOG}.bak"
    
    # Update comparison links at bottom
    # This is a simplified version - full implementation would parse and update links
    
    echo "✓ Updated $CHANGELOG with v$new_version"
}

# Generate changelog entry from commits
generate_changelog_entry() {
    local last_tag=${1:-"$(git describe --tags --abbrev=0 2>/dev/null || echo "")"}
    local range="${last_tag}..HEAD"
    
    if [ -z "$last_tag" ]; then
        echo "⚠ No previous tag found, showing all commits"
        range=""
    fi
    
    echo ""
    echo "### Added"
    git log "$range" --pretty=format:"- %s (%h)" --grep="^feat" | sed 's/feat: //' | sed 's/feat(\([^)]*\)): //' || true
    
    echo ""
    echo "### Fixed"
    git log "$range" --pretty=format:"- %s (%h)" --grep="^fix" | sed 's/fix: //' | sed 's/fix(\([^)]*\)): //' || true
    
    echo ""
    echo "### Changed"
    git log "$range" --pretty=format:"- %s (%h)" --grep="^refactor\|^perf" | sed 's/refactor: //' | sed 's/perf: //' || true
}

# Main
main() {
    local bump_type=${1:-"auto"}
    local current_version=$(get_current_version)
    
    echo "📦 Current version: v$current_version"
    
    if [ "$bump_type" = "auto" ]; then
        bump_type=$(analyze_commits)
        echo "🔍 Auto-detected bump type: $bump_type"
    fi
    
    local new_version=$(bump_version "$current_version" "$bump_type")
    echo "⬆️  Bumping to: v$new_version"
    
    # Show what would be in changelog
    echo ""
    echo "📝 Proposed changelog entry:"
    generate_changelog_entry
    
    echo ""
    read -p "Proceed with version bump? [y/N] " confirm
    
    if [[ $confirm =~ ^[Yy]$ ]]; then
        update_version_file "$new_version"
        update_changelog "$new_version"
        
        echo ""
        echo "✅ Version bumped to v$new_version"
        echo ""
        echo "Next steps:"
        echo "  1. Update CHANGELOG.md with details"
        echo "  2. git add -A && git commit -m \"chore(release): v$new_version\""
        echo "  3. git tag -a v$new_version -m \"Release v$new_version\""
        echo "  4. git push && git push --tags"
    else
        echo "❌ Aborted"
        exit 1
    fi
}

main "$@"
