# Experiment only (not part of win-macnifier): sends key sequences to the real Windows 11 Notepad on a CI machine
# and records whether the caret moved and whether the menu bar (access keys) got activated.
param(
    [Parameter(Mandatory = $true)] [string]$AhkExe,
    [Parameter(Mandatory = $true)] [string]$WorkDir,
    [Parameter(Mandatory = $true)] [string]$ShortcutsDir,
    [string]$Only = ''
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
    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vk);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hwnd, System.Text.StringBuilder text, int max);
    public static string Down()
    {
        string result = "";
        foreach (int vk in new int[] { 0xA4, 0xA5, 0xA2, 0xA3, 0xA0, 0xA1, 0x5B, 0x5C })
            if ((GetAsyncKeyState(vk) & 0x8000) != 0) result += vk.ToString("X2") + " ";
        return result.Trim();
    }
    public static string Foreground()
    {
        System.Text.StringBuilder text = new System.Text.StringBuilder(200);
        GetWindowText(GetForegroundWindow(), text, 200);
        return text.ToString();
    }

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


Write-Host '--- installing Windows Notepad from the Microsoft Store source'
$install = Start-Process -FilePath winget.exe -ArgumentList 'install', '--id', '9MSMLRH6LZF3', '--source', 'msstore', '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity' -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $WorkDir 'winget.txt')
$null = $install.Handle
if (-not $install.WaitForExit(600000)) { $install.Kill() }
Get-Content (Join-Path $WorkDir 'winget.txt') -ErrorAction SilentlyContinue | Where-Object { $_ -match 'Success|install|error' } | Select-Object -Last 3 | ForEach-Object { Write-Host $_ }
$package = Get-AppxPackage -Name 'Microsoft.WindowsNotepad' -ErrorAction SilentlyContinue
if (-not $package) { Write-Host 'Windows Notepad is not available here.'; exit 1 }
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
if (-not $notepad) { Write-Host 'Notepad did not open.'; exit 1 }
Start-Sleep -Seconds 3
$NotepadWindow = $notepad.MainWindowHandle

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

function Get-FocusName {
    $focused = $Uia::FocusedElement
    return ('{0} "{1}" {2}' -f $focused.Current.ControlType.ProgrammaticName.Replace('ControlType.', ''), $focused.Current.Name, ($focused.Current.ClassName -replace '^.*\.', ''))
}

function Get-NotepadState {
    $doc = Get-NotepadDocument
    if (-not $doc) { return [pscustomobject]@{ Caret = -1; Text = ''; Focus = 'no document' } }
    $tp = $doc.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern)
    $caret = -1
    $selLen = 0
    $selection = $tp.GetSelection()
    if ($selection.Length -gt 0) {
        $range = $tp.DocumentRange.Clone()
        $range.MoveEndpointByRange([System.Windows.Automation.Text.TextPatternRangeEndpoint]::End, $selection[0], [System.Windows.Automation.Text.TextPatternRangeEndpoint]::Start)
        $caret = $range.GetText(-1).Length
        $selLen = $selection[0].GetText(-1).Length
    }
    return [pscustomobject]@{ Caret = $caret; SelLen = $selLen; Text = $tp.DocumentRange.GetText(-1).TrimEnd("`r", "`n"); Focus = (Get-FocusName) }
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

$Results = New-Object System.Collections.Generic.List[object]
$Sample = 'alpha beta gamma delta'

