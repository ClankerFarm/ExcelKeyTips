# LIVE log (newest at bottom)

- 20:35 Relay rewritten (locked down). Ping tasks queued for codex, copilot and gemini. HANDOFF.md written.
- 20:41 Ping results: copilot OK; codex blocked by an old model setting; gemini needs --skip-trust (and the free tier is probably dead). HANDOFF updated.
- 19:40 Relay patched (atomic replace, safe while running): gemini --skip-trust; codex -m (default gpt-5.5, per-task 'codex-model:'). Pings 001-* queued — they only run with the NEW script after the relay window is restarted.
- 19:42 build.sh: stable local self-signed identity 'ExcelKeyTips Local Signing' (yabai-style) + EKTDiagnosticsDir via plutil. SPEC §7 Diagnostics added. Brief 002-diagnostics → copilot (verbatim in AI-Helpers/relay/inbox → done/002-diagnostics.task). Snapshot in .snapshots/pre-diag for diff review.
- 19:45 Copilot 002 done (1.8 AI credits). Guardian reviewed the full diff: accepted, one hardening edit. build.sh: auto tccutil reset on signature change. READY FOR USER BUILD.
- 19:46 Control room republished. HANDOFF updated. Waiting on user: build + grant + record.
- 20:00 User test: no tips; B only highlights. Guardian fixed: KeyTip-sequence-only activation, click fallback on press, AX timeout 1.0 s, retries to 1.5 s. CLAUDE.md roles/review rule rewritten per user. Waiting: rebuild + recording.
- 20:09 User: still no tips, B only highlights (also with mouse). No recording saved. Plan: auto-diagnostics (brief 003) + in-app updater (brief 004) → copilot; guardian wrote tools/source-hash.sh + build.sh plist keys. One last Terminal build, then updates come from the menu.
- 20:15 Relay down → implementer (Sonnet) did 003+004 on staged copies; guardian reviewed the diff and accepted; committed to the Mac. Waiting: one last build.command, then test (auto-diag saves the failure).
- 20:19 Root cause found in diag-auto: Excel dropdown = native AXMenu/AXMenuItem; BFS budget eaten by the menu bar. Fixed in KeyTipEngine (guardian). User: click Update in the menu.
- 20:32 Perf/latency brief (SPEC §9 + 8 numbered changes) → implementer (Sonnet) on staged copies in the cloud workspace. Waiting for the report, then guardian diff review.
- 20:33 Perf diff reviewed + committed. Waiting: user clicks Update and tests speed/colour.
