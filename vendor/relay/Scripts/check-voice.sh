#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
# macOS 26 has no timeout command, so run without a limit there.
limit() { if command -v timeout >/dev/null; then timeout "$@"; else shift; "$@"; fi; }
for test in VoiceTest Duplex; do
    swiftc -swift-version 5 -target arm64-apple-macos26.0 -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$PWD/.build/modules}" Sources/Relay/{Angle,AppID,Audio,Blend,MeetingAudio,Dialogue,Engine,Knowledge,Mandarin,Matching,Reading}.swift Sources/Shared/*.swift "Tests/$test.swift" -o ".build/$test"
    limit 60 ".build/$test" Resources/Practice.wav
done
