# Installs the shortcuts for real, checks that they run, and removes them again. It changes the current user's
# Startup folder and %LOCALAPPDATA%, so it is meant for a throwaway CI machine where AutoHotkey is installed.
# Exits with 1 on failure.

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\installer\Components.ps1')

$failed = 0
function Assert($condition, [string]$message) {
    if ($condition) { Write-Host "ok   $message" } else { Write-Host "FAIL $message"; $script:failed++ }
}
$log = { param($l) Write-Host "     log: $l" }

$ahk = Find-AutoHotkeyExe
Assert ($null -ne $ahk) 'AutoHotkey v2 is found'
if ($ahk) { Write-Host "     AutoHotkey: $($ahk.Path) (UI Access: $($ahk.UiAccess))" }

Install-Shortcuts $log
$p = Get-ShortcutsProcess
Assert ($null -ne $p) 'the shortcuts are running after install'
if ($p) { Write-Host "     running: $($p.ExecutablePath)" }
$link = Join-Path ([Environment]::GetFolderPath('Startup')) $StartupLinkName
Assert (Test-Path $link) 'the Startup entry exists'
Assert (-not (Test-ShortcutsOutdated)) 'a fresh install is not reported as outdated'

Uninstall-Shortcuts $log
Start-Sleep -Milliseconds 500
Assert ($null -eq (Get-ShortcutsProcess)) 'the shortcuts stopped after removal'
Assert (-not (Test-Path $link)) 'the Startup entry is gone'
Assert (-not (Test-Path $ShortcutsScript)) 'the installed script is gone'

if ($failed -gt 0) { Write-Host "$failed check(s) failed"; exit 1 }
Write-Host 'All checks passed'
