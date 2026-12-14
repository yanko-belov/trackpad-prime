#!/bin/bash
# Verifies the app and publishes dist/Trackpad-Prime.zip as GitHub release
# v<CFBundleShortVersionString>. Installed copies find it within a day.
# Usage: scripts/release.sh [notes.md]
set -euo pipefail
cd "$(dirname "$0")/.."

version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
revision="$(git rev-parse HEAD)"
./scripts/verify-app.sh
# Installed copies accept only this certificate. A regenerated one would strand
# every existing install, so refuse to publish anything else.
expected='identifier "local.trackline.app" and certificate leaf = H"09a8a683d38709a119c9b2073217e5612be5f3a0"'
if ! codesign --verify --strict --all-architectures -R="$expected" "dist/Trackpad Prime.app" ||
   ! codesign -d -r- "dist/Trackpad Prime.app" 2>&1 | grep -Fxq "designated => $expected"; then
    echo "release: the build isn't signed with the Trackpad Prime release certificate." >&2
    echo "Restore ~/Library/Keychains/trackpad-prime-signing.keychain-db (see scripts/setup-signing.sh)." >&2
    exit 1
fi
(cd dist && shasum -a 256 Trackpad-Prime.zip > Trackpad-Prime.zip.sha256)
notes=(--generate-notes)
[[ $# -gt 0 ]] && notes=(--notes-file "$1")
gh release create "v$version" dist/Trackpad-Prime.zip dist/Trackpad-Prime.zip.sha256 \
    --target "$revision" --title "Trackpad Prime $version" "${notes[@]}"
