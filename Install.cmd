@echo off
rem Opens the win-macnifier installer window (no console window stays open).
start "" powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0installer\Setup.ps1" %*
