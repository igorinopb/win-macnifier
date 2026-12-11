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
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);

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
# (Run 4 of this experiment: only a lone Alt shows them; vkE8, vkFF, F24, vkFC and Ctrl all count as another key.)
$Baseline = [ordered]@{
    'alt-tap'  = 'A+ A-'
    'alt-left' = 'A+ L+ L- A-'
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
    'ctrl'  = @'
SendMode "Input"
$!Left::Send "^{Left}"
$!c::Send "{U+00E7}"
'@
    'n1'    = @'
SendMode "Input"
A_MenuMaskKey := "vkE8"
$!Left::Send "{Blind}{LCtrl down}{LAlt up}{Left}{LAlt down}{LCtrl up}"
$!c::Send "{Blind}{LCtrl down}{LAlt up}{LCtrl up}{U+00E7}{LAlt down}"
'@
    'hold'  = @'
SendMode "Input"
A_MenuMaskKey := "vkE8"
global Held := false, AltHeld := false
; Like a key remap: Ctrl is pressed before Alt is released and stays down until the arrow is released.
$!Left:: {
    global Held, AltHeld
    if !Held {
        Held := true, AltHeld := true
        Send "{Blind}{LCtrl down}{LAlt up}"
    }
    Send "{Blind}{Left down}"
}
~*Left up:: {
    global Held, AltHeld
    if !Held
        return
    Held := false
    if AltHeld
        Send "{Blind}{LAlt down}"
    Send "{Blind}{LCtrl up}"
}
~*LAlt up:: {
    global AltHeld
    AltHeld := false
}
$!c::Send "{U+00E7}"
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

function Start-Ahk([string]$Name) {
    $ahk = Start-Process -FilePath $AhkExe -ArgumentList ('"' + $scripts[$Name] + '"') -PassThru
    Start-Sleep -Milliseconds 1500
    if ($ahk.HasExited) { Write-Host "AutoHotkey exited early for $Name (exit $($ahk.ExitCode))"; return $null }
    return $ahk
}

foreach ($name in 'e8', 'hold') {
    $ahk = Start-Ahk $name
    if (-not $ahk) { continue }
    foreach ($mode in $Modes) {
        foreach ($test in $AhkTests.Keys) { Invoke-Probe $mode $name $test $AhkTests[$test] }
    }
    Stop-Process -Id $ahk.Id -Force
    Start-Sleep -Milliseconds 300
}

Write-Host 'Probe. Expected: caret 22 = did not move, 21 = moved one letter, 17 = moved one word.'
$Results | Format-Table -AutoSize | Out-String -Width 220 | Write-Host

# 3. The real Windows 11 Notepad, if the Store version can be installed on this machine.
Write-Host '--- installing Windows Notepad from the Microsoft Store source'
$install = Start-Process -FilePath winget.exe -ArgumentList 'install', '--id', '9MSMLRH6LZF3', '--source', 'msstore', '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity' -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $WorkDir 'winget.txt')
$null = $install.Handle
if (-not $install.WaitForExit(600000)) { $install.Kill() }
Get-Content (Join-Path $WorkDir 'winget.txt') -ErrorAction SilentlyContinue | Where-Object { $_ -match '\w' } | Select-Object -Last 15 | ForEach-Object { Write-Host $_ }
$package = Get-AppxPackage -Name 'Microsoft.WindowsNotepad' -ErrorAction SilentlyContinue
if (-not $package) { Write-Host 'Windows Notepad is not available here; stopping.'; exit 0 }
Write-Host "Notepad $($package.Version)"

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing
$Uia = [System.Windows.Automation.AutomationElement]
Start-Process explorer.exe "shell:AppsFolder\$($package.PackageFamilyName)!App"
$notepad = $null
$deadline = (Get-Date).AddSeconds(90)
while ((Get-Date) -lt $deadline -and -not $notepad) {
    $notepad = Get-Process -Name Notepad -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1
    Start-Sleep -Milliseconds 500
}
if (-not $notepad) { Write-Host 'Notepad did not open.'; exit 0 }
Start-Sleep -Seconds 3
$NotepadWindow = $notepad.MainWindowHandle
Write-Host "Notepad window: $($notepad.MainWindowTitle) ($($notepad.Path))"

