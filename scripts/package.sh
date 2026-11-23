#!/usr/bin/env bash
# Rıhtım — build/Rihtim.app → dist/Rihtim-<version>.zip
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/build/Rihtim.app"
[[ -d "$APP" && "${1:-}" != "--build" ]] || "$ROOT/scripts/build.sh"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
mkdir -p "$ROOT/dist"
ZIP="$ROOT/dist/Rihtim-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
echo "✓ Paket: $ZIP"
