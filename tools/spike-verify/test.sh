#!/usr/bin/env bash
# Spike S1: release-sign.swift and the app's UpdateSignature agree on the format.
# Makes a throwaway key pair and a made-up file, signs, then verifies with the app's code.
#   tools/spike-verify/test.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT

swiftc -o "$T/verify" Sources/ExcelKeyTips/UpdateSignature.swift tools/spike-verify/main.swift
swift tools/release-sign.swift keygen "$T/priv.key" "$T/pub.key"
printf 'oppdiktet zip-innhold\n' > "$T/file.zip"
swift tools/release-sign.swift sign "$T/priv.key" "$T/file.zip" > "$T/file.zip.sig"

fail=0
check() { # name, expected exit (0 = gyldig), file, sig, pub
  local got=0; "$T/verify" "$3" "$4" "$5" >/dev/null 2>&1 || got=$?
  if [ "$got" = "$2" ]; then echo "ok   $1"; else echo "FEIL $1 (exit $got, ventet $2)"; fail=1; fi
}
check "S1 riktig fil, signatur og nøkkel" 0 "$T/file.zip" "$T/file.zip.sig" "$T/pub.key"

printf 'endret\n' >> "$T/file.zip"
check "endret fil etter signering" 1 "$T/file.zip" "$T/file.zip.sig" "$T/pub.key"

swift tools/release-sign.swift keygen "$T/priv2.key" "$T/pub2.key"
printf 'oppdiktet zip-innhold\n' > "$T/file.zip"
check "annen nøkkel" 1 "$T/file.zip" "$T/file.zip.sig" "$T/pub2.key"

printf 'ikke base64!!\n' > "$T/bad.sig"; check "signatur ikke base64" 1 "$T/file.zip" "$T/bad.sig" "$T/pub.key"
: > "$T/empty.sig";                     check "tom signatur" 1 "$T/file.zip" "$T/empty.sig" "$T/pub.key"
exit "$fail"
