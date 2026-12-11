# Real Windows 11 Notepad test (CI machine only): Alt shortcuts must act on the text, not on Notepad's menu bar.
#
# Why: Notepad is a WinUI app. It takes "Alt down, Ctrl down, Alt up" (what AutoHotkey sends to turn Alt+Left into
# Ctrl+Left) for a lone Alt tap: it selects its menu bar and shows the access-key letters, so the arrow never
# reaches the text. A key that is not a modifier, pressed while only Alt is down, prevents that. The shortcuts script
# presses one first (MaskAlt). This test installs Notepad from the Microsoft Store source, starts the real script and
# sends the keys, so a change in the script or in Notepad shows up here.
#
# The keys are sent as software input, so AutoHotkey does not restore a held Alt the way it does for a real keyboard:
# only single presses are checked. If Notepad cannot be installed the test is skipped (exit 0), not failed.
param(
    [Parameter(Mandatory = $true)] [string]$AhkExe,
    [Parameter(Mandatory = $true)] [string]$ShortcutsDir,
    [string]$WorkDir = (Join-Path $env:TEMP 'win-macnifier-notepad-test')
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
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint count, INPUT[] inputs, int size);
    [DllImport("user32.dll")] static extern uint MapVirtualKey(uint code, uint mapType);
    [DllImport("user32.dll")] public static extern void SwitchToThisWindow(IntPtr hwnd, bool altTab);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);

    public static uint Key(int vk, bool up)
    {
        bool extended = vk >= 0x21 && vk <= 0x28 || vk == 0x2D || vk == 0x2E;
        INPUT[] input = new INPUT[1];
        input[0].type = 1;
        input[0].u.ki.wVk = (ushort)vk;
        input[0].u.ki.wScan = (ushort)MapVirtualKey((uint)vk, 0);
        input[0].u.ki.dwFlags = (up ? 2u : 0u) | (extended ? 1u : 0u);
        return SendInput(1, input, Marshal.SizeOf(typeof(INPUT)));
    }
}
'@
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing

# Sequences: A left Alt, C left Ctrl, S left Shift, L Left arrow, K the C key, xNN any virtual key; + down, - up.
$KeyNames = @{ A = 0xA4; C = 0xA2; S = 0xA0; L = 0x25; K = 0x43 }

function Send-Sequence([string]$Sequence) {
    foreach ($token in ($Sequence -split ' ')) {
        if ($token -eq '') { continue }
        $up = $token.EndsWith('-')
        $name = $token.Substring(0, $token.Length - 1)
        if ($name.StartsWith('x')) { $vk = [Convert]::ToInt32($name.Substring(1), 16) } else { $vk = $KeyNames[$name] }
        if ([Kb]::Key($vk, $up) -ne 1) { throw "SendInput failed for $token" }
        Start-Sleep -Milliseconds 40
    }
}

# 1. Windows Notepad (the Microsoft Store app).
$package = Get-AppxPackage -Name 'Microsoft.WindowsNotepad' -ErrorAction SilentlyContinue
if (-not $package -and (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
    Write-Host 'Installing Windows Notepad from the Microsoft Store source...'
    $install = Start-Process -FilePath winget.exe -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $WorkDir 'winget.txt') -ArgumentList @(
        'install', '--id', '9MSMLRH6LZF3', '--source', 'msstore', '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity')
    $null = $install.Handle
    if (-not $install.WaitForExit(600000)) { $install.Kill() }
    $package = Get-AppxPackage -Name 'Microsoft.WindowsNotepad' -ErrorAction SilentlyContinue
}
if (-not $package) {
    Write-Host 'SKIPPED: Windows Notepad is not installed and could not be installed here.'
    exit 0
}
Write-Host "Windows Notepad $($package.Version)"

$Uia = [System.Windows.Automation.AutomationElement]
$Sample = 'alpha beta gamma delta'
$script:NotepadWindow = [IntPtr]::Zero
$script:Ahk = $null
$failures = New-Object System.Collections.Generic.List[string]

function Get-NotepadDocument {
    $root = $Uia::FromHandle($script:NotepadWindow)
    $cond = New-Object System.Windows.Automation.PropertyCondition($Uia::ClassNameProperty, 'RichEditD2DPT')
    $doc = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $cond)
    if (-not $doc) { throw 'The Notepad text area was not found.' }
    return $doc
}

# Caret = where the selection starts, SelLen = how many characters are selected, Menu = the menu bar has focus.
function Get-NotepadState {
    $doc = Get-NotepadDocument
    $tp = $doc.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern)
    $selection = $tp.GetSelection()
    $range = $tp.DocumentRange.Clone()
    $range.MoveEndpointByRange([System.Windows.Automation.Text.TextPatternRangeEndpoint]::End, $selection[0], [System.Windows.Automation.Text.TextPatternRangeEndpoint]::Start)
    $focused = $Uia::FocusedElement
    return [pscustomobject]@{
        Caret  = $range.GetText(-1).Length
        SelLen = $selection[0].GetText(-1).Length
        Text   = $tp.DocumentRange.GetText(-1).TrimEnd("`r", "`n")
        Menu   = ($focused.Current.ClassName -match 'MenuBarItem')
        Focus  = ('{0} {1}' -f $focused.Current.ControlType.ProgrammaticName, $focused.Current.ClassName)
    }
}

