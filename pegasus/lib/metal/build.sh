#!/bin/bash
# Build script for Metal C bridge
# Compiles bridge.c into libmetal_bridge.dylib

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

echo "Building Metal C Bridge..."

# Compile the bridge (Objective-C .m file)
echo "Compiling bridge.m..."
clang -c bridge.m -o bridge.o \
    -fobjc-arc \
    -arch arm64 \
    -O2

# Create dynamic library
echo "Creating libmetal_bridge.dylib..."
clang -shared -o libmetal_bridge.dylib bridge.o \
    -framework Metal \
    -framework Foundation \
    -fobjc-arc \
    -arch arm64

# Clean up
rm bridge.o

echo "✅ Build complete: libmetal_bridge.dylib"
echo ""
echo "Install location options:"
echo "  1. Current directory (lib/metal/) - for testing"
echo "  2. /usr/local/lib/ - system-wide install"
echo "  3. ~/lib/ - user-local install"
echo ""
echo "To use: Update DYLD_LIBRARY_PATH or install to system location"
