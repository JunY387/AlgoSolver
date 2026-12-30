#!/bin/bash
# Compiles the iPhone app without signing it or needing a simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -swift-version 5 -D DEBUG -typecheck -target arm64-apple-ios18.0-simulator -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" \
    -module-cache-path "$PWD/.build/modules-phone" Sources/Phone/*.swift Sources/Shared/*.swift
plutil -lint -s RelayPhone.xcodeproj/project.pbxproj Resources/Phone-Info.plist
echo "PASS iPhone app compiles"
