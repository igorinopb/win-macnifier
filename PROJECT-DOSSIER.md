# Project dossier

Last updated: 2026-12-10

Short handoff for contributors and coding agents. Read `CLAUDE.md` first.

## Goal
Make Windows behave like macOS (shortcuts, launcher, Quick Look, clipboard, control panel) with free,
open-source tools and original code. Functional changes only; no heavy theming.

## Decisions
- 2026-12-09 Installer is `Install.cmd`, which opens a Windows PowerShell 5.1 WinForms window. No `.exe`:
  unsigned executables trip SmartScreen and antivirus, and a script can be read by anyone.
- 2026-12-09 The installer scans first: installed components are shown and unchecked; conflicts are listed.
  Uninstall only removes what the installer itself installed (tracked in `%LOCALAPPDATA%\win-macnifier`).
- 2026-12-10 Third-party tools (PowerToys, AutoHotkey, Windhawk) are installed with winget and kept as
  dependencies; nothing of theirs is copied. Our own features are written from scratch (MIT).
- 2026-12-09 No personal data anywhere in the repo (see `CLAUDE.md`).
- 2026-12-10 Cmd-style shortcuts live in one AutoHotkey v2 script (not PowerToys Keyboard Manager): one source
  of truth, no remap loops, per-shortcut switches in the control panel. PowerToys stays for its other modules.

## Layout
- `Install.cmd`: entry point.
- `installer/Setup.ps1`: scan, checklist, install and uninstall. `-ScanOnly` prints the scan and changes nothing.
- `.github/workflows/check.yml`: parses every PowerShell script and runs the scan on a Windows runner.

## Next
Roadmap in `README.md`. Step 2: the AutoHotkey shortcut script.
