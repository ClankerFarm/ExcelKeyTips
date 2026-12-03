# ExcelKeyTips

Windows‑style **KeyTips** for the dropdown menus in Microsoft Excel on macOS.

Excel for Mac can show KeyTips on the ribbon (Option → H → …), but once a dropdown such as **Borders** opens, its items have no letters, so you are back to the mouse or the arrow keys. ExcelKeyTips puts a small letter pill on each item, styled like Excel's own pills. Press the letter and that item is clicked.

> ExcelKeyTips is not affiliated with or endorsed by Microsoft. It is provided **as is, with no warranty**.

## Download

**[⬇ Download the latest ExcelKeyTips.dmg](https://github.com/ClankerFarm/ExcelKeyTips/releases/latest/download/ExcelKeyTips.dmg)**. All versions are on the [Releases](https://github.com/ClankerFarm/ExcelKeyTips/releases) page.

1. Open the DMG and drag **ExcelKeyTips** to **Applications**.
2. The app is not notarized by Apple, so the first launch is blocked. Open it once, then go to **System Settings ▸ Privacy & Security** and click **Open Anyway**.
   If macOS says the app "is damaged", that is the quarantine flag on a download that isn't notarized. Clear it once in Terminal with `xattr -dr com.apple.quarantine /Applications/ExcelKeyTips.app`.
3. Allow **Accessibility** when the setup window asks (System Settings ▸ Privacy & Security ▸ Accessibility). The app needs it to see Excel's menus and to press items.

The app lives in the menu bar (a keyboard icon) and does nothing until Excel is the frontmost app.

## Requirements

- macOS 13 or later, Apple silicon or Intel
- Microsoft Excel 365 / 2024 for Mac, **with the interface in English** (items are matched by their English labels)
- **KeyTips turned on in Excel:** Excel ▸ Settings ▸ Accessibility

## Use

Open a dropdown with Excel's own KeyTips. A pill appears on every item; press its letter. Menus you open with the mouse are left alone.

| Keys | Dropdown |
|---|---|
| ⌥ H B | Borders |
| ⌥ H O | Format (row height, column width, sheets) |
| ⌥ H I · ⌥ H D | Insert · Delete |
| ⌥ H M | Merge & Center |
| ⌥ H V · ⌥ H C | Paste options · Copy |
| ⌥ H U | AutoSum |
| ⌥ H E | Clear |
| ⌥ H S | Sort & Filter |
| ⌥ H F Q · ⌥ H F I · ⌥ H F D | Orientation · Fill · Find & Select |
| ⌥ W F | Freeze Panes |
| ⌥ A G · ⌥ A U · ⌥ A W | Group · Ungroup · What‑If Analysis |
| ⌥ N E | Equation |

The Borders letters come in two layouts: **Standard** (the default) and **Windows** (the letters Excel for Windows uses). Switch under menu bar icon ▸ Borders Layout. The full letter list is under **Setup & Shortcuts…**.

## Updates

Use menu bar icon ▸ **Check for Updates…**. When a newer release exists, **Update Available — Install** also appears at the top of the menu. The app downloads the official release, verifies its checksum, installs it and restarts itself. Your Accessibility permission is kept across updates.

### Beta updates

Want new features before everyone else? Turn on menu bar icon ▸ **Receive Beta Updates**. From then on, Check for Updates also offers beta versions, and they install the same way as regular updates. Turn it off again to go back to regular releases only; you keep the version you have until a newer regular release comes out.

While beta updates are on, menu bar icon ▸ **Install Version** lists every release, betas included, with a tick next to the one you are running. Pick any of them to install it.

## Privacy

- No telemetry, no accounts. The only network traffic is the update check against this repository's GitHub Releases, which runs only when you open the menu (at most once a minute) or click Check for Updates.
- When Excel isn't the frontmost app, the app does nothing: no keyboard hook, no timers. Inside Excel, keystrokes pass straight through until you start a KeyTip sequence.

## Feedback and security

Found a bug or have a request? Open an [issue](https://github.com/ClankerFarm/ExcelKeyTips/issues). Report security problems privately as described in [SECURITY.md](SECURITY.md).

## License

Copyright © 2026 ClankerFarm. ExcelKeyTips is licensed under [PolyForm Strict 1.0.0](LICENSE.md).

**You may**

- download, install and use the app for noncommercial purposes: personal use, or use by a noncommercial organization such as a school, charity or public body
- read the source code

**You may not**

- modify the app or its source code, or make new works based on it
- redistribute the app or its source code, changed or unchanged; share a link to the [Releases](https://github.com/ClankerFarm/ExcelKeyTips/releases) page instead
- use it for commercial purposes

[LICENSE.md](LICENSE.md) is the binding text; where this summary and the license differ, the license applies. For any other use, ask ClankerFarm for permission.

## Credits

Based on the original Hammerspoon script [jacber01/Excel-mac-keytips](https://github.com/jacber01/Excel-mac-keytips).
