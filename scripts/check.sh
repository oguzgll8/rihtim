#!/usr/bin/env bash
# Sidepier — fast type-check of all sources, release and DEV side by side (no binary).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PINNED_SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk"
if [[ -z "${SDKROOT:-}" && -d "$PINNED_SDK" ]]; then export SDKROOT="$PINNED_SDK"; fi
SOURCES=()
while IFS= read -r f; do SOURCES+=("$f"); done < <(find "$ROOT/Sources/Sidepier" -name '*.swift' | sort)
check() { swiftc -typecheck -swift-version 5 -module-name Sidepier -target arm64-apple-macos14.0 "$@" "${SOURCES[@]}"; }
check & RELEASE=$!
check -D DEV & DEVELOPER=$!
FAILED=0
wait $RELEASE || { echo "✗ release"; FAILED=1; }
wait $DEVELOPER || { echo "✗ DEV"; FAILED=1; }
[[ $FAILED == 0 ]] || exit 1
echo "✓ typecheck ok"
