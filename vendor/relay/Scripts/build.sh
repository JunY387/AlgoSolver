#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Optional personal settings, such as your own bundle identifier. Never committed.
if [[ -f Scripts/local.env ]]; then set -a; source Scripts/local.env; set +a; fi
app="dist/Relay.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/Relay.iconset
cache="${SWIFT_MODULE_CACHE_PATH:-$PWD/.build/modules}"
swiftc -swift-version 5 -target arm64-apple-macos26.0 -module-cache-path "$cache" -O -whole-module-optimization Sources/Relay/*.swift Sources/Shared/*.swift -o .build/Relay
swiftc -module-cache-path "$cache" Scripts/Icon.swift -o .build/MakeIcon
.build/MakeIcon .build/Relay.iconset
iconutil -c icns .build/Relay.iconset -o "$app/Contents/Resources/Relay.icns"
cp .build/Relay "$app/Contents/MacOS/Relay.new"
mv -f "$app/Contents/MacOS/Relay.new" "$app/Contents/MacOS/Relay"
cp Resources/Info.plist "$app/Contents/"
if [[ -n "${RELAY_BUNDLE_ID:-}" ]]; then
    plutil -replace CFBundleIdentifier -string "$RELAY_BUNDLE_ID" "$app/Contents/Info.plist"
fi
cp Resources/Cards.json Resources/Practice.html Resources/Practice.wav "$app/Contents/Resources/"
mkdir -p "$app/Contents/Resources/PracticeClips"
cp Resources/PracticeClips/*.wav "$app/Contents/Resources/PracticeClips/"
codesign --force -s - --timestamp=none "$app"
codesign --verify --strict "$app"
printf 'Built %s/%s\n' "$PWD" "$app"
