#!/bin/bash
# Compare Claude effort levels on a fixed question set. A real run reads the Claude key
# from Relay's keychain entry and spends API credit; --dry-run sends nothing.
set -euo pipefail
cd "$(dirname "$0")/.."
# Optional personal settings, such as your own bundle identifier. Never committed.
if [[ -f Scripts/local.env ]]; then set -a; source Scripts/local.env; set +a; fi
mkdir -p .build
inputs=()
for path in Sources/Relay/*.swift Sources/Shared/*.swift; do
    if [[ "$path" != 'Sources/Relay/Relay.swift' ]]; then inputs+=("$path"); fi
done
swiftc -swift-version 5 -target arm64-apple-macos26.0 -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$PWD/.build/modules}" "${inputs[@]}" Tests/CodingCases.swift Tests/EffortBench.swift -o .build/EffortBench
.build/EffortBench "$@"
