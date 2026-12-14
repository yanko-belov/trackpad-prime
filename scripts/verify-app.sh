#!/bin/bash
# Offline verification of the packaged app, deterministic tests, and offscreen UI.
# No visible app launch, input monitoring, permission prompts, or control actions.
set -Eeuo pipefail

usage() {
    printf 'Usage: scripts/verify-app.sh [--skip-build]\n'
    printf 'Builds once, runs local tests, checks the bundle and diagnostics, and renders preview PNGs.\n'
}

skip_build=false
for argument in "$@"; do
    case "$argument" in
        --skip-build) skip_build=true ;;
        --help|-h) usage; exit 0 ;;
        *) printf 'Unknown argument: %s\n' "$argument" >&2; usage >&2; exit 2 ;;
    esac
done

task_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
validation_dir="$task_root/dist/validation"
app_dir="$task_root/dist/Trackpad Prime.app"
app_binary="$app_dir/Contents/MacOS/TrackpadPrime"
current_check="verification prerequisites"
trap 'verify_exit_status=$?; if [[ "$verify_exit_status" -ne 0 ]]; then printf "\nFAIL: %s (exit %s). Logs: %s\n" "$current_check" "$verify_exit_status" "$validation_dir" >&2; fi' EXIT

[[ "$(uname -s)" == "Darwin" ]] || { printf 'This verification requires macOS.\n' >&2; exit 1; }
for executable in bash swift swiftc clang xcrun codesign plutil python3 sips; do
    command -v "$executable" >/dev/null || { printf 'Missing required tool: %s\n' "$executable" >&2; exit 1; }
done
mkdir -p "$validation_dir"
# An earlier successful report must not describe a failed current run.
rm -f "$validation_dir/summary.txt"

run_check() {
    current_check="$1"
    local check_log="$2"
    shift 2
    printf '\nChecking: %s\n' "$current_check"
    "$@" 2>&1 | tee "$validation_dir/$check_log.log"
    printf 'PASS: %s\n' "$current_check"
}

if [[ "$skip_build" == false ]]; then
    run_check "release app build" build bash "$task_root/scripts/build-app.sh" release
else
    printf 'SKIP: app build (--skip-build; validating the existing bundle).\n'
fi

run_check "gesture, configuration, and coordination tests" core-tests bash "$task_root/scripts/test-core.sh"
run_check "isolated app-presence lifecycle tests" app-presence-tests bash "$task_root/scripts/test-app-presence.sh"
run_check "bridge, frame delivery, and system-control safety tests" bridge-tests bash "$task_root/scripts/test-bridge.sh"
run_check "synthetic mouse input capture tests" input-capture-tests bash "$task_root/scripts/test-input-capture.sh"

# Allow a separate system-control suite without requiring one when those tests
# are already included in test-bridge.sh.
if [[ -f "$task_root/scripts/test-system-controls.sh" ]]; then
    run_check "additional system-control tests" system-control-tests bash "$task_root/scripts/test-system-controls.sh"
fi

current_check="packaged executable presence"
[[ -x "$app_binary" ]] || { printf 'App executable missing: %s\n' "$app_binary" >&2; exit 1; }
run_check "bundle property list" plist plutil -lint "$app_dir/Contents/Info.plist"
current_check="bundle identity and selected app icon"
printf '\nChecking: %s\n' "$current_check"
python3 - "$app_dir" <<'PY' | tee "$validation_dir/bundle-check.log"
import plistlib
import sys
from pathlib import Path

app = Path(sys.argv[1])
with (app / 'Contents/Info.plist').open('rb') as handle:
    bundle = plistlib.load(handle)

def require(condition, message):
    if not condition:
        raise SystemExit('Bundle validation failed: ' + message)

expected = {
    'CFBundleIdentifier': 'local.trackline.app',
    'CFBundleName': 'Trackpad Prime',
    'CFBundleDisplayName': 'Trackpad Prime',
    'CFBundleExecutable': 'TrackpadPrime',
    'CFBundleShortVersionString': '1.4.0',
    'CFBundleVersion': '6',
    'CFBundleIconFile': 'AppIcon',
}
for key, value in expected.items():
    require(bundle.get(key) == value, key + ' must be ' + value)

