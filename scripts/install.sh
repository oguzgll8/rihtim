#!/usr/bin/env bash
# Rıhtım — build.noindex/Rihtim.app → ~/Applications and launch.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT/build.noindex/Rihtim.app"
DEST_DIR="$HOME/Applications"
DEST="$DEST_DIR/Rihtim.app"
if [[ ! -d "$SRC" || "${1:-}" == "--build" ]]; then "$ROOT/scripts/build.sh"; fi
if pgrep -x Rihtim >/dev/null 2>&1; then
    osascript -e 'tell application id "com.rihtim.app" to quit' >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x Rihtim >/dev/null 2>&1 || break; sleep 0.5; done
    pkill -x Rihtim 2>/dev/null || true
fi
mkdir -p "$DEST_DIR"
rm -rf "$DEST"
cp -R "$SRC" "$DEST"
echo "✓ Kuruldu: $DEST"
open "$DEST"
