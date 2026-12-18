@echo off
rem Opens the win-macnifier installer window. Launch.vbs starts PowerShell with no console window at all.
wscript.exe //nologo "%~dp0installer\Launch.vbs" %*