function Get-NotepadDocument {
    $root = $Uia::FromHandle($NotepadWindow)
    $cond = New-Object System.Windows.Automation.PropertyCondition($Uia::ClassNameProperty, 'RichEditD2DPT')
    $doc = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $cond)
    if (-not $doc) {
        $cond = New-Object System.Windows.Automation.PropertyCondition($Uia::IsTextPatternAvailableProperty, $true)
        $doc = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $cond)
    }
    return $doc
}

function Get-NotepadState {
    $doc = Get-NotepadDocument
    if (-not $doc) { return [pscustomobject]@{ Caret = -1; Text = ''; Focus = 'no document' } }
    $tp = $doc.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern)
    $caret = -1
    $selection = $tp.GetSelection()
    if ($selection.Length -gt 0) {
        $range = $tp.DocumentRange.Clone()
        $range.MoveEndpointByRange([System.Windows.Automation.Text.TextPatternRangeEndpoint]::End, $selection[0], [System.Windows.Automation.Text.TextPatternRangeEndpoint]::Start)
        $caret = $range.GetText(-1).Length
    }
    $focused = $Uia::FocusedElement
    $focus = '{0} "{1}" {2}' -f $focused.Current.ControlType.ProgrammaticName, $focused.Current.Name, $focused.Current.ClassName
    return [pscustomobject]@{ Caret = $caret; Text = $tp.DocumentRange.GetText(-1).TrimEnd("`r", "`n"); Focus = $focus }
}

function Save-NotepadShot([string]$Name) {
    $rect = New-Object Kb+RECT
    [void][Kb]::GetWindowRect($NotepadWindow, [ref]$rect)
    $w = $rect.Right - $rect.Left; $h = $rect.Bottom - $rect.Top
    if ($w -le 0 -or $h -le 0) { return }
    $bmp = New-Object System.Drawing.Bitmap($w, $h)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($rect.Left, $rect.Top, 0, 0, $bmp.Size)
    $file = Join-Path $WorkDir "$Name.png"
    $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Host "BEGIN $Name.png"
    Write-Host ([Convert]::ToBase64String([System.IO.File]::ReadAllBytes($file), 'InsertLineBreaks'))
    Write-Host "END $Name.png"
}

$NotepadResults = New-Object System.Collections.Generic.List[object]
$Sample = 'alpha beta gamma delta'

function Invoke-Notepad([string]$Variant, [string]$Test, [string]$Sequence, [switch]$Shot) {
    [Kb]::SwitchToThisWindow($NotepadWindow, $true)
    Start-Sleep -Milliseconds 300
    $doc = Get-NotepadDocument
    if ($doc) { try { $doc.SetFocus() } catch { } }
    Start-Sleep -Milliseconds 200
    # Esc closes access keys or menus left open by the previous test, then the text is replaced with the sample.
    Send-Sequence 'x1B+ x1B-'
    Set-Clipboard -Value $Sample
    Send-Sequence 'C+ x41+ x41- C-'
    Start-Sleep -Milliseconds 200
    Send-Sequence 'C+ x56+ x56- C-'
    Start-Sleep -Milliseconds 600
    $before = Get-NotepadState
    Send-Sequence $Sequence
    Start-Sleep -Milliseconds 700
    $after = Get-NotepadState
    if ($Shot) { Save-NotepadShot "notepad-$Variant-$Test" }
    $NotepadResults.Add([pscustomobject]@{
        Variant = $Variant; Test = $Test; Before = $before.Caret; After = $after.Caret
        Text = $after.Text; Focus = $after.Focus
    })
}

Save-NotepadShot 'notepad-start'
Invoke-Notepad 'none' 'alt-tap' 'A+ A-' -Shot
Invoke-Notepad 'none' 'ctrl-left' 'C+ L+ L- C-'
Invoke-Notepad 'none' 'alt-left' 'A+ L+ L- A-'
foreach ($name in 'e8', 'ctrl', 'n1', 'hold', 'real') {
    $ahk = Start-Ahk $name
    if (-not $ahk) { continue }
    foreach ($test in $AhkTests.Keys) {
        Invoke-Notepad $name $test $AhkTests[$test] -Shot:($test -eq 'alt-left' -and $name -in 'e8', 'hold')
    }
    Stop-Process -Id $ahk.Id -Force
    Start-Sleep -Milliseconds 300
}
Write-Host 'Notepad. Expected: Before 22; After 17 = moved one word, 21 = one letter, 22 = did not move.'
$NotepadResults | Format-Table -AutoSize | Out-String -Width 220 | Write-Host