function Invoke-Notepad([string]$Group, [string]$Test, [string]$Sequence, [switch]$Shot) {
    if ($Only -and $Group -notlike $Only) { return }
    $keysAtStart = [Kb]::Down()
    [Kb]::SwitchToThisWindow($NotepadWindow, $true)
    Start-Sleep -Milliseconds 300
    $foregroundAtStart = [Kb]::Foreground()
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
    $keysAtEnd = [Kb]::Down()
    $foregroundAtEnd = [Kb]::Foreground()
    $after = Get-NotepadState
    if ($Shot) { Save-NotepadShot ("notepad-$Group-$Test") }
    $menu = $after.Focus -match 'MenuBarItem|MenuItem'
    $alive = ''
    if ($script:CurrentAhk) { $script:CurrentAhk.Refresh(); $alive = -not $script:CurrentAhk.HasExited }
    $Results.Add([pscustomobject]@{
        Group = $Group; Test = $Test; FocusBefore = ($before.Focus -replace ' ".*$', ''); Caret = $after.Caret; SelLen = $after.SelLen
        Menu = $menu; AhkAlive = $alive; KeysStart = $keysAtStart; KeysEnd = $keysAtEnd; Foreground = $foregroundAtEnd; CaretBefore = $before.Caret; Text = $(if ($after.Text -ne $Sample) { $after.Text } else { '' }); Focus = $after.Focus
    })
    if ($script:CurrentAhkLog -and (Test-Path $script:CurrentAhkLog)) {
        Write-Host "  [$Group $Test] script log:"
        Get-Content $script:CurrentAhkLog | ForEach-Object { Write-Host "    $_" }
        Clear-Content $script:CurrentAhkLog
    }
}

function Show-Results([string]$Title) {
    Write-Host $Title
    foreach ($r in $Results) {
        Write-Host ('{0,-16} {1,-15} before {2,2}  caret {3,2} sel {4}  menu {5,-5} ahk {6,-5}  keys [{7}] [{8}]  {9}  | {10}' -f $r.Group, $r.Test, $r.CaretBefore, $r.Caret, $r.SelLen, $r.Menu, $r.AhkAlive, $r.KeysStart, $r.KeysEnd, $r.Text, $r.Focus)
    }
    $Results.Clear()
}

$script:CurrentAhk = $null
$script:CurrentAhkLog = $null
function Start-Ahk([string]$ScriptPath) {
    $ahk = Start-Process -FilePath $AhkExe -ArgumentList ('"' + $ScriptPath + '"') -PassThru
    Start-Sleep -Milliseconds 1500
    if ($ahk.HasExited) { Write-Host "AutoHotkey exited early for $ScriptPath (exit $($ahk.ExitCode))"; return $null }
    $script:CurrentAhk = $ahk
    $script:CurrentAhkLog = Join-Path (Split-Path $ScriptPath) 'hotkeys.log'
    return $ahk
}

Save-NotepadShot 'notepad-start'

# Raw sequences, no AutoHotkey. Left alt A, left ctrl C, left shift S, Left arrow L, xNN other virtual keys.
# Caret: 22 = did not move, 17 = moved one word, 21 = moved one letter.
$Raw = [ordered]@{
    'r01-alt-tap'              = 'A+ A-'
    'r12-ctrl-down-alt-up'     = 'A+ C+ A- L+ L- C-'
    'r18-dummy-then-ctrl'      = 'A+ xFF+ xFF- A- C+ L+ L- C-'
    'r21-E8-then-ctrl-altup'   = 'A+ xE8+ xE8- C+ A- L+ L- C-'
    'r22-r21-restore-E8-up'    = 'A+ xE8+ xE8- C+ A- L+ L- C- A+ xE8+ xE8- A-'
    'r23-r21-stray-E8-altup'   = 'A+ xE8+ xE8- C+ A- L+ L- C- xE8+ xE8- A-'
    'r24-r21-stray-altup'      = 'A+ xE8+ xE8- C+ A- L+ L- C- A-'
    'r25-ctrl-E8-altup'        = 'A+ C+ xE8+ xE8- A- L+ L- C-'
    'r26-r21-restore-early'    = 'A+ xE8+ xE8- C+ A- L+ L- A+ C- xE8+ xE8- A-'
    'r27-shift-variant'        = 'A+ S+ xE8+ xE8- C+ A- L+ L- C- A+ S- xE8+ xE8- A-'
    'r28-FF-mask-physical'     = 'A+ xFF+ xFF- C+ A- L+ L- C- A+ xFF+ xFF- A-'
    'r29-ctrl-tap-mask'        = 'A+ C+ C- C+ A- L+ L- C- A+ C+ C- A-'
    'r30-physical-as-today'    = 'A+ C+ A- L+ L- C- A+ xE8+ xE8- A-'
}
foreach ($name in $Raw.Keys) { Invoke-Notepad 'raw' $name $Raw[$name] }
Show-Results 'RAW SEQUENCES (no AutoHotkey). Caret 22 = did not move, 17 = one word left.'

