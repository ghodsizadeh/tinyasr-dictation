#!/bin/bash
set -euo pipefail
umask 077
name='TinyASR Dictation Local Signing'
keychain="$HOME/Library/Keychains/login.keychain-db"
if security find-certificate -c "$name" "$keychain" >/dev/null 2>&1; then
    echo "Existing TinyASR certificate found. Keeping it."
    exit 0
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/config" <<CONFIG
[req]
prompt = no
distinguished_name = subject
x509_extensions = signing
[subject]
CN = $name
[signing]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONFIG
/usr/bin/openssl req -new -newkey rsa:3072 -nodes -x509 -sha256 -days 3650 \
    -config "$work/config" -keyout "$work/key" -out "$work/cert"
password=$(/usr/bin/openssl rand -hex 24)
/usr/bin/openssl pkcs12 -export -inkey "$work/key" -in "$work/cert" -name "$name" \
    -passout "pass:$password" -out "$work/signing.p12"
security import "$work/signing.p12" -k "$keychain" -f pkcs12 -P "$password" -x -T /usr/bin/codesign
