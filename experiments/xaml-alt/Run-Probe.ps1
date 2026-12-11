# Experiment only (not part of win-macnifier): sends keys to the WinUI 3 probe, without and with AutoHotkey
# scripts running, and prints what the probe saw. Runs on a CI machine.
param(
    [Parameter(Mandatory = $true)] [string]$Probe,
    [Parameter(Mandatory = $true)] [string]$AhkExe,
    [Parameter(Mandatory = $true)] [string]$WorkDir,
    [Parameter(Mandatory = $true)] [string]$ShortcutsDir
)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class Kb
{
    [StructLayout(LayoutKind.Sequential)]
    public struct KEYBDINPUT { public ushort wVk; public ushort wScan; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }
    [StructLayout(LayoutKind.Sequential)]
    public struct MOUSEINPUT { public int dx; public int dy; public uint mouseData; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }
    [StructLayout(LayoutKind.Explicit)]
    public struct InputUnion { [FieldOffset(0)] public MOUSEINPUT mi; [FieldOffset(0)] public KEYBDINPUT ki; }
    [StructLayout(LayoutKind.Sequential)]
    public struct INPUT { public uint type; public InputUnion u; }

    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint count, INPUT[] inputs, int size);
    [DllImport("user32.dll")] static extern uint MapVirtualKey(uint code, uint mapType);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern void SwitchToThisWindow(IntPtr hwnd, bool altTab);

    public static uint Key(int vk, bool up)
    {
        bool extended = vk == 0x21 || vk == 0x22 || vk == 0x23 || vk == 0x24 || vk == 0x25 || vk == 0x26 || vk == 0x27
            || vk == 0x28 || vk == 0x2D || vk == 0x2E || vk == 0xA3 || vk == 0xA5;
        INPUT[] input = new INPUT[1];
        input[0].type = 1;
        input[0].u.ki.wVk = (ushort)vk;
        input[0].u.ki.wScan = (ushort)MapVirtualKey((uint)vk, 0);
        input[0].u.ki.dwFlags = (up ? 2u : 0u) | (extended ? 1u : 0u);
        return SendInput(1, input, Marshal.SizeOf(typeof(INPUT)));
    }
}
'@

# Key names used in the sequences: A left Alt, C left Ctrl, S left Shift, L Left arrow, K the C key, xNN any virtual key.
$KeyNames = @{ A = 0xA4; C = 0xA2; S = 0xA0; L = 0x25; K = 0x43 }

function Send-Sequence([string]$Sequence) {
    foreach ($token in ($Sequence -split ' ')) {
        if ($token -eq '') { continue }
        $up = $token.EndsWith('-')
        $name = $token.Substring(0, $token.Length - 1)
        if ($name.StartsWith('x')) { $vk = [Convert]::ToInt32($name.Substring(1), 16) } else { $vk = $KeyNames[$name] }
        if ([Kb]::Key($vk, $up) -ne 1) { Write-Host "SendInput failed for $token" }
        Start-Sleep -Milliseconds 40
    }
}

$Results = New-Object System.Collections.Generic.List[object]