# AutoHotkey scripts. Alt is sent by this test as an injected key, which AutoHotkey does not restore after a Send
# the way it does for a physically held key, so every script restores it by hand to give the app the same
# sequence a real keyboard would.
$Header = @'
#Requires AutoHotkey v2.0
#SingleInstance Force
#UseHook true
Persistent
SendMode "Input"
A_MenuMaskKey := "vkE8"
Log(text) {
    FileAppend(A_TickCount " " text " (alt " GetKeyState("Alt") " ctrl " GetKeyState("Ctrl") " shift " GetKeyState("Shift") ")`n", A_ScriptDir "\hotkeys.log")
}
OnError((e, mode) => (Log("error: " e.Message " line " e.Line), 1))
'@
$Variants = [ordered]@{
    'plain' = @'
$!Left:: {
    Log("fire Alt+Left")
    Send "^{Left}"
}
$!+Left:: {
    Log("fire Alt+Shift+Left")
    Send "^+{Left}"
}
$!Backspace:: {
    Log("fire Alt+Backspace")
    Send "^{Backspace}"
}
$!c:: {
    Log("fire Alt+c")
    Send "{U+00E7}"
}
'@
    'mask-first' = @'
$!Left:: {
    Log("fire Alt+Left")
    Send "{Blind}{vkE8}"
    Send "^{Left}"
}
$!+Left:: {
    Log("fire Alt+Shift+Left")
    Send "{Blind}{vkE8}"
    Send "^+{Left}"
}
$!Backspace:: {
    Log("fire Alt+Backspace")
    Send "{Blind}{vkE8}"
    Send "^{Backspace}"
}
$!c:: {
    Log("fire Alt+c")
    Send "{Blind}{vkE8}"
    Send "{U+00E7}"
}
'@
    'mask-first-restore' = @'
$!Left:: {
    Log("fire Alt+Left")
    Send "{Blind}{vkE8}"
    Send "^{Left}"
    Send "{Blind}{LAlt down}"
}
$!+Left:: {
    Log("fire Alt+Shift+Left")
    Send "{Blind}{vkE8}"
    Send "^+{Left}"
    Send "{Blind}{LAlt down}"
}
$!Backspace:: {
    Log("fire Alt+Backspace")
    Send "{Blind}{vkE8}"
    Send "^{Backspace}"
    Send "{Blind}{LAlt down}"
}
$!c:: {
    Log("fire Alt+c")
    Send "{Blind}{vkE8}"
    Send "{U+00E7}"
}
'@
}
$AhkTests = [ordered]@{
    'alt-left-1'     = 'A+ L+ L- A-'
    'alt-c'          = 'A+ K+ K- A-'
    'alt-left-2'     = 'A+ L+ L- A-'
    'alt-backspace'  = 'A+ x08+ x08- A-'
    'alt-shift-left' = 'A+ S+ L+ L- S- A-'
    'alt-left-x2'    = 'A+ L+ L- L+ L- A-'
}
foreach ($name in $Variants.Keys) {
    $file = Join-Path $WorkDir "variant-$name.ahk"
    [System.IO.File]::WriteAllText($file, $Header + "`r`n" + $Variants[$name] + "`r`n", [System.Text.Encoding]::ASCII)
    $ahk = Start-Ahk $file
    if (-not $ahk) { continue }
    foreach ($test in $AhkTests.Keys) { Invoke-Notepad ("ahk-" + $name) $test $AhkTests[$test] -Shot:($test -in 'alt-left-2', 'alt-shift-left') }
    Stop-Process -Id $ahk.Id -Force
    Start-Sleep -Milliseconds 300
}
Show-Results 'AUTOHOTKEY SCRIPTS. Caret 22 = did not move, 17 = one word, 11 = two words; backspace removes a word (text shorter).'
