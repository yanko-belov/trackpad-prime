#!/bin/bash
# Route synthetic CGEvents through production code without installing an event
# tap, posting input, requesting Accessibility, or starting/stopping capture.
set -euo pipefail

task_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_workspace="$(mktemp -d "${TMPDIR:-/tmp}/trackpad-prime-input-capture-tests.XXXXXX")"
trap 'rm -rf "$test_workspace"' EXIT

swiftc -swift-version 5 -emit-library -emit-module -module-name TrackpadPrimeCore \
  "$task_root"/Sources/TrackpadPrimeCore/*.swift \
  -emit-module-path "$test_workspace/TrackpadPrimeCore.swiftmodule" \
  -o "$test_workspace/libTrackpadPrimeCore.dylib"
swiftc -swift-version 5 -I "$test_workspace" -L "$test_workspace" -lTrackpadPrimeCore \
  -Xlinker -rpath -Xlinker "$test_workspace" \
  "$task_root/Sources/TrackpadPrime/MouseInputCapture.swift" \
  "$task_root/Tests/InputCapture/main.swift" \
  -framework AppKit -framework ApplicationServices \
  -o "$test_workspace/input-capture-tests"
"$test_workspace/input-capture-tests"
