#!/bin/bash
# Compile Braise.app (Apple Silicon). Nécessite seulement les Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
APP=build/Braise.app
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/Braise.iconset
swiftc -O -swift-version 5 -target arm64-apple-macosx13.0 Sources/*.swift -o "$APP/Contents/MacOS/Braise"
"$APP/Contents/MacOS/Braise" --iconset build/Braise.iconset
iconutil -c icns build/Braise.iconset -o "$APP/Contents/Resources/Braise.icns"
cp Info.plist "$APP/Contents/"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
# Exigence fixée sur l'identifiant : sans elle, macOS oublie les autorisations à chaque compilation.
codesign --force --sign - -r='designated => identifier "local.braise.app"' "$APP"
rm -rf build/Braise.iconset
echo "OK : $PWD/$APP"
