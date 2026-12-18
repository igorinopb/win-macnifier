@echo off
rem win-macnifier installer entry point.
rem Next to the project files: opens the installer window (Launch.vbs starts PowerShell with no console window).
rem Alone (downloaded from a release): downloads the matching project files first, then runs this script from them.
if exist "%~dp0installer\Launch.vbs" (
  wscript.exe //nologo "%~dp0installer\Launch.vbs" %*
  exit /b
)
set "WM_TAG=dev-latest"
echo Downloading win-macnifier %WM_TAG%...
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; $d=Join-Path $env:TEMP ('win-macnifier-'+[guid]::NewGuid().ToString('N').Substring(0,8)); New-Item -ItemType Directory $d | Out-Null; $z=Join-Path $d 'files.zip'; Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/igorinopb/win-macnifier/archive/refs/tags/%WM_TAG%.zip' -OutFile $z; Expand-Archive $z $d -Force; $i=Get-ChildItem $d -Recurse -Filter Install.cmd | Select-Object -First 1; Start-Process $i.FullName -WorkingDirectory $i.DirectoryName"
if errorlevel 1 (
  echo Download failed. Check your internet connection and run this file again.
  pause
)
