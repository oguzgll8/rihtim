#!/usr/bin/env bash
# Sidepier — release build → $OUT/Sidepier.app (default build/, ad-hoc signed).
# OUT=build-B scripts/build.sh  → separate output dir (parallel work).
# ARCHS="arm64" scripts/build.sh → faster single-arch dev build.
# DEV=1 scripts/build.sh → with self-tests and debug hooks, in build-dev.noindex (never ship it).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# On this Mac's Command Line Tools the default SDK is newer than the compiler; pin a matching one if present.
PINNED_SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk"
if [[ -z "${SDKROOT:-}" && -d "$PINNED_SDK" ]]; then export SDKROOT="$PINNED_SDK"; fi

VERSION="1.3"
BUILD_NUMBER="13"
FLAGS=(-O)
DEFAULT_OUT="build.noindex"   # .noindex: Spotlight/Launchpad skip dev builds
if [[ "${DEV:-}" == 1 ]]; then FLAGS+=(-D DEV); DEFAULT_OUT="build-dev.noindex"; fi
OUT="$ROOT/${OUT:-$DEFAULT_OUT}"
ARCHS="${ARCHS:-arm64 x86_64}"
APP="$OUT/Sidepier.app"

mkdir -p "$OUT"
SOURCES=()
while IFS= read -r f; do SOURCES+=("$f"); done < <(find "$ROOT/Sources/Sidepier" -name '*.swift' | sort)
BINS=()
for arch in $ARCHS; do
    echo "▸ swiftc ($arch)"
    swiftc "${FLAGS[@]}" -swift-version 5 -module-name Sidepier -target "$arch-apple-macos14.0" \
        "${SOURCES[@]}" -o "$OUT/Sidepier-$arch"
    BINS+=("$OUT/Sidepier-$arch")
done
BIN="$OUT/Sidepier"
lipo -create "${BINS[@]}" -output "$BIN"
rm -f "${BINS[@]}"

echo "▸ Paket: $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Sidepier"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>com.rihtim.app</string> <!-- the app's old name; changing it would lose settings and permissions -->
    <key>CFBundleName</key>
    <string>Sidepier</string>
    <key>CFBundleDisplayName</key>
    <string>Sidepier</string>
    <key>CFBundleExecutable</key>
    <string>Sidepier</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>tr</string>
    <key>CFBundleLocalizations</key>
    <array><string>tr</string><string>en</string></array>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSDesktopFolderUsageDescription</key>
    <string>Sidepier, masaüstündeki klasörleri dock'ta göstermek için masaüstüne erişir. Dosyalar bu Mac'ten çıkmaz. / Sidepier opens the Desktop to show its folders in the dock. Files never leave this Mac.</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>Sidepier, dock'a eklediğin Belgeler klasörlerini göstermek için erişir. Dosyalar bu Mac'ten çıkmaz. / Sidepier opens the Documents folders you added to the dock. Files never leave this Mac.</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>Sidepier, dock'a eklediğin İndirilenler klasörünü göstermek için erişir. Dosyalar bu Mac'ten çıkmaz. / Sidepier opens the Downloads folder you added to the dock. Files never leave this Mac.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>Sidepier, Takvim eklentisinde sıradaki etkinliğini göstermek için takvimini okur. Hiçbir şey değiştirmez, bilgiler bu Mac'ten çıkmaz. / Sidepier reads your calendar to show your next event in the Calendar widget. It changes nothing, and nothing leaves this Mac.</string>
    <key>NSCalendarsUsageDescription</key>
    <string>Sidepier, Takvim eklentisinde sıradaki etkinliğini göstermek için takvimini okur. Hiçbir şey değiştirmez, bilgiler bu Mac'ten çıkmaz. / Sidepier reads your calendar to show your next event in the Calendar widget. It changes nothing, and nothing leaves this Mac.</string>
    <key>NSHumanReadableCopyright</key>
    <string>Sidepier · MIT</string>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# Now-playing helper (Vendor/mediaremote-adapter, BSD-3): a small framework that /usr/bin/perl loads
