#!/bin/bash
# Compiles the test app once. Without an argument it runs the windows, the providers, the answers and the talks side by side.
set -uo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
inputs=()
for path in Sources/Relay/*.swift Sources/Shared/*.swift Sources/Phone/Phone{Feed,Views}.swift; do
    if [[ "$path" != 'Sources/Relay/Relay.swift' ]]; then inputs+=("$path"); fi
done
swiftc -swift-version 5 -target arm64-apple-macos26.0 -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$PWD/.build/modules}" "${inputs[@]}" Tests/CodingCases.swift Tests/Integration.swift Tests/MockResponses.swift Tests/{ClaudeTests,MandarinTest,PhoneTest}.swift -o .build/TestUI || exit 1
# macOS 26 has no timeout command, so run without a limit there.
limit() { if command -v timeout >/dev/null; then timeout "$@"; else shift; "$@"; fi; }
if [[ $# -gt 0 ]]; then limit 240 .build/TestUI "$@"; exit; fi
# Settings are kept per program name, so the long parts must not share one.
cp .build/TestUI .build/TestProviders
cp .build/TestUI .build/TestAnswers
cp .build/TestUI .build/TestTalks
export NSUnbufferedIO=YES
limit 240 .build/TestUI > .build/check-windows.txt 2>&1 & windows=$!
limit 240 .build/TestProviders --providers-only > .build/check-providers.txt 2>&1 & providers=$!
limit 240 .build/TestAnswers --answers-only > .build/check-answers.txt 2>&1 & answers=$!
limit 240 .build/TestTalks --talks-only > .build/check-talks.txt 2>&1 & talks=$!
failed=0
wait $windows || failed=1
wait $providers || failed=1
wait $answers || failed=1
wait $talks || failed=1
limit 20 .build/TestUI --question-only > .build/check-question.txt 2>&1 || failed=1
grep -h "PASS\|failed\|Fatal" .build/check-{windows,providers,answers,talks,question}.txt
[[ $failed -eq 0 ]] && echo "PASS all interface checks" || { echo "FAILED, see .build/check-*.txt"; exit 1; }
