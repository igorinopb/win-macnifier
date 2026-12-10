# Project dossier

Last updated: 2026-12-10

Short handoff for contributors and coding agents. Read `CLAUDE.md` first.

## Goal
Make Windows behave like macOS (shortcuts, launcher, Quick Look, clipboard, control panel) with free,
open-source tools and original code. Functional changes only; no heavy theming.

## Decisions
- 2026-12-09 Installer is `Install.cmd`, which opens a Windows PowerShell 5.1 window. No `.exe`:
  unsigned executables trip SmartScreen and antivirus, and a script can be read by anyone.
- 2026-12-09 The installer scans first: installed components are shown and unchecked; conflicts are listed.
  Uninstall only removes what the installer itself installed (tracked in `%LOCALAPPDATA%\win-macnifier`).
- 2026-12-10 Third-party tools (PowerToys, AutoHotkey, Windhawk) are installed with winget and kept as
  dependencies; nothing of theirs is copied. Our own features are written from scratch (MIT).
- 2026-12-10 All windows use a macOS-like dark look: WPF from PowerShell, shared `ui/Theme.xaml` and
  `ui/Glass.ps1` (acrylic backdrop on Windows 11 22H2+, solid dark fallback, traffic-light buttons on the left,
  glass cards, macOS-style checkboxes). True Liquid Glass is macOS-only; this approximates it. Keep shapes
  simple: no glyphs inside glass buttons.
- 2026-12-10 App icon: an original pear drawing with a bite (`assets/icon.svg`, rendered to `icon.ico` /
  `icon-256.png`), drawn from scratch, no third-party art. The owner chose the bite knowing the trademark risk
  (Apple challenged a pear logo in 2020, Prepear); revisit if the project is ever challenged.
- 2026-12-10 Installer fixes for conflicts are opt-in checkboxes: only PowerToys remaps on the same keys as
  ours are removed (others kept), startup AutoHotkey scripts are moved to a backup, and Remove... restores both.
- 2026-12-09 No personal data anywhere in the repo (see `CLAUDE.md`).
- 2026-12-10 Cmd-style shortcuts live in one AutoHotkey v2 script (not PowerToys Keyboard Manager): one source
  of truth, no remap loops, per-shortcut switches in the control panel. PowerToys stays for its other modules.

## Layout
- `Install.cmd`: entry point.
- `shortcuts/`: `win-macnifier-shortcuts.ahk` (AutoHotkey v2) reads `shortcuts.ini` (defaults, with PowerToys-style
  `vk` codes) and `%APPDATA%\win-macnifier\shortcuts.ini` `[enabled]` (user on/off, reloads on change).
  Installed to `%LOCALAPPDATA%\win-macnifier\app`, started from a Startup-folder shortcut.
- `installer/Components.ps1`: components, scan, conflicts, install/remove/fix/restore logic (no UI).
- `tests/Test-Components.ps1`: logic tests on temporary files (CI).
- `ui/`: shared theme and window helpers. `assets/`: app icon.
- `installer/SetupWindow.xaml`: installer layout. `installer/Setup.ps1`: scan, checklist, install and uninstall. `-ScanOnly` prints the scan and changes nothing.
- `.github/workflows/check.yml`: parses every PowerShell script, loads the XAML, runs the scan and
  uploads a screenshot of the installer window (artifact `installer-screenshot`).

## Next
Roadmap in `README.md`. Step 3: control panel (WPF like the installer, not AutoHotkey: AHK cannot draw the
macOS look). The shortcuts script already reloads when the user file changes, so the panel only edits that file.
