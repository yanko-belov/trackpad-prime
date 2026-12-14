#!/bin/bash
# Deterministic C lifecycle/input-validation tests with fake framework functions.
# No real trackpad is opened and no system settings or permissions are changed.
set -euo pipefail

task_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_workspace="$(mktemp -d "${TMPDIR:-/tmp}/trackpad-prime-bridge-tests.XXXXXX")"
trap 'rm -rf "$test_workspace"' EXIT

clang -std=c11 -Wall -Wextra -Werror -g -fsanitize=address,undefined \
  -I "$task_root/Sources/MultitouchBridge/include" \
  "$task_root/Tests/Bridge/BridgeLifecycleTests.c" \
  -framework CoreFoundation -o "$test_workspace/bridge-tests"
"$test_workspace/bridge-tests"

# Compile in a private temporary directory; never contend with swift build.
cat > "$test_workspace/module.modulemap" <<MAP
module MultitouchBridge {
  header "$task_root/Sources/MultitouchBridge/include/MultitouchBridge.h"
  export *
}
MAP
clang -std=c11 -I "$task_root/Sources/MultitouchBridge/include" \
  -c "$task_root/Sources/MultitouchBridge/MultitouchBridge.c" -o "$test_workspace/bridge.o"
python3 - "$task_root" "$test_workspace" <<'PY'
from pathlib import Path
import sys
root, workspace = map(Path, sys.argv[1:])
paths = [
    'Sources/TrackpadPrimeCore/Configuration.swift',
    'Sources/TrackpadPrimeCore/GestureRecognizer.swift',
    'Sources/TrackpadPrime/SystemControls.swift',
    'Sources/TrackpadPrime/TrackpadMonitor.swift',
    'Sources/TrackpadPrime/Diagnostics.swift',
    'Tests/Bridge/SwiftRuntimeTests.swift',
]
source = '\n\n'.join((root / path).read_text().replace('import TrackpadPrimeCore\n', '') for path in paths)
(workspace / 'main.swift').write_text(source)
PY
swiftc -swift-version 5 -I "$test_workspace" "$test_workspace/main.swift" \
  "$test_workspace/bridge.o" -framework CoreFoundation -framework AppKit \
  -framework ApplicationServices -framework CoreAudio -o "$test_workspace/runtime-tests"
"$test_workspace/runtime-tests"
