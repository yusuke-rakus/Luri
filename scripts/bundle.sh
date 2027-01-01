#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
action=$1
identifier=com.yusukematsumoto.luri
case "$action" in
  build|dev)
    mkdir -p .build
    parent="$PWD/.build"
    identifier="$identifier.dev"
    ;;
  ui-test)
    parent=${2:?}
    identifier="$identifier.uitest.$(uuidgen)"
    ;;
  install|start)
    parent="${LURI_APPLICATIONS_DIR:-/Applications}"
    [[ "$parent" == /* && -d "$parent" && -w "$parent" && ! -L "$parent" ]] ||
      { echo "既存の書き込み可能な配置先を絶対パスで指定してください。" >&2; exit 1; }
    ;;
  *) exit 2 ;;
esac
target="$parent/LURI.app"
if [[ "$action" == start ]]; then
  [[ -d "$target" && ! -L "$target" && "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")" == "$identifier" ]] ||
    { echo "インストール済みの LURI が見つかりません。" >&2; exit 1; }
  exec open "$target"
fi
swift build -c release --product LURI
bin=$(swift build -c release --show-bin-path)
swiftc LURI/Infrastructure/UpdatePolicy.swift scripts/main.swift -o .build/place-luri
token=$(.build/place-luri "$action" "$target" "" "$identifier" "")
stage=$(mktemp -d "$parent/.luri.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
app="$stage/LURI.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/LURI" "$app/Contents/MacOS/"
bash scripts/bundle-codex.sh "$app/Contents/MacOS/codex-app-server"
swiftc scripts/icon.swift -o .build/generate-icon
.build/generate-icon Resources/LURIIcon.png "$app/Contents/Resources/LURIIcon.icns"
cp LURI/App/Info.plist "$app/Contents/"
plutil -replace CFBundleIdentifier -string "$identifier" "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
if [[ "$action" == install ]]; then
  source scripts/sign.sh
else
  codesign --force --sign - --timestamp=none "$app"
  codesign --verify --strict "$app"
fi
.build/place-luri "$action" "$target" "$app" "$identifier" "$token"
printf '%s\n' "$target"
