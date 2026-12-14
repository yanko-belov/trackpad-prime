#!/bin/bash
# Runs the same core test methods as swift test, without requiring full Xcode.
set -euo pipefail

task_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_workspace="$(mktemp -d "${TMPDIR:-/tmp}/trackpad-prime-core-tests.XXXXXX")"
trap 'rm -rf "$test_workspace"' EXIT

python3 - "$task_root" "$test_workspace" <<'PY'
from pathlib import Path
import re
import sys

root, workspace = map(Path, sys.argv[1:])
parts = ['import Foundation', 'import XCTest']
count = 0
for path in sorted((root / 'Tests/TrackpadPrimeCoreTests').glob('*.swift')):
    source = path.read_text()
    suites = re.findall(r'^(?:final )?class (\w+)\s*:\s*XCTestCase\s*\{', source, flags=re.MULTILINE)
    if len(suites) != 1:
        raise SystemExit(f'{path}: expected exactly one XCTestCase class')
    signatures = re.findall(r'^\s*func (test\w+)\s*(\([^\n]*)', source, flags=re.MULTILINE)
    for method, signature in signatures:
        if not re.fullmatch(r'\(\)\s*(?:throws\s*)?\{\s*', signature):
            raise SystemExit(f'{path}: unsupported test signature {method}{signature}')
        call = ('try ' if 'throws' in signature else '') + f'test.{method}()'
        parts.append(f'do {{ let test = {suites[0]}(); runPortableTest("{suites[0]}.{method}", test: test) {{ {call} }} }}')
        count += 1
    if not signatures:
        raise SystemExit(f'{path}: no test methods discovered')
if not count:
    raise SystemExit('No core tests found')
parts.append(f'print("Executed {count} test methods; \\(assertionFailureCount) failed assertions")')
parts.append('exit(assertionFailureCount == 0 ? 0 : 1)')
(workspace / 'main.swift').write_text('\n\n'.join(parts))
PY

# Keep the actual module boundary and source locations. No source rewriting or
# copied assertions, and each method gets a fresh test instance like XCTest.
swiftc -emit-library -emit-module -enable-testing -module-name TrackpadPrimeCore \
    "$task_root"/Sources/TrackpadPrimeCore/*.swift \
    -emit-module-path "$test_workspace/TrackpadPrimeCore.swiftmodule" -o "$test_workspace/libTrackpadPrimeCore.dylib"
swiftc -emit-library -emit-module -module-name XCTest \
    "$task_root/Tests/TestSupport/XCTestShim.swift" \
    -emit-module-path "$test_workspace/XCTest.swiftmodule" -o "$test_workspace/libXCTest.dylib"
swiftc -I "$test_workspace" -L "$test_workspace" -lTrackpadPrimeCore -lXCTest \
    -Xlinker -rpath -Xlinker "$test_workspace" \
    "$task_root"/Tests/TrackpadPrimeCoreTests/*.swift "$test_workspace/main.swift" \
    -o "$test_workspace/core-tests"
"$test_workspace/core-tests"
