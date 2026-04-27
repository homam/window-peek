#!/usr/bin/env bash
# Creates a self-signed code-signing certificate and imports it into the login
# keychain. The cert subject ("WindowPeek Local Codesign") is what `project.yml`
# expects in CODE_SIGN_IDENTITY. A stable cert means TCC permissions
# (Screen Recording, etc.) survive rebuilds — without it, every build looks
# like a different app to the system and re-prompts.
#
# Idempotent: skips if an identity matching the name already exists.
set -euo pipefail

CERT_NAME="WindowPeek Local Codesign"
WORKDIR="$HOME/.windowpeek-codesign"

# Note: drop -v because the cert is untrusted (CSSMERR_TP_NOT_TRUSTED) which
# codesign tolerates but `find-identity -v` filters out.
if security find-identity -p codesigning | grep -q "\"$CERT_NAME\""; then
  echo "✔ Identity '$CERT_NAME' already in keychain — skipping creation."
  exit 0
fi

mkdir -p "$WORKDIR"
cd "$WORKDIR"

cat > codesign.cnf <<EOF
[req]
distinguished_name = dn
prompt = no
x509_extensions = v3
[dn]
CN = $CERT_NAME
O = Local Build
[v3]
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
EOF

echo "→ Generating 2048-bit RSA key + 10y self-signed cert…"
openssl req -x509 -newkey rsa:2048 -days 3650 -nodes \
  -keyout key.pem -out cert.pem \
  -config codesign.cnf -extensions v3 -sha256 \
  >/dev/null 2>&1

echo "→ Bundling into PKCS#12 (legacy format for Security framework)…"
P12_PASS="windowpeek"
openssl pkcs12 -export -out cert.p12 -inkey key.pem -in cert.pem \
  -passout "pass:$P12_PASS" -name "$CERT_NAME" -legacy

echo "→ Importing into login keychain…"
security import cert.p12 -k "$HOME/Library/Keychains/login.keychain-db" \
  -P "$P12_PASS" -T /usr/bin/codesign -T /usr/bin/security >/dev/null

if security find-identity -p codesigning | grep -q "$CERT_NAME"; then
  echo "✔ Imported '$CERT_NAME'."
  echo "  (May show CSSMERR_TP_NOT_TRUSTED — codesign accepts it anyway.)"
else
  echo "✘ Import failed — check 'security find-identity -p codesigning'."
  exit 1
fi