resources = app / 'Contents/Resources'
icon = resources / (bundle['CFBundleIconFile'] + '.icns')
require(icon.is_file() and icon.stat().st_size > 8, 'selected app icon must be present and nonempty')
icon_data = icon.read_bytes()
require(icon_data[:4] == b'icns' and int.from_bytes(icon_data[4:8], 'big') == len(icon_data),
        'selected app icon must have a valid ICNS header')
artwork = resources / 'AppIconArtwork.png'
require(artwork.is_file() and artwork.stat().st_size > 33,
        'AppIconArtwork.png must be present and nonempty')
require(artwork.read_bytes()[:8] == b'\x89PNG\r\n\x1a\n', 'AppIconArtwork.png must be a PNG')
print('PASS: stable bundle identity, version 1.4.0 (build 6), and selected app icon resources')
PY
sips --getProperty pixelWidth --getProperty pixelHeight "$app_dir/Contents/Resources/AppIconArtwork.png" >>"$validation_dir/bundle-check.log" 2>&1
run_check "local bundle signature" signature codesign --verify --strict --verbose=2 "$app_dir"

current_check="read-only JSON diagnostic"
printf '\nChecking: %s\n' "$current_check"
"$app_binary" --diagnose --json >"$validation_dir/diagnostics.json" 2>"$validation_dir/diagnostics.stderr.log"
python3 - "$validation_dir/diagnostics.json" "$app_dir/Contents/Info.plist" <<'PY' | tee "$validation_dir/diagnostic-check.log"
import json
import plistlib
import sys
from pathlib import Path

report = json.loads(Path(sys.argv[1]).read_text())
with Path(sys.argv[2]).open('rb') as handle:
    bundle = plistlib.load(handle)

def require(condition, message):
    if not condition:
        raise SystemExit('Diagnostic validation failed: ' + message)

require(isinstance(report, dict), 'root must be an object')
require(type(report.get('schemaVersion')) is int and report['schemaVersion'] == 2, 'schemaVersion must be 2')
for key in ('appVersion', 'macOSVersion', 'trackpadProbe'):
    require(isinstance(report.get(key), str) and bool(report[key].strip()), key + ' must be a nonempty string')
require(report['appVersion'] == bundle.get('CFBundleShortVersionString'), 'appVersion must match the bundle')
require(type(report.get('accessibilityGranted')) is bool, 'accessibilityGranted must be Boolean')
require(report.get('testing') is False, 'diagnostic must not run a testing session')
require(isinstance(report.get('trackpad'), dict), 'trackpad must be an object')
require(isinstance(report.get('capabilities'), list), 'capabilities must be an array')
require(bool(report['capabilities']), 'capabilities must not be empty')
require(all(isinstance(item, dict) for item in report['capabilities']), 'capability entries must be objects')
require(report.get('network') == 'Update checks and downloads from GitHub only', 'network use must be declared')
require(report.get('persistentGestureLogs') is False, 'persistentGestureLogs must be false')
print('PASS: diagnostic schema, bundle version, and declared privacy flags')
print('Reported capabilities:', len(report['capabilities']))
print('Hardware availability and Accessibility permission are informational, not pass requirements.')
PY

render_preview() {
    local preview_name="$1"
    local preview_tab="$2"
    local preview_scenario="$3"
    local preview_appearance="$4"
    shift 4
    local preview_path="$validation_dir/$preview_name.png"
    current_check="offscreen preview: $preview_name"
    printf '\nChecking: %s\n' "$current_check"
    rm -f "$preview_path"
    "$app_binary" --render-preview "$preview_path" \
        --tab "$preview_tab" --scenario "$preview_scenario" \
        --appearance "$preview_appearance" "$@" \
        >"$validation_dir/$preview_name.log" 2>&1
    [[ -s "$preview_path" ]] || { cat "$validation_dir/$preview_name.log" >&2; printf 'Preview PNG was not produced.\n' >&2; return 1; }
    # sips uses the system image decoder; Python below independently validates
    # the PNG container and exact expected 1x/2x dimensions.
    sips --getProperty pixelWidth --getProperty pixelHeight "$preview_path" >>"$validation_dir/$preview_name.log" 2>&1
    printf 'PASS: rendered %s\n' "$preview_name"
}

