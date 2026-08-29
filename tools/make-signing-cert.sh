#!/bin/bash
# Creates a self-signed code signing certificate for local builds.
#
# Why this exists: an ad-hoc signature has no identity, so macOS identifies
# the app by a hash of its contents.
#
#     designated => cdhash H"06eed750..."
#
# Every rebuild changes that hash, and every permission granted under
# Privacy & Security — Accessibility above all — quietly stops matching. The
# switch stays on, pointing at a build that no longer exists.
#
# Signed with a certificate, the requirement becomes:
#
#     designated => identifier "com.saschazesiger.OpenWhisper"
#                   and certificate leaf = H"ecfa28d5..."
#
# which survives every rebuild. A self-signed certificate is enough — this is
# about a stable identity, not about trust — and nothing here needs an Apple
# developer account or an administrator password.
#
#     ./tools/make-signing-cert.sh      then just build; build.sh finds it
set -euo pipefail

NAME="OpenWhisper Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" >/dev/null 2>&1; then
    echo "\"$NAME\" already exists in your login keychain — nothing to do."
    exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF

openssl req -x509 -newkey rsa:2048 -keyout "$WORK/key.pem" -out "$WORK/cert.pem" \
    -days 3650 -nodes -config "$WORK/cert.cnf" 2>/dev/null

openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -out "$WORK/identity.p12" -passout pass:openwhisper -name "$NAME" 2>/dev/null

# -A lets codesign use the key without asking for the keychain password on
# every build. The key never leaves this Mac.
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P openwhisper -T /usr/bin/codesign -A

echo
echo "Created \"$NAME\" in your login keychain."
echo "./build.sh will use it automatically from now on, and the permissions"
echo "you grant will survive future rebuilds."
