#!/bin/bash
# Double-click in Finder: builds, installs to /Applications, launches.
# Full output goes to build/build.log.
cd "$(dirname "$0")"
mkdir -p build
{ echo "=== $(date) ==="; xcode-select -p; swiftc --version; ./build.sh install; echo "EXIT=$?"; } 2>&1 | tee build.log
mv build.log build/build.log 2>/dev/null
echo; echo "Done. You can close this window."
