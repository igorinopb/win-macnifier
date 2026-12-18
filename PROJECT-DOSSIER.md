# Project dossier

Last updated: 2026-12-16

Short handoff for contributors and coding agents. Read `CLAUDE.md` first.

## Goal
Make Windows behave like macOS (shortcuts, launcher, Quick Look, clipboard, control panel) with free,
open-source tools and original code. Functional changes only; no heavy theming.

## Decisions
- 2026-12-09 Installer is `Install.cmd`, which opens a Windows PowerShell 5.1 window. No `.exe`:
  unsigned executables trip SmartScreen and antivirus, and a script can be read by anyone.
- 2026-12-09 The installer scans first: installed components are shown and unchecked; conflicts are listed.
  Uninstall only removes what the installer itself installed (tracked in `%LOCALAPPDATA%\win-macnifier`).
- 2026-12-10 Third-party tools (PowerToys, AutoHotkey) are installed with winget and kept as
  dependencies; nothing of theirs is copied. Our own features are written from scratch (MIT).
- 2026-12-10 All windows use a macOS-like dark look: WPF from PowerShell, shared `ui/Theme.xaml` and
  `ui/Glass.ps1` (acrylic backdrop on Windows 11 22H2+, solid dark fallback, traffic-light buttons on the left,
  glass cards, macOS-style checkboxes). True Liquid Glass is macOS-only; this approximates it. Keep shapes
  simple: no glyphs inside glass buttons.
- 2026-12-10 App icon: an original pear drawing with a bite (`assets/icon.svg`, rendered to `icon.ico` /
  `icon-256.png`), drawn from scratch, no third-party art. The owner chose the bite knowing the trademark risk
  (Apple challenged a pear logo in 2020, Prepear); revisit if the project is ever challenged.
- 2026-12-10 Installer fixes for conflicts are opt-in checkboxes (checked by default); startup AutoHotkey
  scripts are moved to a backup, and Remove... restores every fix.
- 2026-12-09 No personal data anywhere in the repo (see `CLAUDE.md`).
- 2026-12-10 Cmd-style shortcuts live in one AutoHotkey v2 script (not PowerToys Keyboard Manager): one source
  of truth, no remap loops, per-shortcut switches in the control panel. PowerToys stays for its other modules.
- 2026-12-10 All remaps in one place: the installer moves PowerToys Keyboard Manager remaps into the user's
  file (same keys as a default: the Mac-style default takes over; others become personal sections, app-specific
  and text ones included). Program/URL launchers, two-step chords and modifier-key remaps stay in PowerToys.
  Keyboard Manager is switched off when nothing is left. Backup + manifest in `backup\powertoys`; Remove...
  restores the files and takes the moved entries out of the user's file. PowerToys codes: 260 = "Win",
  256 = "Disable".
- 2026-12-10 AutoHotkey is installed for all users: only that installation has the UI Access build
  (`AutoHotkey64_UIA.exe`), which lets the shortcuts work in administrator windows (UIPI blocks normal hooks
  there). It must be started through ShellExecute (Start-Process, a .lnk), never CreateProcess. winget runs
  elevated for it (`Start-Process -Verb RunAs`): a setup that is not elevated installs for the current user only
  (shown as "AutoHotkey (user)", under `%LOCALAPPDATA%\Programs`). The AutoHotkey setup reinstalls into the folder
  it already uses and closes running scripts, so the `ahk-machine` fix uninstalls a per-user copy first, and the
  installer starts the shortcuts again afterwards (the scan shows "Not running" when they are stopped).
- 2026-12-14 AutoHotkey counts as installed when a v2 program is found (uninstall entry, `Software\AutoHotkey`
  InstallDir, or the usual folders), not only by the uninstall entry. A UI Access AutoHotkey hides its command
  line from normal programs, so scripts are identified by the title of their hidden `AutoHotkey` window, and one
  that cannot be stopped is closed by a one-line script run with the same AutoHotkey.
- 2026-12-10 No standard Windows dialogs: confirmations, notices and errors use `Show-MacDialog` (`ui/Dialog.xaml`,
  laid out like a macOS alert: icon, bold heading, message, optional checkbox, theme buttons, red main button for
  removals). The plain message box is only a last resort if WPF itself fails. The AutoHotkey tray menu is dark.
- 2026-12-10 Defaults added: Alt+C / Alt+Shift+C type c / C with cedilla (Mac Option+C). Win+Shift+S sends
  Alt+Shift+S for the user's own screenshot app; off by default (it replaces the Snipping Tool key), turned on
  by the PowerToys move when the user had that remap.
