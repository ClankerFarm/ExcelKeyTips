#!/usr/bin/env bash
# Builds build/ExcelKeyTips.app. GitHub Actions runs it for every release (see .github/workflows/release.yml).
#   ./build.sh           build only
#   ./build.sh install   build, copy to /Applications, launch
set -euo pipefail
cd "$(dirname "$0")"

APP=ExcelKeyTips
OUT=build/$APP.app
rm -rf build && mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"

SRCS=(Sources/ExcelKeyTips/*.swift)
ARCHS=(${ARCHS:-$(uname -m)})   # this Mac's chip only (about half the time); ARCHS="arm64 x86_64" for universal
for ARCH in "${ARCHS[@]}"; do
  swiftc -Osize -whole-module-optimization \
    -target "$ARCH-apple-macos13.0" \
    -framework AppKit -framework ApplicationServices -framework ServiceManagement -framework IOKit \
    -o "build/$APP-$ARCH" "${SRCS[@]}"
done
lipo -create "${ARCHS[@]/#/build/$APP-}" -output "$OUT/Contents/MacOS/$APP"
for ARCH in "${ARCHS[@]}"; do rm "build/$APP-$ARCH"; done
strip -x "$OUT/Contents/MacOS/$APP"

cp Resources/Info.plist "$OUT/Contents/Info.plist"
# Version: GitHub builds set BUILD_NUMBER (N) and VERSION ("1.0.N", or "1.0.N-beta.K" for a beta);
# local dev builds are build 0, so any GitHub release counts as newer.
N="${BUILD_NUMBER:-0}"
plutil -replace CFBundleVersion -string "$N" "$OUT/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "${VERSION:-1.0.$N}" "$OUT/Contents/Info.plist"
plutil -insert EKTBuildDate -string "$(date '+%Y-%m-%d %H:%M')" "$OUT/Contents/Info.plist"
[ -z "${CI_UNSIGNED:-}" ] && plutil -insert EKTDiagnosticsDir -string "$PWD/diagnostics" "$OUT/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$OUT/Contents/Resources/"
cp tools/sign.sh tools/install-update.sh "$OUT/Contents/Resources/"

# Signing.
#  - GitHub (CI_UNSIGNED=1): ad-hoc only. The app signs each downloaded release on the user's Mac
#    with its local certificate (tools/sign.sh via install-update.sh), so no key ever leaves the Mac.
#  - Local: SIGN_IDENTITY if given, else tools/sign.sh (dedicated keychain, never asks for a password).
if [ -n "${CI_UNSIGNED:-}" ]; then
  codesign --force --sign - "$OUT"; echo "Ad-hoc signed (GitHub build)."
elif [ -n "${SIGN_IDENTITY:-}" ]; then
  codesign --force --options runtime --sign "$SIGN_IDENTITY" "$OUT"; echo "Signed with: $SIGN_IDENTITY"
elif ! OLD_PWF="$PWD/.signing/keychain-pass" bash tools/sign.sh "$OUT"; then
  echo "Local signing failed; using ad-hoc (re-grant Accessibility after each rebuild)."
  codesign --force --sign - "$OUT"
fi
codesign -dr - "$OUT" 2>&1 | sed -n 's/^designated => /Designated requirement: /p'
echo "Built $OUT ($(du -sh "$OUT" | cut -f1))"

if [ "${1:-}" = "install" ]; then
  pkill -x "$APP" 2>/dev/null || true
  # If the signature identity changed (e.g. ad-hoc -> stable cert), the old Accessibility entry
  # is stale: it shows "on" but no longer applies. Reset it so the next grant is clean.
  OLD_DR="$(codesign -dr - "/Applications/$APP.app" 2>/dev/null | sed -n 's/^designated => //p')"
  NEW_DR="$(codesign -dr - "$OUT" 2>/dev/null | sed -n 's/^designated => //p')"
  if [ "$OLD_DR" != "$NEW_DR" ]; then
    echo "Signature changed: resetting the Accessibility entry for $APP (grant it once more after launch)."
    tccutil reset Accessibility com.jacber01.ExcelKeyTips || true
  else
    echo "Signature unchanged: the existing Accessibility grant stays valid."
  fi
  rm -rf "/Applications/$APP.app"
  cp -R "$OUT" /Applications/
  open "/Applications/$APP.app"
  echo "Installed to /Applications and launched."
fi
