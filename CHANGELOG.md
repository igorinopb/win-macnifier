# Changelog

Versions follow `MAJOR.MINOR.PATCH`. The current version is in the `VERSION` file. Add a section here
(newest on top) whenever `VERSION` is bumped; its text becomes the release notes.

## 0.1.2

- Each release has one file: `Install.cmd`. It downloads the project files of its own version and starts the installer.

## 0.1.1

- The release is a single zip again: extract it and double-click `Install.cmd`. The `.exe` wrapper was dropped.

## 0.1.0

- First numbered release: Mac-style shortcuts (AutoHotkey v2), PowerToys modules and the installer with
  component checklist, packaged as `Win-Macnifier-Setup.exe` inside a zip.
- The installer starts without a console window, so its window keeps the focus.
