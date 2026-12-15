#!/bin/sh
set -eu
cd "$(dirname "$0")"
app="$PWD/build/QuotaPace.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/*.png Resources/*.icns Resources/owner.py Logos/LICENSE.txt "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/QuotaPace-LICENSE.txt"
plutil -lint "$app/Contents/Info.plist"
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macos13.0" -O -whole-module-optimization -file-prefix-map "$PWD"=. -module-name QuotaPace Sources/*.swift -o "$app/Contents/MacOS/QuotaPace"
codesign --force --sign - --identifier fun.ssoo.MagpieQuota "$app"
codesign --verify --strict "$app"
printf '%s\n' "$app"
