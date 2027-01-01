#!/bin/bash
# Compile Braise.app, pour Apple Silicon et Intel à la fois. Nécessite seulement les Command Line Tools.
# `./build.sh --test` : version avec l'autotest, dans build/test/ (voir test.sh).
set -euo pipefail
cd "$(dirname "$0")"
APP=build/Braise.app; EXTRA=()
if [ "${1:-}" = --test ]; then APP=build/test/Braise.app; EXTRA=(-D AUTOTEST Tests/*.swift); fi
ICONS=$(mktemp -d)/Braise.iconset
trap 'rm -rf "$(dirname "$ICONS")"' EXIT
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$ICONS"
# Les deux processeurs en même temps, puis réunis dans un seul fichier.
PARTS=$(dirname "$ICONS"); JOBS=()
for A in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $A-apple-macosx13.0 Sources/*.swift ${EXTRA[@]+"${EXTRA[@]}"} -o "$PARTS/$A" & JOBS+=($!)
done
for J in "${JOBS[@]}"; do wait "$J"; done
lipo -create "$PARTS/arm64" "$PARTS/x86_64" -output "$APP/Contents/MacOS/Braise"
"$APP/Contents/MacOS/Braise" --iconset "$ICONS"
iconutil -c icns "$ICONS" -o "$APP/Contents/Resources/Braise.icns"
cp Info.plist "$APP/Contents/"
# Numéro de build : il augmente à chaque commit.
/usr/libexec/PlistBuddy -c "Set CFBundleVersion $(git rev-list --count HEAD 2>/dev/null || echo 1)" "$APP/Contents/Info.plist"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
# Exigence fixée sur l'identifiant : sans elle, macOS oublie les autorisations à chaque compilation.
codesign --force --sign - -r='designated => identifier "local.braise.app"' "$APP"
echo "OK : $PWD/$APP"