function Invoke-Probe([string]$Mode, [string]$Variant, [string]$Test, [string]$Sequence) {
    $log = Join-Path $WorkDir ('{0}-{1}-{2}.log' -f $Mode, $Variant, $Test)
    if (Test-Path $log) { Remove-Item $log }
    $p = Start-Process -FilePath $Probe -ArgumentList ('"' + $log + '"'), $Mode -PassThru
    $ready = $false
    $deadline = (Get-Date).AddSeconds(60)
    while ((Get-Date) -lt $deadline) {
        if ((Test-Path $log) -and (Select-String -Path $log -Pattern ' ready ' -SimpleMatch -Quiet)) { $ready = $true; break }
        Start-Sleep -Milliseconds 100
    }
    Start-Sleep -Milliseconds 400
    $foreground = $false
    if (-not $p.HasExited) {
        $p.Refresh()
        $window = $p.MainWindowHandle
        $foreground = ([Kb]::GetForegroundWindow() -eq $window)
        if (-not $foreground -and $window -ne [IntPtr]::Zero) {
            [Kb]::SwitchToThisWindow($window, $true)
            Start-Sleep -Milliseconds 400
            $foreground = ([Kb]::GetForegroundWindow() -eq $window)
        }
    }
    if ($ready -and -not $p.HasExited) { Send-Sequence $Sequence }
    Start-Sleep -Milliseconds 800
    if ($p.HasExited) { Write-Host "The probe exited by itself (exit code $($p.ExitCode))" } else { Stop-Process -Id $p.Id -Force }
    Start-Sleep -Milliseconds 200

    $lines = @()
    if (Test-Path $log) { $lines = @(Get-Content $log) }
    $afterReady = $false
    $caret = ''
    $text = ''
    $accessKeys = $false
    $sysCommand = ''
    foreach ($line in $lines) {
        if ($line -like '* ready *') { $afterReady = $true; continue }
        if (-not $afterReady) {
            if ($line -match ' caret (\d+)') { $caret = $Matches[1] }
            continue
        }
        if ($line -match ' caret (\d+)') { $caret = $Matches[1] }
        if ($line -match ' text (.*)$') { $text = $Matches[1] }
        if ($line -like '* akmode True*') { $accessKeys = $true }
        if ($line -match ' syscommand (0x[0-9A-F]+)') { $sysCommand += $Matches[1] + ' ' }
    }
    $Results.Add([pscustomobject]@{
        Mode = $Mode; Variant = $Variant; Test = $Test; Ready = $ready; Foreground = $foreground
        Caret = $caret; AccessKeys = $accessKeys; SysCommand = $sysCommand.Trim(); Text = $text
    })
    Write-Host "::group::$Mode $Variant $Test ($Sequence)"
    $lines | ForEach-Object { Write-Host $_ }
    Write-Host '::endgroup::'
}

Write-Host 'Windows Notepad packages on this machine:'
Get-AppxPackage -AllUsers -Name '*Notepad*' -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "  $($_.Name) $($_.Version)" }

# Smoke test: the probe must start and say it is ready, otherwise print why and stop.
$smokeLog = Join-Path $WorkDir 'smoke.log'
$smoke = Start-Process -FilePath $Probe -ArgumentList ('"' + $smokeLog + '"'), 'xaml' -PassThru
$deadline = (Get-Date).AddSeconds(60)
$smokeReady = $false
while ((Get-Date) -lt $deadline -and -not $smoke.HasExited) {
    if ((Test-Path $smokeLog) -and (Select-String -Path $smokeLog -Pattern ' ready ' -SimpleMatch -Quiet)) { $smokeReady = $true; break }
    Start-Sleep -Milliseconds 200
}
Start-Sleep -Milliseconds 500
if ($smoke.HasExited) { Write-Host "Smoke test: the probe exited with code $($smoke.ExitCode)" } else { Stop-Process -Id $smoke.Id -Force }
Write-Host '--- smoke log'
if (Test-Path $smokeLog) { Get-Content $smokeLog | ForEach-Object { Write-Host $_ } } else { Write-Host '(no log written)' }
if (-not $smokeReady) {
    Write-Host '--- recent application errors'
    Get-WinEvent -LogName Application -MaxEvents 30 -ErrorAction SilentlyContinue |
        Where-Object { $_.ProviderName -in 'Application Error', '.NET Runtime', 'Windows Error Reporting', 'SideBySide' } |
        Select-Object -First 6 | ForEach-Object { Write-Host "[$($_.ProviderName)] $($_.Message)"; Write-Host '' }
    exit 1
}

$Modes = 'xaml', 'richedit'

