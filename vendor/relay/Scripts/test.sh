#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -swift-version 5 -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$PWD/.build/modules}" -target arm64-apple-macos26.0 Sources/Relay/{Angle,AppID,Archive,Audio,Blend,MeetingAudio,Dialogue,Engine,Knowledge,LocalModel,Mandarin,Matching,Reading}.swift Sources/Shared/*.swift Tests/{AngleCases,CoreTests,MandarinCases,MatchingCases}.swift -o .build/CoreTests
.build/CoreTests
python3 Tests/DeckTest.py
