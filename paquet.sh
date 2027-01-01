#!/bin/bash
# Compile Braise et crée build/Braise-<version>.dmg, à installer sur d'autres Mac.
# `./paquet.sh essai` : build/Braise-<version>-essai.dmg, sans toucher à celui de la version publiée.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
for A in arm64 x86_64; do lipo -archs build/Braise.app/Contents/MacOS/Braise | grep -qw $A || { echo "Il manque $A"; exit 1; }; done   # une image pour un seul processeur casserait les mises à jour de l'autre
V=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
OUT=build/Braise-$V${1:+-$1}.dmg
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
ditto build/Braise.app "$T/Braise.app"
ln -s /Applications "$T/Applications"
hdiutil create -quiet -ov -volname "Braise $V" -srcfolder "$T" -format UDZO "$OUT"
echo "OK : $PWD/$OUT"
