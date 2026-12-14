#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

configuration="${1:-release}"
if [[ "$configuration" != "release" && "$configuration" != "debug" ]]; then
    echo "Usage: scripts/build-app.sh [release|debug]" >&2
    exit 2
fi
swift build --build-system native -c "$configuration"
binary_dir="$(swift build --build-system native -c "$configuration" --show-bin-path)"
app_dir="$PWD/dist/Trackpad Prime.app"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
cp "$binary_dir/TrackpadPrime" "$app_dir/Contents/MacOS/TrackpadPrime"
cp Resources/Info.plist "$app_dir/Contents/Info.plist"
cp LICENSE "$app_dir/Contents/Resources/LICENSE.txt"
icon_source="$PWD/Resources/AppIcon.png"
xcrun swift scripts/make-icon.swift "$icon_source" "$PWD/dist"
iconutil -c icns "$PWD/dist/AppIcon.iconset" -o "$app_dir/Contents/Resources/AppIcon.icns"
cp "$icon_source" "$app_dir/Contents/Resources/AppIconArtwork.png"
keychain="${TRACKPAD_PRIME_KEYCHAIN:-$HOME/Library/Keychains/trackpad-prime-signing.keychain-db}"
if [[ -f "$keychain" ]] && password="$(security find-generic-password -s trackpad-prime-signing -w 2>/dev/null)"; then
    security unlock-keychain -p "$password" "$keychain"
    codesign --force --keychain "$keychain" --sign "Trackpad Prime Release" --identifier local.trackline.app "$app_dir"
else
    # Runs fine, but macOS forgets Accessibility on every rebuild and the
    # in-app updater can't install. Run scripts/setup-signing.sh once to fix.
    echo "build-app: no release identity; signing ad hoc" >&2
    codesign --force --sign - --identifier local.trackline.app "$app_dir"
fi
codesign --verify --strict "$app_dir"
ditto -c -k --sequesterRsrc --keepParent "$app_dir" "$PWD/dist/Trackpad-Prime.zip"
printf 'Built: %s\nArchive: %s\n' "$app_dir" "$PWD/dist/Trackpad-Prime.zip"
