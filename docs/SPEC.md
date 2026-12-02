# ExcelKeyTips — Behaviour Spec (contract)

A native macOS menu-bar app that adds Windows-style KeyTips to Microsoft Excel's
ribbon dropdowns, with no Hammerspoon needed.

**How to read the reference code:** `docs/reference/init.lua` shows the *outcome* the user wants.
It is not a template. Treat these as fixed: the look of the pills (§4), being lightweight (§1), and the
menus covered along with their letters (§2). Everything else (architecture, detection strategy,
timing, state handling) can be redesigned when there is a better way. Record those decisions in `docs/AGENT_LOG.md`.
§3 describes how the reference behaves, as a baseline to meet or beat.

Target: macOS 13+, Apple Silicon + Intel, Swift 5.9+, AppKit only, no dependencies.
Bundle id: `com.jacber01.ExcelKeyTips`. Excel bundle id: `com.microsoft.Excel`.

## 1. Lightweight rules (hard requirements)
- `LSUIElement` app: no Dock icon, just a menu-bar item.
- While Excel is **not** frontmost there is no event tap, no timers and no AX calls. The app only
  listens to `NSWorkspace.didActivateApplicationNotification`,
  `didDeactivateApplicationNotification` and `didTerminateApplicationNotification`.
- There is ONE CGEvent tap (`.cgSessionEventTap`, `.headInsertEventTap`, `.defaultTap`)
  for `keyDown | flagsChanged | leftMouseDown`. It's created when Excel activates and is disabled and
  invalidated when Excel deactivates or quits. It's re-enabled on `.tapDisabledByTimeout` /
  `.tapDisabledByUserInput`.
- The tap callback must return fast. AX scans are deferred with `DispatchQueue.main.asyncAfter`.
- The tap swallows a key (returns nil) in **only one case**: a letter that matches a visible tip.
- AX: `AXUIElementSetMessagingTimeout(appElement, 0.25)`. The root element is cached for 2 s.
  The BFS cap is 800 elements and the collect depth cap is 4 (same as the Lua code).
- The tip windows are pooled and reused, not created on every show.

## 2. Key maps (Standard layout = `init.lua`)
The letter assignments in `docs/reference/init.lua` lines 10–71 are what the user expects to press. Keep them.
How triggers and contexts are detected is up to the implementation.
The **American** layout differs only in `BORDERS` (see `docs/reference/init-american.lua`, line 11):
`O=Bottom, P=Top, L=Left, R=Right, N=No, A=All, S=Outside, T=Thick Box, M=More,
B=Bottom Double, H=Thick Bottom, D=Top and Bottom, C=Top and Thick Bottom,
U=Top and Double Bottom, G=Draw Border Grid, E=Erase Border`.
The user selects the layout from the menu (UserDefaults key `bordersLayout`: `standard`|`american`).

