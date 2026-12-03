# CLAUDE.md

- Language: Swift 5.9, macOS 13+, AppKit menu-bar app. No external dependencies.
- Build: `./build.sh` (local signing), `CI_UNSIGNED=1 ./build.sh` (ad-hoc, as in CI).
- Formatter and tests: none yet. CI builds the app on every pull request.
- Every push to `main` that touches `Sources/`, `Resources/`, `build.sh`, `tools/` or
  `.github/workflows/release.yml` publishes a release to users. Changes there go through a pull
  request, and you ask before merging.
- Never put signing keys, keychain passwords or tokens in the repository, commands or answers.
  `.signing/` and `diagnostics/` stay local.

Follow the ClankerFarm standard:
https://github.com/ClankerFarm/clanker-farm-standard/blob/main/claude/arbeidsvaner.md