# to read MediaRemote. Bundled, never linked. Missing vendor dir → the music widget uses its fallback.
ADAPTER_SRC="$ROOT/Vendor/mediaremote-adapter"
if [[ -f "$ADAPTER_SRC/bin/mediaremote-adapter.pl" ]]; then
    echo "▸ mediaremote-adapter"
    FW="$APP/Contents/Frameworks/MediaRemoteAdapter.framework"
    mkdir -p "$FW/Versions/A/Resources"
    ARCH_FLAGS=()
    for arch in $ARCHS; do ARCH_FLAGS+=(-arch "$arch"); done
    ADAPTER_M=()
    while IFS= read -r f; do ADAPTER_M+=("$f"); done < <(find "$ADAPTER_SRC/src/adapter" "$ADAPTER_SRC/src/private" "$ADAPTER_SRC/src/utility" -name '*.m' | sort)
    clang -dynamiclib -fobjc-arc -fvisibility=default -O2 "${ARCH_FLAGS[@]}" -mmacosx-version-min=14.0 \
        -I"$ADAPTER_SRC/include" -I"$ADAPTER_SRC/src" "${ADAPTER_M[@]}" \
        -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
        -install_name @rpath/MediaRemoteAdapter.framework/MediaRemoteAdapter \
        -o "$FW/Versions/A/MediaRemoteAdapter"
    cat > "$FW/Versions/A/Resources/Info.plist" <<FWPLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>com.rihtim.app.MediaRemoteAdapter</string>
    <key>CFBundleName</key>
    <string>MediaRemoteAdapter</string>
    <key>CFBundleExecutable</key>
    <string>MediaRemoteAdapter</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleShortVersionString</key>
    <string>0.8.0</string>
    <key>CFBundleVersion</key>
    <string>0.8.0</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
</dict>
</plist>
FWPLIST
    ln -sfn A "$FW/Versions/Current"
    ln -sfn Versions/Current/MediaRemoteAdapter "$FW/MediaRemoteAdapter"
    ln -sfn Versions/Current/Resources "$FW/Resources"
    cp "$ADAPTER_SRC/bin/mediaremote-adapter.pl" "$APP/Contents/Resources/mediaremote-adapter.pl"
    cp "$ADAPTER_SRC/LICENSE" "$APP/Contents/Resources/mediaremote-adapter-LICENSE.txt"
    # Inner code first; the app signature below then seals it.
    codesign --force --options runtime -s - "$FW"
else
    echo "▸ mediaremote-adapter yok (Vendor/mediaremote-adapter), atlandı; müzik eklentisi yedek modda çalışır"
fi

echo "▸ Simge"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
if "$BIN" --render-icon > "$TMP/icon-1024.png" 2>/dev/null && [[ -s "$TMP/icon-1024.png" ]]; then
    ICONSET="$TMP/AppIcon.iconset"
    mkdir -p "$ICONSET"
    for size in 16 32 128 256 512; do
        double=$((size * 2))
        sips -z "$size" "$size" "$TMP/icon-1024.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
        sips -z "$double" "$double" "$TMP/icon-1024.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
else
    echo "  (simge henüz yok, atlandı)"
fi

# Ad-hoc on purpose: macOS then ties the permissions (Desktop, Calendar…) to exactly this build. With a
# fixed identity an older, unprotected copy or anything else signed with that key could use them too.
# The price: macOS asks again after an update.
# Hardened runtime: no other program can load code into the app or attach to it and use its permissions.
# The entitlement is what the Calendar widget needs under it.
ENT="$(mktemp)"
trap 'rm -rf "$TMP" "$ENT"' EXIT
cat > "$ENT" <<ENTITLEMENTS
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.personal-information.calendars</key><true/></dict></plist>
ENTITLEMENTS
echo "▸ İmza (ad-hoc, hardened runtime)"
codesign --force --options runtime --entitlements "$ENT" -s - "$APP"
codesign --verify --deep --strict "$APP"

echo "✓ Hazır: $APP"