- 2026-12-11 Alt shortcuts that send other keys (Alt+Left -> Ctrl+Left, Alt+Backspace, ...) first press the
  unassigned key vkE8 (`MaskAlt` in the script). Windows 11 Notepad (WinUI) takes "Alt down, Ctrl down, Alt up",
  which is what `Send "^{Left}"` produces, for a lone Alt tap: it selects its menu bar and shows the access-key
  letters, and the arrow goes to the menu instead of the text. For it a pressed Ctrl does not count as another
  key, but a non-modifier key pressed before the Ctrl does (found by sending key sequences to the real Notepad on
  a CI machine). Alt+C and Alt+Shift+Left were not affected. Other masks (vkFF, F24, a Ctrl tap) work the same.
- 2026-12-14 Stuck-modifier guard in the shortcuts script: 150 ms after any real modifier is released, every
  second (two checks in a row) and on exit, it releases any Win/Ctrl/Alt/Shift that Windows sees as held but
  nobody physically holds (key-remap targets and the Win+Tab switcher's Alt are exempt). Note: a Win key that
  does nothing while typing works is usually the keyboard's own Win lock (Fn+Win, game mode), not the script.
- 2026-12-16 Window buttons on the left (Windhawk + Caption Buttons Customizer mod) dropped: too unreliable.
  Windhawk is no longer offered; it stays in `$RetiredComponents` only so Remove... still uninstalls a copy
  this installer put on the PC. Do not offer caption-button mods again.

## Layout
- `Install.cmd`: entry point; runs `installer/Launch.vbs` (wscript), which starts PowerShell with no console window (a plain hidden PowerShell flashed a console and left the window unfocused, grey acrylic). Release `dev-latest` = zip of dev, rebuilt on every push to dev (`build-exe.yml`; `tools/Launcher.cs` wrapper exe not published, browsers warn on .exe).
- Versions: `VERSION` file + `CHANGELOG.md`; the build creates release `vX.Y.Z` once per version (kept) and refreshes `dev-latest`. Bump = edit both files, commit to dev.
- SmartScreen: unsigned .exe is blocked when downloaded by browser. Fix now: `get.ps1` one-liner (no web mark). Later: apply for SignPath Foundation free OSS signing (needs maintainer to apply; reputation still builds over time).
- `shortcuts/`: `win-macnifier-shortcuts.ahk` (AutoHotkey v2) reads `shortcuts.ini` (defaults, with PowerToys-style
  `vk` codes) and the user's `%APPDATA%\win-macnifier\shortcuts.ini` (`[enabled]` on/off, sections that change
  a default or add a personal shortcut; reloads on change). `--check` loads everything and exits (tests).
  Installed to `%LOCALAPPDATA%\win-macnifier\app`, started from a Startup-folder shortcut.
- `installer/Components.ps1`: components, scan, conflicts, install/remove/fix/restore logic (no UI).
- `tests/Test-Components.ps1`: logic tests on temporary files, plus the real script's `--check` (CI).
  `tests/Test-InstallShortcuts.ps1`: installs, runs and removes the shortcuts for real (CI machine only).
  `tests/Test-NotepadAlt.ps1`: installs Windows 11 Notepad (winget, Store source; skipped if that fails), starts
  the real script and checks Alt+Left, Alt+Shift+Left, Alt+Backspace and Alt+C reach the text and Notepad's menu
  bar stays unselected (workflow `notepad.yml`, only when `shortcuts/` changes; a lone Alt tap is the control).
  The keys are software input, so AutoHotkey does not restore a held Alt: repeated presses are not covered.
- `ui/`: shared theme (`Theme.xaml`), window helpers and `Show-MacDialog` (`Glass.ps1`), dialog layout
  (`Dialog.xaml`). `assets/`: app icon.
- `installer/SetupWindow.xaml`: installer layout. `installer/Setup.ps1`: scan, checklist, install and uninstall. `-ScanOnly` prints the scan and changes nothing.
- `.github/workflows/check.yml`: parses every PowerShell script, checks ASCII, runs the scan and the tests,
  validates the AutoHotkey script, installs AutoHotkey for all users on the runner, loads the XAML and
  uploads screenshots of the installer window and two sample dialogs (artifact `installer-screenshot`; also
  printed as base64 in the log, which a cloud session can read when the artifact host is blocked). The runner is elevated and
  has winget: AutoHotkey lands in Program Files there even with `--scope user`, so the per-user case cannot
  be reproduced in CI (checked 2026-12-10; `winget install --force` reinstalls an installed package).

## Next
Roadmap in `README.md`. Step 3: control panel (WPF like the installer, not AutoHotkey: AHK cannot draw the
macOS look). The shortcuts script already reloads when the user file changes, so the panel only edits that file.
Step 4's own screenshot tool can listen on Alt+Shift+S, so `screenshot-app` could then be on by default.
Every app window of step 4 needs its own icon: set the .exe icon and the icon of each window and dialog
(not only the tray icon), or open windows show a generic icon on the taskbar.
