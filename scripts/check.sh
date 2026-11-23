#!/usr/bin/env bash
# Rıhtım — fast type-check of all sources (no binary). Use while developing.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PINNED_SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk"
if [[ -z "${SDKROOT:-}" && -d "$PINNED_SDK" ]]; then export SDKROOT="$PINNED_SDK"; fi
SOURCES=()
while IFS= read -r f; do SOURCES+=("$f"); done < <(find "$ROOT/Sources/Rihtim" -name '*.swift' | sort)
swiftc -typecheck -swift-version 5 -module-name Rihtim -target arm64-apple-macos14.0 "${SOURCES[@]}"
echo "✓ typecheck ok"
