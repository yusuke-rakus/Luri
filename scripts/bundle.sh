#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
action=$1
identifier=com.yusukematsumoto.lume
case "$action" in
  build)
    mkdir -p .build
    parent="$PWD/.build"
    identifier="$identifier.dev"
    ;;
  install|start)
    parent="${LUME_APPLICATIONS_DIR:-/Applications}"
    [[ "$parent" == /* && -d "$parent" && -w "$parent" && ! -L "$parent" ]] ||
      { echo "既存の書き込み可能な配置先を絶対パスで指定してください。" >&2; exit 1; }
    ;;
  *) exit 2 ;;
esac
target="$parent/Lume.app"
if [[ "$action" == start ]]; then
  [[ -d "$target" && ! -L "$target" && "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")" == "$identifier" ]] ||
    { echo "インストール済みの Lume が見つかりません。" >&2; exit 1; }
  exec open "$target"
fi
swift build -c release --product Lume
bin=$(swift build -c release --show-bin-path)
swiftc Lume/Infrastructure/UpdatePolicy.swift scripts/main.swift -o .build/place-lume
token=$(.build/place-lume "$action" "$target" "" "$identifier" "")
stage=$(mktemp -d "$parent/.lume.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
app="$stage/Lume.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Lume" "$app/Contents/MacOS/"
swiftc scripts/icon.swift -o .build/generate-icon
.build/generate-icon Resources/LumeIcon.png "$app/Contents/Resources/LumeIcon.icns"
cp Lume/App/Info.plist "$app/Contents/"
plutil -replace CFBundleIdentifier -string "$identifier" "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
if [[ "$action" == install ]]; then
  source scripts/sign.sh
else
  codesign --force --sign - --timestamp=none "$app"
  codesign --verify --strict "$app"
fi
.build/place-lume "$action" "$target" "$app" "$identifier" "$token"
printf '%s\n' "$target"
