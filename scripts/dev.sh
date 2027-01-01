#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

trap 'exit 130' INT
trap 'exit 143' TERM

snapshot() {
  local path paths=()
  for path in LURI Resources Package.swift scripts/{bundle.sh,bundle-codex.sh,main.swift,icon.swift}; do
    if [[ -e "$path" ]]; then paths+=("$path"); fi
  done
  if ((${#paths[@]})); then
    # Include inode and subsecond timestamps for atomic saves and rapid edits.
    find -s "${paths[@]}" -name '.*' -prune -o -type f \
      -exec stat -f '%N %i %.9Fm %.9Fc %z' {} +
  fi
}

open_options=-n
rebuild() {
  echo "開発版をビルドしています。"
  if bash scripts/bundle.sh dev && open "$open_options" "$PWD/.build/LURI.app"; then
    echo "開発版を起動しました。"
    open_options=-gn
  else
    echo "ビルドまたは起動に失敗しました。次のファイル変更を待ちます。" >&2
  fi
}

previous=$(snapshot)
echo "開発ファイルを監視します。終了は Ctrl+C。"
rebuild
while sleep 0.5; do
  current=$(snapshot 2>/dev/null) || continue
  [[ "$current" != "$previous" ]] || continue
  sleep 0.4
  settled=$(snapshot 2>/dev/null) || continue
  [[ "$settled" == "$current" ]] || continue

  # Keep the pre-build snapshot so saves during a build trigger another pass.
  previous=$settled
  rebuild
done
