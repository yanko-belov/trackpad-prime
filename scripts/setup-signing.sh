#!/bin/bash
# One-time setup: creates the self-signed certificate that signs release builds.
# Every build signed with it keeps the same designated requirement, so macOS
# keeps the Accessibility permission across updates, and the in-app updater
# accepts only downloads signed by this certificate.
#
# The identity lives in its own keychain. A random password is stored in the
# login keychain, so builds can unlock it without prompting. Back up the
# keychain file: without it, new releases can't update existing installs.
set -euo pipefail

keychain="${TRACKPAD_PRIME_KEYCHAIN:-$HOME/Library/Keychains/trackpad-prime-signing.keychain-db}"
identity="Trackpad Prime Release"
service="trackpad-prime-signing"

if [[ -f "$keychain" ]]; then
    echo "Signing keychain already exists: $keychain"
    exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cat > "$work/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $identity
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
keychain_password="$(openssl rand -hex 24)"
# Passed to openssl through the environment so it never shows in ps.
export TRACKPAD_PRIME_EXPORT_PASSWORD="$(openssl rand -hex 16)"
openssl req -x509 -newkey rsa:3072 -nodes -days 7300 -config "$work/cert.cnf" \
    -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -name "$identity" \
    -out "$work/identity.p12" -passout env:TRACKPAD_PRIME_EXPORT_PASSWORD

security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$work/identity.p12" -k "$keychain" -P "$TRACKPAD_PRIME_EXPORT_PASSWORD" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keychain_password" "$keychain" >/dev/null
security add-generic-password -U -s "$service" -a "$USER" -w "$keychain_password"

echo "Created \"$identity\" in $keychain"
echo "Its password is in the login keychain as \"$service\". Back up the keychain file."