# 1. No AutoHotkey: which keys between Alt down and Alt up stop the access keys from showing?
$Baseline = [ordered]@{
    'alt-tap'       = 'A+ A-'
    'alt-E8-tap'    = 'A+ xE8+ xE8- A-'
    'alt-FF-tap'    = 'A+ xFF+ xFF- A-'
    'alt-F24-tap'   = 'A+ x87+ x87- A-'
    'alt-FC-tap'    = 'A+ xFC+ xFC- A-'
    'alt-ctrl-tap'  = 'A+ C+ C- A-'
    'alt-ctrl-held' = 'A+ C+ A- C-'
    'ctrl-left'     = 'C+ L+ L- C-'
    'alt-left'      = 'A+ L+ L- A-'
}
foreach ($mode in $Modes) {
    foreach ($test in $Baseline.Keys) { Invoke-Probe $mode 'none' $test $Baseline[$test] }
}

# 2. AutoHotkey scripts: the current approach and candidate fixes.
$Header = @'
#Requires AutoHotkey v2.0
#SingleInstance Force
#UseHook true
Persistent
'@
$Variants = [ordered]@{
    'e8'    = @'
SendMode "Input"
A_MenuMaskKey := "vkE8"
$!Left::Send "^{Left}"
$!c::Send "{U+00E7}"
'@
    'ff'    = @'
SendMode "Input"
A_MenuMaskKey := "vkFF"
$!Left::Send "^{Left}"
$!c::Send "{U+00E7}"
'@
    'ctrl'  = @'
SendMode "Input"
$!Left::Send "^{Left}"
$!c::Send "{U+00E7}"
'@
    'f24'   = @'
SendMode "Input"
A_MenuMaskKey := "vk87"
$!Left::Send "^{Left}"
$!c::Send "{U+00E7}"
'@
    'event' = @'
SendMode "Event"
SetKeyDelay 10, 10
A_MenuMaskKey := "vkE8"
$!Left::Send "^{Left}"
$!c::Send "{U+00E7}"
'@
    'n1'    = @'
SendMode "Input"
A_MenuMaskKey := "vkE8"
$!Left::Send "{Blind}{LCtrl down}{LAlt up}{Left}{LAlt down}{LCtrl up}"
$!c::Send "{Blind}{LCtrl down}{LAlt up}{LCtrl up}{U+00E7}{LAlt down}"
'@
    'n2'    = @'
SendMode "Input"
A_MenuMaskKey := "vkE8"
$!Left::Send "{Blind}{LCtrl down}{LAlt up}{Left}{LCtrl up}"
$!c::Send "{Blind}{LCtrl down}{LAlt up}{LCtrl up}{U+00E7}"
'@
}
$AhkTests = [ordered]@{
    'alt-left'    = 'A+ L+ L- A-'
    'alt-left-x2' = 'A+ L+ L- L+ L- A-'
    'alt-c'       = 'A+ K+ K- A-'
}

$scripts = [ordered]@{}
foreach ($name in $Variants.Keys) {
    $file = Join-Path $WorkDir "variant-$name.ahk"
    [System.IO.File]::WriteAllText($file, $Header + "`r`n" + $Variants[$name] + "`r`n", [System.Text.Encoding]::ASCII)
    $scripts[$name] = $file
}
$realDir = Join-Path $WorkDir 'real'
Copy-Item -Path $ShortcutsDir -Destination $realDir -Recurse -Force
$scripts['real'] = Join-Path $realDir 'win-macnifier-shortcuts.ahk'

foreach ($name in $scripts.Keys) {
    $ahk = Start-Process -FilePath $AhkExe -ArgumentList ('"' + $scripts[$name] + '"') -PassThru
    Start-Sleep -Milliseconds 1500
    if ($ahk.HasExited) { Write-Host "AutoHotkey exited early for $name (exit $($ahk.ExitCode))"; continue }
    foreach ($mode in $Modes) {
        foreach ($test in $AhkTests.Keys) { Invoke-Probe $mode $name $test $AhkTests[$test] }
    }
    Stop-Process -Id $ahk.Id -Force
    Start-Sleep -Milliseconds 300
}

Write-Host 'Expected: caret 22 = did not move, 21 = moved one letter, 17 = moved one word.'
$Results | Format-Table -AutoSize | Out-String -Width 220 | Write-Host
