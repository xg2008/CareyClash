#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
BIN="$(swift build --show-bin-path)"
TEMP="$(mktemp -d "$PWD/.build/test-defaults.XXXXXX")"
trap 'rm -rf "$TEMP"' EXIT
cp Tests/Defaults.swift "$TEMP/main.swift"
swiftc -I "$BIN/Modules" "$TEMP/main.swift" Sources/CareyClashApp/CoreClient.swift "$BIN"/CareyClashShared.build/*.swift.o -o "$TEMP/check"
mkdir -p "$TEMP/data"
for file in Core/*.mmdb Core/*.metadb; do
    if [ -f "$file" ]; then cp "$file" "$TEMP/data"; fi
done
CAREYCLASH_DATA_DIR="$TEMP/data" CAREYCLASH_CORE_DIR="$PWD/Core" "$TEMP/check"