function Write-NotepadShot([string]$Name) {
    $rect = New-Object Kb+RECT
    [void][Kb]::GetWindowRect($script:NotepadWindow, [ref]$rect)
    $w = $rect.Right - $rect.Left
    $h = $rect.Bottom - $rect.Top
    if ($w -le 0 -or $h -le 0) { return }
    $bmp = New-Object System.Drawing.Bitmap($w, $h)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($rect.Left, $rect.Top, 0, 0, $bmp.Size)
    $file = Join-Path $WorkDir "$Name.png"
    $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose()
    $bmp.Dispose()
    Write-Host "BEGIN $Name.png"
    Write-Host ([Convert]::ToBase64String([System.IO.File]::ReadAllBytes($file), 'InsertLineBreaks'))
    Write-Host "END $Name.png"
}

# Puts the sample text in Notepad with the caret at its end, sends the keys and reads the state back.
function Invoke-Keys([string]$Sequence) {
    [Kb]::SwitchToThisWindow($script:NotepadWindow, $true)
    Start-Sleep -Milliseconds 300
    try { (Get-NotepadDocument).SetFocus() } catch { }
    Start-Sleep -Milliseconds 200
    Send-Sequence 'x1B+ x1B-'
    Set-Clipboard -Value $Sample
    Send-Sequence 'C+ x41+ x41- C-'
    Start-Sleep -Milliseconds 200
    Send-Sequence 'C+ x56+ x56- C-'
    Start-Sleep -Milliseconds 600
    $before = Get-NotepadState
    if ($before.Caret -ne $Sample.Length -or $before.Text -ne $Sample -or $before.Menu) {
        throw "Notepad was not ready: caret $($before.Caret), text '$($before.Text)', focus $($before.Focus)"
    }
    Send-Sequence $Sequence
    Start-Sleep -Milliseconds 700
    return Get-NotepadState
}

try {
    Start-Process explorer.exe "shell:AppsFolder\$($package.PackageFamilyName)!App"
    $deadline = (Get-Date).AddSeconds(90)
    while ((Get-Date) -lt $deadline -and $script:NotepadWindow -eq [IntPtr]::Zero) {
        $p = Get-Process -Name Notepad -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1
        if ($p) { $script:NotepadWindow = $p.MainWindowHandle }
        Start-Sleep -Milliseconds 500
    }
    if ($script:NotepadWindow -eq [IntPtr]::Zero) { throw 'Notepad did not open.' }
    Start-Sleep -Seconds 3

    # Without the script, a lone Alt tap selects the menu bar. If it does not, the checks below prove nothing.
    $lone = Invoke-Keys 'A+ A-'
    if ($lone.Menu) { Write-Host 'OK    control: a lone Alt tap selects the menu bar' } else { Write-Host "WARN  control: a lone Alt tap did not select the menu bar ($($lone.Focus)); Notepad may have changed" }

    # The real script. --check first, so a script that does not load is reported as that.
    $scriptPath = Join-Path $ShortcutsDir 'win-macnifier-shortcuts.ahk'
    $check = Start-Process -FilePath $AhkExe -ArgumentList '/ErrorStdOut', ('"' + $scriptPath + '"'), '--check' -PassThru -NoNewWindow
    $null = $check.Handle  # keeps the exit code readable after the process ends
    if (-not $check.WaitForExit(60000)) { $check.Kill(); throw 'The shortcuts script check did not finish within 60 seconds.' }
    if ($check.ExitCode -ne 0) { throw "The shortcuts script did not load (--check exit code $($check.ExitCode))." }
    $script:Ahk = Start-Process -FilePath $AhkExe -ArgumentList ('"' + $scriptPath + '"') -PassThru
    Start-Sleep -Seconds 2
    if ($script:Ahk.HasExited) { throw "The shortcuts script stopped right away (exit code $($script:Ahk.ExitCode))." }

    $checks = @(
        @{ Name = 'Alt+Left moves one word left';          Keys = 'A+ L+ L- A-';       Ok = { param($s) $s.Caret -eq 17 -and $s.SelLen -eq 0 } }
        @{ Name = 'Alt+Left again, after a first use';     Keys = 'A+ L+ L- A-';       Ok = { param($s) $s.Caret -eq 17 -and $s.SelLen -eq 0 } }
        @{ Name = 'Alt+Shift+Left selects one word';       Keys = 'A+ S+ L+ L- S- A-'; Ok = { param($s) $s.Caret -eq 17 -and $s.SelLen -eq 5 } }
        @{ Name = 'Alt+Backspace deletes one word';        Keys = 'A+ x08+ x08- A-';   Ok = { param($s) $s.Text.TrimEnd() -eq 'alpha beta gamma' } }
        @{ Name = 'Alt+C types c with cedilla';            Keys = 'A+ K+ K- A-';       Ok = { param($s) $s.Text -eq ($Sample + [char]0xE7) } }
    )
    foreach ($c in $checks) {
        $state = Invoke-Keys $c.Keys
        $worked = & $c.Ok $state
        if ($worked -and -not $state.Menu) {
            Write-Host "OK    $($c.Name)"
        } else {
            $why = if ($state.Menu) { 'Notepad selected its menu bar (access-key letters showing)' } else { 'the text did not change as expected' }
            Write-Host "FAIL  $($c.Name): $why (caret $($state.Caret), selected $($state.SelLen), text '$($state.Text)', focus $($state.Focus))"
            $failures.Add($c.Name)
            Write-NotepadShot ('notepad-failed-' + $failures.Count)
        }
    }
} finally {
    if ($script:Ahk -and -not $script:Ahk.HasExited) { Stop-Process -Id $script:Ahk.Id -Force }
    Get-Process -Name Notepad -ErrorAction SilentlyContinue | Stop-Process -Force
}

if ($failures.Count -gt 0) {
    Write-Host "$($failures.Count) check(s) failed."
    exit 1
}
Write-Host 'All Notepad checks passed.'
