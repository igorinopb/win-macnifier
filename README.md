# win-macnifier

Make Windows 11 *work* like macOS: Cmd-style shortcuts, a Spotlight-like launcher, Quick Look, clipboard
history on a Mac-like key, and a small control panel to switch each feature on or off.

The focus is behaviour, not looks: no heavy themes or visual mods that slow Windows down.

## Install

1. Download this repository (green **Code** button > **Download ZIP**) and extract it, or `git clone` it.
2. Double-click `Install.cmd`.
3. The installer scans Windows first. It shows every component with a checkbox:
   - components that are already installed are marked as such and start unchecked;
   - possible conflicts (other key remappers, other AutoHotkey scripts at startup, other clipboard managers)
     are listed so you can decide what to do before installing.
4. Click **Install**. The same window can later remove what it installed (it never removes tools that were
   already on your PC before).

Requirements: Windows 11 (Windows 10 may work), Windows PowerShell 5.1 (built in) and
[winget](https://learn.microsoft.com/windows/package-manager/winget/) (App Installer, built into current Windows).

## Components

| Component | Provided by | What it does |
|---|---|---|
| PowerToys | Microsoft (MIT), installed with winget | Command Palette (Spotlight), Peek (Quick Look), FancyZones |
| AutoHotkey v2 | AutoHotkey (GPL-2.0), installed with winget | Runs the win-macnifier shortcut script and control panel |
| Mac-style shortcuts | win-macnifier (MIT) | Win works like Cmd, Alt like Option (see below). Starts with Windows |
| Windhawk | Ramen Software (GPL-3.0), installed with winget | Optional mods, e.g. window buttons on the left |

### Mac-style shortcuts

An AutoHotkey v2 script ([`shortcuts/`](shortcuts)) with these defaults. The full list, with every key, is
[`shortcuts/shortcuts.ini`](shortcuts/shortcuts.ini).

| Keys | Does | Keys | Does |
|---|---|---|---|
| Win+C / X / V | Copy / cut / paste | Win+Shift+V | Windows clipboard history |
| Win+Z / Win+Shift+Z | Undo / redo | Win+A, F, B | Select all, find, bold |
| Win+N, O, S, P | New, open, save, print | Win+T / W / Shift+T | New tab / close / reopen tab |
| Win+R / Win+Shift+R | Reload / reload without cache | Win+- / = / 0 | Zoom out / in / reset |
| Win+Q | Quit app | Win+M | Minimize window |
| Win+Tab | Switch apps (hold Win) | Win+Space | Search (PowerToys Command Palette) |
| Win+Left / Right | Line start / end | Win+Up / Down | Document start / end |
| Win+Backspace | Delete to line start | Alt+Left / Right | Previous / next word |
| Alt+Backspace / Delete | Delete word | Shift with any of these | Select instead of move |

Each shortcut can be turned off: right-click the pear icon in the tray > **Edit my choices**, and set its id
to `0` under `[enabled]` (the control panel will do this with a switch). Windows-reserved keys such as Win+L
are not changed.

If PowerToys Keyboard Manager already remaps the same keys, the installer offers to turn those remaps off
(only the overlapping ones; a backup is kept and **Remove...** restores it).

Third-party tools are downloaded from their official winget packages; no third-party code is copied into
this repository. Everything in this repository is original code under the MIT license.

## Roadmap

1. Installer with pre-install scan and component checklist. *(done)*
2. Cmd-style shortcuts (Win key acts like Cmd) and Win+V clipboard paste / history. *(done)*
3. Control panel: an on/off switch and a "start with Windows" option per feature, showing which tool
   provides it, with a shortcut to the tool's own settings when the switch lives there.
4. PowerToys setup (Spotlight, Quick Look, window snapping) and small original apps (shortcut cheat sheet,
   screenshot tool).

## Status

Early work in progress. Written and reviewed without a Windows machine in the loop; please report problems
in the issues.

## License

MIT, see [LICENSE](LICENSE).
