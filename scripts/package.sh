#!/usr/bin/env bash
# Sidepier — fresh release build → dist/Sidepier-<version>.zip
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/build.noindex/Sidepier.app"
# Always a fresh release build: an old or DEV build must never be shipped.
DEV= OUT= ARCHS= "$ROOT/scripts/build.sh"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
mkdir -p "$ROOT/dist"
ZIP="$ROOT/dist/Sidepier-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --norsrc --noextattr --noacl --keepParent "$APP" "$ZIP"
echo "✓ Paket: $ZIP"
