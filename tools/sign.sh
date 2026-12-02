#!/bin/bash
# Signs an ExcelKeyTips.app with our own certificate, kept in a DEDICATED keychain that this script
# unlocks by itself, so signing never asks for a password. Used by build.sh (local builds) and by
# install-update.sh (GitHub releases are built unsigned and signed here, on this Mac).
# One certificate for every build means the Accessibility grant survives updates.
#   sign.sh /path/to/ExcelKeyTips.app
set -euo pipefail
APPB="$1"
ID="ExcelKeyTips Auto Signing"
SUP="$HOME/Library/Application Support/ExcelKeyTips/signing"
KC="$HOME/Library/Keychains/excelkeytips-signing.keychain-db"
PWF="$SUP/keychain-pass"
mkdir -p "$SUP"; chmod 700 "$SUP"
# Migrate the password file from the older location (project/.signing) if given.
if [ ! -s "$PWF" ] && [ -n "${OLD_PWF:-}" ] && [ -s "$OLD_PWF" ]; then cp "$OLD_PWF" "$PWF"; fi
[ -s "$PWF" ] || uuidgen > "$PWF"
chmod 600 "$PWF"; KPW="$(cat "$PWF")"
if [ -f "$KC" ] && ! security unlock-keychain -p "$KPW" "$KC" 2>/dev/null; then
  echo "Signing keychain password mismatch; recreating it (Accessibility must be granted once more)."
  security delete-keychain "$KC" 2>/dev/null || rm -f "$KC"
fi
if [ ! -f "$KC" ]; then
  security create-keychain -p "$KPW" "$KC"
  security list-keychains -d user -s $(security list-keychains -d user | tr -d '"') "$KC"
fi
security unlock-keychain -p "$KPW" "$KC"
security set-keychain-settings "$KC"
if ! security find-certificate -c "$ID" "$KC" >/dev/null 2>&1; then
  echo "One-time: creating the signing certificate \"$ID\" in its own keychain."
  T="$(mktemp -d)"
  printf '[req]\ndistinguished_name=dn\nx509_extensions=ext\nprompt=no\n[dn]\nCN=%s\n[ext]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' "$ID" > "$T/cfg"
  P="$(uuidgen)"
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$T/cfg" -keyout "$T/key.pem" -out "$T/cert.pem" >/dev/null 2>&1
  /usr/bin/openssl pkcs12 -export -inkey "$T/key.pem" -in "$T/cert.pem" -name "$ID" -passout "pass:$P" -out "$T/id.p12"
  security import "$T/id.p12" -k "$KC" -P "$P" -T /usr/bin/codesign >/dev/null
  rm -rf "$T"
fi
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KPW" "$KC" >/dev/null 2>&1 || true
codesign --force --keychain "$KC" --sign "$ID" "$APPB"
echo "Signed with: $ID"
