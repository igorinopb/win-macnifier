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
| AutoHotkey v2 | AutoHotkey (GPL-2.0), installed with winget for all users | Runs the win-macnifier shortcut script |
| Mac-style shortcuts | win-macnifier (MIT) | Win works like Cmd, Alt like Option (see below). Starts with Windows |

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
| Alt+C / Alt+Shift+C | Type c / C with cedilla (like Option+C) | Win+Shift+S | Your own screenshot app (off by default) |

Win+Shift+S is off by default because it replaces the Windows Snipping Tool shortcut: when on, it sends
Alt+Shift+S, so set your screenshot app to that key. Windows-reserved keys such as Win+L are not changed.

**Your own choices** live in `%APPDATA%\win-macnifier\shortcuts.ini`, which win-macnifier never overwrites
(right-click the pear icon in the tray > **Edit my shortcuts**). The script reloads by itself when you save it.
Turn shortcuts on or off by id, change a default one by giving a section with its id, or add your own with
the same fields as [`shortcuts/shortcuts.ini`](shortcuts/shortcuts.ini). Put comments on their own lines.

```ini
[enabled]
; turn a default shortcut off, and an optional one on
zoom-in=0
screenshot-app=1

; your own: Win+Shift+E types a text, only in Outlook
[my-signature]
hotkey=$#+e
action=text
text=Kind regards
app=outlook.exe
```

**All shortcuts in one place.** If PowerToys Keyboard Manager has remaps, the installer offers to move them
into win-macnifier: on keys where win-macnifier has a Mac-style shortcut, that shortcut takes over; the others
become your own entries in the file above (app-specific remaps, text, and single-key remaps included). Remaps
that start a program or open a link, two-step chords and remapped modifier keys stay in PowerToys. When none
are left, Keyboard Manager is switched off. A backup is kept, and **Remove...** puts everything back.

**Administrator windows.** Windows does not let normal programs send keys to windows that run as
administrator (Task Manager, Registry Editor, some installers). AutoHotkey installed for all users has a
"UI Access" build that may, so the installer installs AutoHotkey that way and starts the shortcuts with it.
If AutoHotkey is only installed for your user, the installer offers to add the all-users installation.

Third-party tools are downloaded from their official winget packages; no third-party code is copied into
this repository. Everything in this repository is original code under the MIT license.

## Roadmap

1. Installer with pre-install scan and component checklist. *(done)*
2. Cmd-style shortcuts (Win key acts like Cmd), Win+V clipboard paste / history, and PowerToys remaps moved
   into one place. *(done)*
3. Control panel: an on/off switch and a "start with Windows" option per feature, showing which tool
   provides it, with a shortcut to the tool's own settings when the switch lives there.
4. PowerToys setup (Spotlight, Quick Look, window snapping) and small original apps (shortcut cheat sheet,
   screenshot tool).

## Status

Early work in progress. Written and reviewed without a Windows machine in the loop; please report problems
in the issues.

## License

MIT, see [LICENSE](LICENSE).

## Versions and releases

- The version is in `VERSION` (`MAJOR.MINOR.PATCH`); `CHANGELOG.md` lists what changed in each version.
- Every push to `dev` builds `Win-Macnifier.zip` (one `.exe` inside) and refreshes the moving pre-release `dev-latest`.
- When `VERSION` is bumped and the build runs, a numbered release `vX.Y.Z` is created once and kept as history,
  with its changelog section as release notes.

## Getting the installer without a SmartScreen warning

The `.exe` is not code-signed yet, so Windows SmartScreen blocks it when it comes from a browser download. The
one-line command below avoids that, because files downloaded by PowerShell carry no web-download mark. Paste it
into PowerShell (no administrator needed):

```
irm https://raw.githubusercontent.com/igorinopb/win-macnifier/dev/get.ps1 | iex
```

Free code signing for open-source projects (SignPath Foundation) is planned; see `PROJECT-DOSSIER.md`.
