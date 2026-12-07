# CLAUDE.md

- Language: Swift 5.9, macOS 13+, AppKit menu-bar app. No external dependencies.
- Build: `./build.sh` (local signing), `CI_UNSIGNED=1 ./build.sh` (ad-hoc, as in CI).
- Tests: `swift test` (Swift Testing; update signature and release filter). No formatter yet.
  CI runs the tests and builds the app on every pull request. With only the Command Line Tools
  (no Xcode), `swift test` may fail with "plugin for module 'TestingMacros' not found"; then run
  `swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing`.
- Updates are Ed25519-signed; the app refuses a zip without a valid `.sig`. Key handling and
  rotation: `SECURITY.md`; public keys in `Sources/ExcelKeyTips/UpdateKeys.swift`. Never handle the
  private key yourself.
- Every push to `main` that touches `Sources/`, `Resources/`, `build.sh`, `tools/` or
  `.github/workflows/release.yml` publishes a release to users. Changes there go through a pull
  request, and you ask before merging.
- Universal build: `ARCHS="arm64 x86_64" ./build.sh`; `./build.sh install` installs to
  /Applications and launches. Local builds and the updater sign with the same local certificate
  (`tools/sign.sh`), so Accessibility permission survives updates.
- Releases: push to `main` publishes a regular release; push to `beta` (or run the release
  workflow by hand on another branch) publishes a beta pre-release.
- Hidden diagnostics recorder: off by default, shown only when Option-clicking the menu bar icon.
- License is PolyForm Strict 1.0.0 (no modification, no redistribution). Keep the README
  user-facing: no build, release or internals instructions there; they belong here.
- Never put signing keys, keychain passwords or tokens in the repository, commands or answers.
  `.signing/` and `diagnostics/` stay local.

Follow the ClankerFarm standard:
https://github.com/ClankerFarm/clanker-farm-standard/blob/main/plugins/clanker-workflow/working-habits.md
