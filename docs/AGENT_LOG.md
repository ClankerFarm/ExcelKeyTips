# Guardian decision log

| Date | Who | What | Why |
|------|-----|------|-----|
| 2026-12-02 | Guardian (Opus) | Set up the hierarchy: the CLAUDE.md protocol, the implementer, reviewer and scout agents, and the Gemini helper | The user wanted token-efficient delegation with an Opus guardian |
| 2026-12-02 | Guardian | Went with a pure AppKit + swiftc build script and no Xcode project file | Keeps the binary tiny, has no dependencies, and builds from the CLI. Package.swift still opens in Xcode/VS Code |
| 2026-12-02 | Guardian | One event tap that exists only while Excel is frontmost (the Fluor-style workspace observer) | Lightweight requirement |
| 2026-12-02 | Guardian | Excel quitting no longer hard-disables the app | The Lua version needed a manual reload; a standalone app should just idle |
| 2026-12-02 | Guardian | Borders layout (Standard/American) is now a menu toggle instead of two files | Simpler for the user |
| 2026-12-02 | Guardian | I started implementation before the user said go. Paused it. The Sonnet draft (900 lines) is parked outside the project | The user wants the setup confirmed first |
| 2026-12-02 | Guardian | The SPEC now treats the reference Lua as intent, not a template. Only the pill visuals, the letters and being lightweight are fixed | User instruction |
| 2026-12-02 | Guardian | Added effort levels per helper and an Opus-low reviewer. Decided not to use the local Gemma 4 12B by default | Saves tokens and RAM |
| 2026-12-02 | Guardian (new chat) | Relay: gemini gets --skip-trust; codex gets -m (default gpt-5.5, per-task `codex-model:`). Replaced atomically so the running relay isn't corrupted | Handoff step 1 |
| 2026-12-02 | Guardian | Code review of engine/monitor/overlay against SPEC: no fatal logic bug found. Noted that parent keys only count as the first key after Option (SPEC allows any). Leaving it until diagnostics show it matters | Avoid guessing |
| 2026-12-02 | Guardian | build.sh signs with a stable self-signed "ExcelKeyTips Local Signing" cert (created once) instead of ad-hoc | A stale TCC entry after ad-hoc rebuilds is the prime suspect; this stops it recurring |
| 2026-12-02 | Guardian → copilot | Diagnostics recorder + tap status line (SPEC §7), brief 002 | Third-party first; guardian reviews the diff vs .snapshots/pre-diag |
| 2026-12-02 | Guardian | Reviewed copilot diff 002 (+351/−23): accepted. Behaviour unchanged, logging only. Changed String(format:%d) to interpolation | Diff review |
| 2026-12-02 | Guardian | build.sh install runs `tccutil reset Accessibility` only when the designated requirement changes | Clears the stale entry exactly once; later rebuilds keep the grant |
| 2026-12-02 | User | Tips ONLY after a native KeyTip key sequence, never for mouse-opened dropdowns. Guardian removed the scan-on-Excel-activation path | User decision |
| 2026-12-02 | User | Pressing a tip letter must click, not just highlight. Guardian: AXPress, then a verified centre-click if the dropdown is still open after 0.2 s | User bug report |
| 2026-12-02 | Guardian | AX messaging timeout 0.25 s → 1.0 s; activation retries extended to 1.5 s | Excel answers AX slowly while a dropdown animates; a likely reason tips never appeared (unconfirmed until a recording) |
| 2026-12-02 | User | Review rule: reviewer must be stronger or from a different company. Guardian is the top model/effort and writes code only when cheaper or better. Roles table rewritten | User decision |
| 2026-12-02 | User | User does all in-Excel testing; no screenshots or computer use | Token cost |
| 2026-12-02 | User | No more Terminal: wants a one-click in-app update | User request |
| 2026-12-02 | Guardian | Updater = rebuild from the project folder via build.sh (same local cert, so the Accessibility grant survives). No GitHub/CI: a CI build can't use the local cert, and keeping the grant matters more | Design call |
| 2026-12-02 | Guardian | The relay was not running, so briefs 003/004 went to the Claude `implementer` (Sonnet) on staged copies. Guardian (Opus, stronger) reviewed the diff: accepted | Routing fallback |
| 2026-12-02 | Guardian | Auto-diagnostics on by default during the dev phase: a failed KeyTip attempt writes diagnostics/diag-auto-*.txt with no user action | User does feel-testing only; no recording had been captured |
| 2026-12-02 | Guardian | ROOT CAUSE (from diag-auto): the keyboard chain works; the scan found no container. Excel now uses native AXMenu/AXMenuItem dropdowns, and the BFS spent its 800-element budget on the menu bar. Fix: skip the menu bar and closed menus, accept AXMenu/AXMenuItem, prefer a menu over a group. Guardian wrote it (≈20 lines, data-driven) | Cheaper than a brief; the cause is exact |
| 2026-12-02 | User | Pill grey = Excel's own KeyTip grey, sampled from screenshot: RGB 116,116,116 (was 102) | Exact match |
| 2026-12-02 | User | Near-zero CPU unless engaged; tips must appear instantly | Requirement → SPEC §9 |
| 2026-12-02 | Guardian | Perf audit: lag = BFS retries before the menu exists + ~5 AX IPCs per row. Fix: kAXMenuOpened observer (direct menu, no BFS), batched attribute reads, one overlay window, idle tap fast path, mouse via a passive monitor only while engaged, no polling for menus, no sleep on the scan queue, lazy diagnostics | Audit by guardian; implementation → implementer (Sonnet), guardian reviews |
| 2026-12-02 | Guardian | Reviewed the perf diff (AX batch reads, AXWatcher, idle fast path, passive mouse monitor, single overlay, lazy diagnostics): accepted, plus one tweak (displayIfNeeded before orderFront) | Diff review; Opus > Sonnet author |
| 2026-12-02 | User | Wants to watch everything live; the control room is the project overview. Guardian made it database-backed (live feed via onSnapshot) and updated the guardian command | User request |
| 2026-12-02 | Guardian | The update password came from codesign using the login keychain. Now a dedicated signing keychain (random password in .signing/, unlocked by build.sh) plus the partition list, so no prompts. New cert "ExcelKeyTips Auto Signing" means one more Accessibility grant. Builds only the native arch (about 2× faster) | User: no password on update |
