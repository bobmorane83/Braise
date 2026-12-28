#!/bin/bash
# Compile Braise.app (Apple Silicon + Intel). Nécessite seulement les Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
APP=build/Braise.app
pids=()
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/Braise.iconset
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$arch-apple-macosx13.0" Sources/*.swift -o "build/Braise-$arch" & pids+=($!)
done
for p in "${pids[@]}"; do wait "$p"; done
lipo -create build/Braise-arm64 build/Braise-x86_64 -output "$APP/Contents/MacOS/Braise"
"$APP/Contents/MacOS/Braise" --iconset build/Braise.iconset
iconutil -c icns build/Braise.iconset -o "$APP/Contents/Resources/Braise.icns"
cp Info.plist "$APP/Contents/"
# Exigence fixée sur l'identifiant : sans elle, macOS oublie les autorisations à chaque compilation.
codesign --force --sign - -r='designated => identifier "local.braise.app"' "$APP"
rm -rf build/Braise-* build/Braise.iconset
echo "OK : $PWD/$APP"
