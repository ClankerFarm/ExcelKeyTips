#!/bin/bash
# Installs a downloaded release. Bundled inside the app and run by the app itself (Updater.swift)
# after it has verified the zip's SHA-256 against the release's checksum file.
#   install-update.sh <zip> <installed .app path> <running app pid>
set -euo pipefail
ZIP="$1"; APPP="$2"; PID="$3"
HERE="$(cd "$(dirname "$0")" && pwd)"
BID="com.jacber01.ExcelKeyTips"
echo "=== $(date '+%F %T') installing $(basename "$ZIP") -> $APPP"
W="$(mktemp -d)"
ditto -x -k "$ZIP" "$W"
NEW="$W/ExcelKeyTips.app"
[ -d "$NEW" ] || { echo "No ExcelKeyTips.app in the zip"; exit 2; }
GOT="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$NEW/Contents/Info.plist")"
[ "$GOT" = "$BID" ] || { echo "Unexpected bundle id: $GOT"; exit 3; }
xattr -cr "$NEW" 2>/dev/null || true
cp "$HERE/sign.sh" "$W/sign.sh"          # run our own copy: the installed app is replaced below
bash "$W/sign.sh" "$NEW"
OLD_DR="$(codesign -dr - "$APPP" 2>/dev/null | sed -n 's/^designated => //p')"
NEW_DR="$(codesign -dr - "$NEW" 2>/dev/null | sed -n 's/^designated => //p')"
if [ "$OLD_DR" != "$NEW_DR" ]; then
  echo "Signature changed: resetting the Accessibility entry (grant it once more)."
  tccutil reset Accessibility "$BID" || true
fi
kill "$PID" 2>/dev/null || true
for _ in $(seq 1 50); do kill -0 "$PID" 2>/dev/null || break; sleep 0.1; done
rm -rf "$APPP"
mv "$NEW" "$APPP"
open "$APPP"
echo "Installed $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APPP/Contents/Info.plist") and relaunched."
rm -rf "$W"
