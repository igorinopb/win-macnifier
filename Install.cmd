@echo off
rem Opens the win-macnifier installer window.
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0installer\Setup.ps1" %*
