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

The app lives in the menu bar (a keyboard icon) and does nothing until Excel is the frontmost app. Its menu is kept short: **Enabled**, **Settings…** (⌘,), **About** and **Quit**. Everything else is in Settings.

## Requirements

- macOS 13 or later, Apple silicon or Intel
- Microsoft Excel 365 / 2024 for Mac, **with the interface in English** (items are matched by their English labels)
- **KeyTips turned on in Excel:** Excel ▸ Settings ▸ Accessibility

## Use

Open a dropdown with Excel's own KeyTips. A pill appears on every item; press its letter. Menus you open with the mouse are left alone.

The keys follow Excel for Windows: where Windows uses Alt, press Option. Letters that open a submenu (Conditional Formatting ▸ Highlight Cells Rules, Format ▸ Hide & Unhide, …) show the submenu's letters next.

| Tab | Keys | Dropdown |
|---|---|---|
| Home | ⌥ H B | Borders |
| | ⌥ H O · ⌥ H O U | Format · Hide & Unhide |
| | ⌥ H I · ⌥ H D | Insert · Delete |
| | ⌥ H V · ⌥ H C | Paste options · Copy |
| | ⌥ H 3 · ⌥ H H · ⌥ H F C | Underline · Fill Color · Font Color |
| | ⌥ H W · ⌥ H M · ⌥ H F Q | Wrap Text · Merge & Center · Orientation |
| | ⌥ H N · ⌥ H A N | Number Format · Accounting |
| | ⌥ H L (H, T, D, S, I, C) | Conditional Formatting and its submenus |
| | ⌥ H T · ⌥ H J | Format as Table · Cell Styles |
| | ⌥ H U · ⌥ H F I · ⌥ H E | AutoSum · Fill · Clear |
| | ⌥ H S · ⌥ H F D | Sort & Filter · Find & Select |
| Insert | ⌥ N P (I, O) · ⌥ N F F · ⌥ N F P | Pictures · Forms · From Picture |
| | ⌥ N S 3 · ⌥ N M 1 · ⌥ N S C | 3D Models · SmartArt · Screenshot |
| | ⌥ N Z K · ⌥ N E | Sparklines · Equation |
| Page Layout | ⌥ P T H · ⌥ P T C · ⌥ P T F | Themes · Colors · Fonts |
| | ⌥ P M · ⌥ P O · ⌥ P S Z | Margins · Orientation · Size |
| | ⌥ P R · ⌥ P B · ⌥ P W · ⌥ P H | Print Area · Breaks · Width · Height |
| Formulas | ⌥ M U · ⌥ M R/I/L/T/E/O/G · ⌥ M Q | AutoSum · function lists · More Functions |
| | ⌥ M M · ⌥ M S · ⌥ M A | Define Name · Use in Formula · Remove Arrows |
| | ⌥ M K · ⌥ M X | Error Checking · Calculation Options |
| Data | ⌥ A P N · ⌥ A F 1 · ⌥ A R | Get Data · Data from Picture · Refresh |
| | ⌥ A V · ⌥ A W | Data Validation · What‑If Analysis |
| | ⌥ A G · ⌥ A U | Group · Ungroup |
| Review | ⌥ R T | Notes |
| View | ⌥ W F · ⌥ W V C · ⌥ W M | Freeze Panes · Focus Cell · Macros |

**Narrow windows.** When the Excel window is too narrow, the ribbon folds groups such as Font into a single button, and the dropdown opens inside a small popover. After you pick an item, ExcelKeyTips closes that popover too. This works whether you pick with a letter or with the arrow keys and Return, as long as the dropdown was opened with KeyTips.

The Borders letters come in two layouts: **Standard** (the default) and **Windows** (the letters Excel for Windows uses). Switch under **Settings ▸ KeyTips ▸ Borders layout**. The full letter list is under **Settings ▸ Setup & Shortcuts…**.

### fn keys in Excel

Excel shortcuts such as F2 (edit cell) and F4 (repeat, absolute reference) need the standard function keys, but on a Mac the top row usually controls brightness and volume. Turn on **Settings ▸ Function Keys ▸ Swap fn Keys in Excel**, and while Excel is the frontmost app the top row does the opposite of your System Settings choice: press F2 without fn to edit a cell, and fn + F2 for the media key. As soon as you switch to another app, your own setting is back. It is off by default.

## Updates

Use **Settings ▸ Updates ▸ Check for Updates…**. When a newer release exists, **Update Available — Install** also appears at the top of the menu. The app downloads the official release, verifies its checksum and its signature, installs it and restarts itself. Your Accessibility permission is kept across updates.

### Beta updates

Want new features before everyone else? Turn on **Settings ▸ Updates ▸ Receive Beta Updates**. From then on, Check for Updates also offers beta versions, and they install the same way as regular updates. Turn it off again to go back to regular releases only; you keep the version you have until a newer regular release comes out.

While beta updates are on, the menu bar menu shows **Install Version**, which lists every signed release, betas included, with a tick next to the one you are running. Pick any of them to install it. Versions from before updates were signed are not listed.

The app installs only releases signed with the project's key. If a release is missing its signature or the signature does not match, the app says so and installs nothing.

## Privacy

- No telemetry, no accounts. The only network traffic is the update check against this repository's GitHub Releases, which runs only when you open the menu (at most once a minute) or click Check for Updates.
- When Excel isn't the frontmost app, the app does nothing: no keyboard hook, no timers. (With Swap fn Keys in Excel on, it only listens for which app comes to the front.) Inside Excel, keystrokes pass straight through until you start a KeyTip sequence.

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
