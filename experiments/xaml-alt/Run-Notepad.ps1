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
    $selection = $tp.GetSelection()
    if ($selection.Length -gt 0) {
        $range = $tp.DocumentRange.Clone()
        $range.MoveEndpointByRange([System.Windows.Automation.Text.TextPatternRangeEndpoint]::End, $selection[0], [System.Windows.Automation.Text.TextPatternRangeEndpoint]::Start)
        $caret = $range.GetText(-1).Length
    }
    return [pscustomobject]@{ Caret = $caret; Text = $tp.DocumentRange.GetText(-1).TrimEnd("`r", "`n"); Focus = (Get-FocusName) }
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
    if ($Shot) { Save-NotepadShot ("notepad-$Group-$Test") }
    $menu = $after.Focus -match 'MenuBarItem|MenuItem'
    $Results.Add([pscustomobject]@{
        Group = $Group; Test = $Test; FocusBefore = ($before.Focus -replace ' ".*$', ''); Caret = $after.Caret
        Menu = $menu; Text = $(if ($after.Text -ne $Sample) { $after.Text } else { '' }); Focus = $after.Focus
    })
}

function Show-Results([string]$Title) {
    Write-Host $Title
    $Results | Format-Table -AutoSize | Out-String -Width 250 | Write-Host
    $Results.Clear()
}

function Start-Ahk([string]$ScriptPath) {
    $ahk = Start-Process -FilePath $AhkExe -ArgumentList ('"' + $ScriptPath + '"') -PassThru
    Start-Sleep -Milliseconds 1500
    if ($ahk.HasExited) { Write-Host "AutoHotkey exited early for $ScriptPath (exit $($ahk.ExitCode))"; return $null }
    return $ahk
}

Save-NotepadShot 'notepad-start'

# Raw sequences, no AutoHotkey. Left alt A, left ctrl C, left shift S, Left arrow L, xNN other virtual keys.
# Caret: 22 = did not move, 17 = moved one word, 21 = moved one letter.
$Raw = [ordered]@{
    'r01-alt-tap'            = 'A+ A-'
    'r02-alt-E8-alt'         = 'A+ xE8+ xE8- A-'
    'r03-alt-FF-alt'         = 'A+ xFF+ xFF- A-'
    'r04-alt-ctrl-alt'       = 'A+ C+ C- A-'
    'r05-alt-shift-alt'      = 'A+ S+ S- A-'
    'r06-alt-F24-alt'        = 'A+ x87+ x87- A-'
    'r07-alt-FC-alt'         = 'A+ xFC+ xFC- A-'
    'r08-alt-88-alt'         = 'A+ x88+ x88- A-'
    'r09-alt-97-alt'         = 'A+ x97+ x97- A-'
    'r10-alt-D8-alt'         = 'A+ xD8+ xD8- A-'
    'r11-alt-E8held-alt'     = 'A+ xE8+ A- xE8-'
    'r12-cA-alt-up'          = 'A+ C+ A- L+ L- C-'
    'r13-cA-alt-up-lone'     = 'A+ C+ A- L+ L- C- A-'
    'r14-cA-E8-alt-up'       = 'A+ C+ A- L+ L- C- xE8+ xE8- A-'
    'r15-cA-restore-E8'      = 'A+ C+ A- L+ L- C- A+ xE8+ xE8- A-'
    'r16-cA-restore-plain'   = 'A+ C+ A- L+ L- C- A+ A-'
    'r17-cA-restore-then-c'  = 'A+ C+ A- L+ L- A+ C- A-'
    'r18-dummy-then-ctrl'    = 'A+ xFF+ xFF- A- C+ L+ L- C-'
    'r19-dummy-then-ctrl-E8' = 'A+ xFF+ xFF- A- C+ L+ L- C- xFF+ xFF-'
    'r20-ctrl-left'          = 'C+ L+ L- C-'
}
foreach ($name in $Raw.Keys) { Invoke-Notepad 'raw' $name $Raw[$name] }
Show-Results 'RAW SEQUENCES (no AutoHotkey)'