Label matching is the same as `labelMatches` / `anyLabelMatches`: a case-insensitive substring match,
plus the INSERT/DELETE special case for "S", which skips any label containing "rows" or "columns".
The label comes from the first non-empty value of: AXTitle, AXDescription, AXHelp, or AXValue (if it's a string).

## 3. Reference behaviour (baseline from the Lua code; meet or beat it, the names are suggestions)
State: `scanWindowActive`, `tipsActive`, `items: [Character: (AXUIElement, CGRect)]`,
`activeContainer`, `keySeqBuffer` (last ≤2 chars), `lastKeyTs`, `lastParentKey`,
`lastParentTs`, `lastAltDownTs`, `altIsDown`, `disableWParent`.
Timeouts: SEQ_TIMEOUT 1.5 s, CHAIN_TIMEOUT 3.0 s, scan window 8 s, activation delay 0.03 s,
container-gone check every 0.2 s with a 0.6 s grace period.

Characters come from `NSEvent(cgEvent:)?.charactersIgnoringModifiers?.lowercased()` so that
Option doesn't turn letters into symbols, and non-US keyboard layouts still work.

**flagsChanged**: if Option is down, set `altIsDown`, `lastAltDownTs = now`. If tips are active, clear them.
Otherwise start (or restart) the scan window. If Option is up, set `altIsDown = false` and `disableWParent = false`.

**leftMouseDown**: cancel the scan window (this also clears the tips). Pass the event through.

**keyDown** (Excel is frontmost):
1. Esc: cancel the scan window and clear the tips. Pass through.
2. If tips are active:
   - Return, Enter, Tab, the arrow keys, Delete or Forward Delete: clear the tips and cancel the scan window. Pass through.
   - If the letter is in `items`: perform `AXPress` on that element, clear the tips, cancel the scan window, and **swallow** the key. If the dropdown is still open 0.2 s later (Excel only highlighted the item), click the item's centre, but only if the element under that point is the item. The user must never have to press Enter. (User decision 2026-12-02.)
   - Any other key: clear the tips, start the scan window, then fall through to step 3 with the same key (this way nested keytips keep working). Pass through.
3. If the scan window is active and the key is a single char:
   - Parent tracking: if the char is in PARENT_KEYS and not (`disableWParent` and the char is "w"),
     set `lastParentKey`, `lastParentTs`, and `disableWParent = (char == "a")`.
   - Sequence: if `now - lastKeyTs > SEQ_TIMEOUT`, reset the buffer. Append the char and keep the last 2 chars.
     Look up candidates in TRIGGER_CONTEXTS for the 2-char buffer, then for the last char.
     Keep a candidate only if its chain is valid: the parent matches `lastParentKey`, it's within CHAIN_TIMEOUT
     of `lastParentTs`, and (`altIsDown` or it's within CHAIN_TIMEOUT of `lastAltDownTs`).
     If any candidate is valid, schedule `activateKeytips(valid)` after 0.03 s (cancelling any pending one)
     and clear the buffer.
4. Pass through.

**activateKeytips(requests?)**: this runs only if the app is enabled, Excel is frontmost and the scan window is active.
Clear the old tips. For each requested context (or every context if none were given), find the container: BFS from the
app element for an `AXGroup` with ≥ minButtons visible `AXMenuButton` children, at least 1 of which
has a label matching the map. Collect the items: DFS to depth 4, taking visible AXMenuButtons with non-empty
labels, and the first letter whose pattern matches wins (each letter is used once). Stop at the first
context that has items. Show one tip per item and set `tipsActive`. Start the 0.2 s container-gone check
(the container counts as gone when reading its AXRole fails).

**Excel activated**: install the tap. Nothing else: tips appear ONLY after a native KeyTip key sequence (Option → parent → trigger). A dropdown opened with the mouse never gets tips (mouse-down also cancels the scan window). (User decision 2026-12-02.)
**Excel deactivated / terminated**: remove the tap, cancel the scan window, and drop the AX cache.
(Unlike the Lua code, termination does NOT hard-disable the app; it just idles until Excel comes back.)

## 4. Tip visuals (must match the Lua code)
- The window is 18×20 pt, borderless, non-activating `NSPanel`, with a clear background, no shadow,
  `ignoresMouseEvents = true`, level `CGWindowLevelForKey(.overlayWindow)`, and
  collection behaviour `[.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`.
- Inside it is a filled rounded rect covering the whole bounds, radius 6, color sRGB(116/255, 116/255, 116/255, 1) — sampled from Excel's own KeyTip pill (user decision 2026-12-02; was 0.4).
- The letter is uppercase, white, system font 13 pt regular, centered horizontally, and the baseline
  matches the Lua code (the text frame is offset 2 pt down from the top).
- Position (in AX top-left global coordinates): `x = f.x + floor((f.w-18)/2)`,
  `y = f.y + max(0, floor((f.h-20)/2))`, clamped to the screen containing the frame
  (2 pt margin). Convert to Cocoa coordinates: `cocoaY = primaryScreenHeight - y - 20`, where the
  primary screen is `NSScreen.screens[0]`.

## 5. Menu-bar UI (new)
The icon is the SF Symbol `keyboard.badge.ellipsis` (falls back to `keyboard`) and is a template image.
The menu has these items:
- `Enabled`: a checkmark toggle (UserDefaults `enabled`, default true).
- `Borders Layout ▸ Standard / American`: radio items.
- `Launch at Login`: a toggle using `SMAppService.mainApp`.
- A separator.
- An accessibility status item: "✓ Accessibility granted", or "Grant Accessibility Access…", which
  calls `AXIsProcessTrustedWithOptions` with the prompt option and opens
  `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`.
  While permission is missing, poll `AXIsProcessTrusted()` every 2 s and stop polling once it's granted.
- `About ExcelKeyTips`, then `Quit`.

## 6. Files
`main.swift`, `AppDelegate.swift` (menu), `ExcelMonitor.swift` (workspace notifications +
event tap lifecycle), `KeyTipEngine.swift` (state machine), `KeyMaps.swift`,
`AX.swift` (helpers), `TipOverlay.swift` (pooled panels).

## 7. Diagnostics (added 2026-12-02)
- Menu shows a disabled status line: `Event tap: active` / `Event tap: off (Excel not frontmost)` / `Event tap: off (disabled)` / `Event tap: FAILED — Accessibility not effective`.
- Menu `Diagnostics ▸ Record Next Attempt (30 s)` arms a recorder; while recording the item reads `Stop Recording & Save`. `Diagnostics ▸ Reveal Diagnostics Folder` opens the folder in Finder.
- Recording writes a plain-text file `diag-YYYYMMDD-HHMMSS.txt` to the folder named by Info.plist key `EKTDiagnosticsDir` (set by build.sh to the project's `diagnostics/`), falling back to `~/Library/Logs/ExcelKeyTips/`.
- Header: date, app version, macOS version, bundle path, AXIsProcessTrusted, CGPreflightListenEventAccess, CGPreflightPostEventAccess, enabled, layout, Excel running/frontmost/pid, tap state.
- Body: timestamped (ms since arm) lines for every keyDown/flagsChanged seen by the tap, tap create/remove/disable events, scan-window start/stop, parent/trigger/chain decisions, every activateKeytips call and its guard outcome, every scan result (per context: container found?, labels, letters), tips shown, presses.
- One AX dump of Excel (BFS, ≤800 elements, role/subrole/label/frame, indented) ~0.8 s after the first trigger match (or on stop if none happened).
- Zero cost when not recording (no file I/O, no string building).

### 7b. Automatic diagnostics (added 2026-12-02, dev phase)
- Menu `Diagnostics ▸ Auto-Save Failed Attempts` (checkmark, UserDefaults `autoDiag`, default ON).
- `diagnostics/status.txt` is overwritten at launch, on every Excel activation/deactivation and on every tap-state change, with the same header lines as a recording. One tiny write; nothing else when idle.
- While Excel is frontmost and no manual recording runs, Option-down starts a silent auto-session (same logging as a recording). Outcome: tips shown → discard; scan window ends with no trigger match → discard; a trigger matched but no tips were shown within 2.0 s of the match → write `diag-auto-YYYYMMDD-HHMMSS.txt` (with the 0.8 s AX dump). At most 5 auto files per app launch.

## 8. In-app updates (added 2026-12-02; user: "no more Terminal")
- build.sh writes into the built Info.plist: `EKTProjectDir` (project path), `EKTSourceHash` (output of `tools/source-hash.sh`), `EKTBuildDate`.
- `tools/source-hash.sh` prints one SHA-1 over the sorted contents of Sources/**, Resources/**, build.sh and tools/source-hash.sh.
- The app runs the same script (in a background Process) to decide whether an update is available. Menu: `Check for Updates…` always; when the menu opens (at most once per 60 s) a check runs and, if the hash differs, a top item `Update Available — Install` appears.
- Install: confirm in an NSAlert, show a small floating "Updating ExcelKeyTips…" panel with a spinner, run `/bin/bash build.sh install` in the project folder with stdout/stderr redirected to a FILE `diagnostics/update.log` (no pipes: the script kills and relaunches the app and the child must survive). On a non-zero exit (the app is still alive) show "Update failed" with a button that opens update.log.
- About panel shows the build date.

### 3b. Container detection, current Excel (added 2026-12-02, from diag-auto recordings)
Excel 16.x on macOS 27 renders ribbon dropdowns as native menus: AXMenuButton "Borders" → AXMenu (visible frame) → AXMenuItem "Bottom Border" …
The BFS skips the AXMenuBar subtree (≈500 hidden app-menu items that exhausted the 800-element budget) and closed AXMenus (zero-size frame).
Containers: a visible AXMenu, or (older style) an AXGroup, whose AXMenuItem/AXMenuButton children satisfy minButtons + ≥1 label match. A matching AXMenu always wins; a matching AXGroup is only a fallback.
Items: AXMenuItem or AXMenuButton. Tip position is unchanged (the Lua formula, centred on the item frame).

## 9. Performance & latency contract (user decision 2026-12-02: "lightweight when not in use; tips instant")
- Excel not frontmost: no event tap, no AX observer, no mouse monitor, no timers. Only NSWorkspace notifications.
- Excel frontmost, idle (no scan window, no tips): one ACTIVE CGEventTap for keyDown + flagsChanged only (no mouse events). Its callback returns immediately unless the engine is engaged (scan window active or tips shown): no NSEvent creation, no logging, no allocation, except Option transitions in flagsChanged. One AXObserver (menu opened/closed) on Excel, which is passive.
- Mouse: a passive NSEvent global monitor for left/right mouse-down, installed only while engaged and removed when disengaged. A click cancels the scan window.
- Instant tips: on kAXMenuOpenedNotification, if a valid trigger is pending (scan window active, a trigger matched less than 1.5 s ago, no tips), collect items directly from the notified AXMenu. No BFS. The BFS retries stay as a fallback (older gallery style or a missed notification).
- Attribute reads: one AXUIElementCopyMultipleAttributeValues per element (role, title, description, help, value, position, size).
- Tips lifetime: for AXMenu containers, clear on kAXMenuClosedNotification (plus a 1 s safety liveness check and maxTipLifetime). For AXGroup containers, keep the 0.2 s liveness poll.
- Overlay: one pre-created borderless non-activating panel (same flags as §4) covering the union of the tip rects, drawing every pill in one view; ordered out when hidden. Pill geometry and look exactly as §4.
- Letter press: no Thread.sleep; the click-fallback check is scheduled with asyncAfter.
- Diagnostics: auto-sessions don't build the header until they save; status.txt is written at launch and when the tap state becomes .failed only.
- The Excel AX app element is cached per Excel pid (no 2 s expiry) and dropped on deactivate/terminate.

### 7c. Diagnostics are hidden by default (user decision 2026-12-02)
Auto-save is OFF by default (`autoDiag` false), so no auto-sessions run and status.txt is not written. The Diagnostics submenu and the tap status line are shown only when Option is held while opening the menu (the status line also shows on its own when the tap has FAILED). A manual recording runs only when started from that hidden menu.
