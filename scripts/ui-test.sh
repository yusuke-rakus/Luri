#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/ui-tests
run=$(mktemp -d "$PWD/.build/ui-tests/run.XXXXXXXX")
echo "UIテストの結果: $run"
bash scripts/bundle.sh ui-test "$run"
identifier=$(plutil -extract CFBundleIdentifier raw "$run/LURI.app/Contents/Info.plist")
[[ "$identifier" == com.yusukematsumoto.luri.uitest.* ]]
collect_results() {
    local support="$HOME/Library/Application Support/$identifier"
    if [[ -d "$support" ]]; then mv "$support" "$run/Application Support"; fi
    if [[ -f "$run/Results.xcresult/Info.plist" ]]; then
        xcrun xcresulttool export attachments --path "$run/Results.xcresult" --output-path "$run/attachments"
    fi
    echo "UIテストの結果: $run"
}
trap collect_results EXIT
sips -s format jpeg Resources/LURIIcon.png --out "$run/sample.jpg" >/dev/null
sips -z 2048 2048 "$run/sample.jpg" --out "$run/zoom.jpg" >/dev/null
cp "$run/sample.jpg" "$run/assistant.jpg"
cp "$run/sample.jpg" "$run/assistant-connection.jpg"
cp "$run/sample.jpg" "$run/reference-chat.jpg"
mkdir "$run/History Photos"
cp "$run/zoom.jpg" "$run/History Photos/a.jpg"
cp "$run/zoom.jpg" "$run/History Photos/b.jpg"
export TEST_RUNNER_LURI_UI_DIR="$run"
export TEST_RUNNER_LURI_UI_LIVE_CODEX="${LURI_UI_LIVE_CODEX:-0}"
xcodebuild test -project UITests/LURIUITests.xcodeproj -scheme LURIUITests \
    -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath .build/ui-tests/DerivedData \
    -resultBundlePath "$run/Results.xcresult" -parallel-testing-enabled NO "$@"
