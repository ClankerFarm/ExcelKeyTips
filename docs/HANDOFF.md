# Handoff — start of a fresh chat

Paste into a new chat:  /guardian-project  continue ExcelKeyTips from docs/HANDOFF.md

## State (2026-12-02)
- App builds cleanly: open build.command in Finder → installs /Applications/ExcelKeyTips.app (404 KB universal, ad-hoc signed).
- Default borders layout Standard (Norwegian); American in the menu. Setup & Shortcuts window exists.
- Review fixes F1–F12 applied (async AX scans, no swallowing with Cmd/Ctrl, stale-tip guard, retries).
- **Doesn't work yet in Excel. Cause unknown.** First suspect: stale Accessibility entry from the ad-hoc rebuild.
- Hammerspoon app uninstalled by the user; leftovers not yet cleaned up (awaiting the user's "yes delete").

## Helpers
- Relay: AI-Helpers/3-Start relay.command (the user starts it). Tasks go in AI-Helpers/relay/inbox/NNN-name.task:
  `model: codex|copilot|gemini` / `edits: yes|no` / `---` / prompt. Replies go to relay/outbox/NNN-name.md, and the log to relay/log.md.
- Ping results (20:40):
  - **copilot: WORKS.** It's the primary third-party helper (about 0.09 AI credits per small task).
  - **codex:** signed in, but ~/.codex/config.toml pins the old model `gpt-5-codex`, which isn't allowed with a ChatGPT login. Fix: the user runs AI-Helpers/tools/node_modules/.bin/codex once and picks a model with /model, or the relay passes `-m <current model>`.
  - **gemini:** needs `--skip-trust` in the relay (EXIT=55, untrusted dir). Google ended the free OAuth tier on 2026-06-18, so it probably won't work even after that. Drop it unless the user adds an AI Studio key.
- NOTE: don't edit `3-Start relay.command` while it's running (bash reads scripts as it goes). Ask the user to close it first.
- Routing: third-party first for easy coding and big reads; Claude helpers when they need the spec closely; the guardian reviews diffs.

## Session 2 progress
- Relay patched (gemini --skip-trust, codex -m gpt-5.5 / per-task `codex-model:`). Needs the relay window restarted, then re-ping (001-* pings ran on the OLD script).
- build.sh: stable self-signed 'ExcelKeyTips Local Signing' identity; install runs tccutil reset only when the designated requirement changes.
- Diagnostics recorder + tap status line built by copilot (brief 002), reviewed and accepted. NOT YET COMPILED. Waiting for the user to run build.command and record an Option-H-B attempt. Then read build/build.log and diagnostics/diag-*.txt.

## Session 2b (after the first user test)
- User test: NO tips appeared; pressing B in the Borders dropdown only highlighted the item (Excel's own type-select). So our activation never fired. Cause still unconfirmed: waiting for a diagnostics recording.
- Guardian edits (snapshot .snapshots/pre-s2fix): removed the activation-time scan (tips only via KeyTip sequence); press = AXPress plus a verified click fallback; AX timeout 1.0 s; retries to 1.5 s. NOT YET COMPILED.

## Session 2c
- 2nd test: still no tips (also with mouse); no recording saved. Added auto-diagnostics (status.txt + diag-auto-*.txt on failed attempts) and an in-app updater (menu: Check for Updates… / Update Available — Install; rebuilds from this folder via build.sh). Implemented by the Claude implementer (relay down), reviewed by the guardian. NOT YET COMPILED.
- From now on: after editing sources, tell the user to click Update in the menu (no Terminal). Read diagnostics/status.txt, diag-auto-*.txt and diagnostics/update.log.

## Session 2d
- Root cause of "no tips" FIXED in code: Excel dropdowns are native AXMenu/AXMenuItem; the BFS skipped them and its budget went on the menu bar.
- Perf/latency pass (SPEC §9): kAXMenuOpened fast path (AXWatcher.swift), batched AX reads, idle tap fast path, mouse via a passive monitor only while engaged, single overlay panel, pill grey 116/255. NOT YET COMPILED. The user installs via menu ▸ Update. If the build fails, read diagnostics/update.log.
- Check diag-auto files for "menuOpened fast path" lines to confirm the instant path fires.

## Session 2e
- LIVE CONTROL ROOM: https://claude.ai/artifact/ADmS1SfCyPKj4SVZ4tJnSH (slug 4aaa8e0b-3a77-4a25-9f74-5c1f4e9079c6). Database-backed: write events/<eTS>, agents/<role>, meta/state with db_write at EVERY step (spy mode). docs/LIVE.md is retired.
- The perf build compiled and installed fine (diagnostics/update.log).
- build.sh: password-free signing via ~/Library/Keychains/excelkeytips-signing.keychain-db (password in .signing/keychain-pass); native-arch builds. The next update changes the cert, so the user re-grants Accessibility once.
- Open offer: real binary updates via GitHub Releases + Actions (no local compile). Not started; needs the user's OK.

## Next steps (in order)
1. Relay fixes: add --skip-trust for gemini and a -m flag for codex (with the relay window closed), then re-ping.
2. Diagnostics: add a menu item "Diagnostics ▸ Record next attempt" that logs AXIsProcessTrusted, tap state, keys seen, chain state, scan results and an AX dump of candidate groups to ExcelKeyTips/diagnostics/. The user tests Option-H-B, then a helper condenses the dump.
3. Fix the cause, then rebuild once (re-grant Accessibility after the rebuild).
4. Icons: app .icns (Excel green with a dark KeyTip pill "B") plus the menu bar glyph (in colour by default, with a monochrome option). Delegate to codex.
5. Hammerspoon cleanup after the user says "yes delete": the Accessibility entry (the user authenticates), ~/.hammerspoon, and the org.hammerspoon.* prefs, caches, app support, HTTPStorages and saved state.
6. Keep docs/LIVE.md updated at every step (spy mode). Republish the control room: https://claude.ai/artifact/ADmS1SfCyPKj4SVZ4tJnSH
7. Token budget left: about 110–220k with helpers. Re-estimate if it drifts more than 25%.
