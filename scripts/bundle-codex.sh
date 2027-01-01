#!/bin/bash
set -euo pipefail

destination=${1:?}
if [[ "$(uname -m)" != arm64 || "${LURI_SKIP_CODEX:-0}" == 1 ]]; then exit 0; fi

# Keep in sync with CodexProcess.version. The published digest pins the entire release archive.
version=0.180.0
artifact=codex-app-server-aarch64-apple-darwin
digest=a3e24bf28f46ec8f3db82a2a3aa64d1325da4134091a47f7b1c09fe12be28e5e
cache="$PWD/.build/codex-app-server"
archive="$cache/$version-$artifact.tar.gz"
mkdir -p "$cache"
work=$(mktemp -d "$cache/stage.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

verify_archive() {
  printf '%s  %s\n' "$digest" "$1" | /usr/bin/shasum -a 256 -c -
}

if [[ ! -f "$archive" ]] || ! verify_archive "$archive"; then
  echo "Codex App Server $version を取得しています。" >&2
  /usr/bin/curl -fLsS --retry 2 --connect-timeout 15 --max-time 240 \
    -o "$work/download.tar.gz" "https://github.com/openai/codex/releases/download/rust-v$version/$artifact.tar.gz"
  verify_archive "$work/download.tar.gz"
  mv -f "$work/download.tar.gz" "$archive"
fi
/usr/bin/tar -xOzf "$archive" "$artifact" > "$work/codex-app-server"
chmod 755 "$work/codex-app-server"
/usr/bin/codesign --verify --strict "$work/codex-app-server"
mv "$work/codex-app-server" "$destination"
