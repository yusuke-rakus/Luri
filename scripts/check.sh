#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
for script in scripts/*.sh; do bash -n "$script"; done
swiftc -typecheck LURI/Infrastructure/UpdatePolicy.swift scripts/main.swift
bash scripts/bundle.sh build
export LURI_TEST_APP="$PWD/.build/LURI.app"

swift_bin=$(dirname "$(xcrun --find swiftc)")
testing_plugin="$swift_bin/../lib/swift/host/plugins/testing/libTestingMacros.dylib"

# Some Command Line Tools releases omit this plugin from SwiftPM's discovery.
if [[ -f "$testing_plugin" ]]; then
  swift test -Xswiftc -load-plugin-library -Xswiftc "$testing_plugin"
else
  swift test
fi