render_preview controls-ready-light controls ready light
render_preview controls-ready-dark controls ready dark
render_preview controls-setup-light controls setup light
render_preview controls-unavailable-dark controls unavailable dark
render_preview controls-paused-light controls paused light
render_preview status-current-dark status current dark
render_preview status-testing-light status testing light
render_preview privacy-light privacy ready light
render_preview privacy-dark privacy ready dark
render_preview gestures-light gestures ready light
render_preview gestures-dark gestures ready dark
render_preview general-light general ready light
render_preview general-dark general ready dark
render_preview controls-accessibility-light controls ready light --reduce-transparency --increase-contrast
render_preview controls-accessibility-dark controls ready dark --reduce-transparency --increase-contrast
render_preview gestures-accessibility-dark gestures ready dark --reduce-transparency --increase-contrast
render_preview general-accessibility-dark general ready dark --reduce-transparency --increase-contrast

current_check="preview image integrity and dimensions"
python3 - "$validation_dir" <<'PY' | tee "$validation_dir/preview-check.log"
from pathlib import Path
import struct
import sys
import zlib

directory = Path(sys.argv[1])
names = (
    'controls-ready-light', 'controls-ready-dark', 'controls-setup-light',
    'controls-unavailable-dark', 'controls-paused-light', 'status-current-dark',
    'status-testing-light', 'privacy-light', 'privacy-dark', 'gestures-light',
    'gestures-dark', 'general-light', 'general-dark', 'controls-accessibility-light',
    'controls-accessibility-dark', 'gestures-accessibility-dark', 'general-accessibility-dark',
)
allowed_sizes = {(420, 730), (840, 1460)}

for name in names:
    data = (directory / (name + '.png')).read_bytes()
    if len(data) < 33 or data[:8] != b'\x89PNG\r\n\x1a\n' or data[12:16] != b'IHDR':
        raise SystemExit('Invalid or empty PNG: ' + name)
    width, height = struct.unpack('>II', data[16:24])
    if (width, height) not in allowed_sizes:
        raise SystemExit(f'Unexpected dimensions for {name}: {width}x{height}; expected 420x730 or 840x1460')
    offset, has_image_data, ended = 8, False, False
    while offset + 12 <= len(data):
        length = struct.unpack('>I', data[offset:offset + 4])[0]
        chunk_end = offset + 12 + length
        if chunk_end > len(data):
            raise SystemExit('Truncated PNG chunk: ' + name)
        chunk_type = data[offset + 4:offset + 8]
        payload = data[offset + 8:offset + 8 + length]
        checksum = struct.unpack('>I', data[offset + 8 + length:chunk_end])[0]
        if (zlib.crc32(chunk_type + payload) & 0xffffffff) != checksum:
            raise SystemExit('Invalid PNG checksum: ' + name)
        if chunk_type == b'IDAT' and payload:
            has_image_data = True
        offset = chunk_end
        if chunk_type == b'IEND':
            ended = length == 0 and offset == len(data)
            break
    if not has_image_data or not ended:
        raise SystemExit('Incomplete PNG: ' + name)
    print(f'PASS: {name}.png — {width}x{height}, {len(data)} bytes')
print(f'Validated {len(names)} offscreen preview PNGs.')
PY

current_check="verification summary"
{
    printf 'PASS: Trackpad Prime automated verification completed.\n'
    printf 'Bundle: %s\n' "$app_dir"
    printf 'Artifacts and logs: %s\n' "$validation_dir"
    if [[ "$skip_build" == true ]]; then printf 'Build skipped: the existing bundle was verified.\n'; fi
    printf 'Checked deterministic tests, synthetic mouse routing, isolated app-presence lifecycle, bundle identity/icon resources, plist, local signature, JSON diagnostic contract, and 17 native offscreen previews.\n'
    printf 'No visible application launch, real trackpad monitoring, control actions, or permission changes were requested.\n'
    printf 'Offscreen previews do not verify Liquid Glass backdrop/refraction, interaction, accessibility navigation, or physical hardware behavior.\n'
} | tee "$validation_dir/summary.txt"
