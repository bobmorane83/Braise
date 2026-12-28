#!/bin/bash
# Compile Braise et crée build/Braise-<version>.dmg, à installer sur d'autres Mac.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
V=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
ditto build/Braise.app "$T/Braise.app"
ln -s /Applications "$T/Applications"
hdiutil create -quiet -ov -volname "Braise $V" -srcfolder "$T" -format UDZO "build/Braise-$V.dmg"
echo "OK : $PWD/build/Braise-$V.dmg"
