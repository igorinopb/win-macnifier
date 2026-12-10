<#
.SYNOPSIS
    win-macnifier installer: scans Windows, shows a component checklist, installs or removes components.

.DESCRIPTION
    Started by Install.cmd. Written for Windows PowerShell 5.1 (built into Windows).
    Third-party tools are installed with winget from their official packages.
    Uninstall only removes components that this installer installed itself.

.PARAMETER ScanOnly
    Print the scan (components and conflicts) to the console and exit. Changes nothing.
#>
param(
    [switch]$ScanOnly
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# --------------------------------------------------------------------------------------------
# State: which components this installer installed (so uninstall never removes pre-existing tools)
# --------------------------------------------------------------------------------------------

$StateDir  = Join-Path $env:LOCALAPPDATA 'win-macnifier'
$StateFile = Join-Path $StateDir 'state.json'

function Get-State {
    if (Test-Path $StateFile) {
        try {
            $raw = Get-Content -Path $StateFile -Raw | ConvertFrom-Json
            return @{ InstalledByUs = @($raw.InstalledByUs | Where-Object { $_ }) }
        } catch { }
    }
    return @{ InstalledByUs = @() }
}

function Save-State($state) {
    if (-not (Test-Path $StateDir)) { New-Item -ItemType Directory -Path $StateDir | Out-Null }
    [pscustomobject]@{ InstalledByUs = @($state.InstalledByUs | Sort-Object -Unique) } |
        ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8
}

# --------------------------------------------------------------------------------------------
# Components
# --------------------------------------------------------------------------------------------

$Components = @(
    [pscustomobject]@{
        Id          = 'powertoys'
        Name        = 'PowerToys'
        Provider    = 'Microsoft (MIT)'
        WingetId    = 'Microsoft.PowerToys'
        NamePattern = '^PowerToys'
        MinMajor    = 0
        Optional    = $false
        Description = 'Spotlight-like search (Command Palette), Quick Look (Peek), window zones (FancyZones).'
    },
    [pscustomobject]@{
        Id          = 'autohotkey'
        Name        = 'AutoHotkey v2'
        Provider    = 'AutoHotkey (GPL-2.0)'
        WingetId    = 'AutoHotkey.AutoHotkey'
        NamePattern = '^AutoHotkey'
        MinMajor    = 2
        Optional    = $false
        Description = 'Runs the win-macnifier shortcuts (Win key as Cmd) and control panel.'
    },
    [pscustomobject]@{
        Id          = 'windhawk'
        Name        = 'Windhawk'
        Provider    = 'Ramen Software (GPL-3.0)'
        WingetId    = 'RamenSoftware.Windhawk'
        NamePattern = '^Windhawk'
        MinMajor    = 0
        Optional    = $true
        Description = 'Optional. Mods such as window buttons on the left.'
    }
)

# --------------------------------------------------------------------------------------------
# Scan
# --------------------------------------------------------------------------------------------

function Get-InstalledPrograms {
    $roots = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($root in $roots) {
        Get-ItemProperty -Path $root -ErrorAction SilentlyContinue |
            Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName } |
            ForEach-Object {
                $version = ''
                if ($_.PSObject.Properties['DisplayVersion'] -and $_.DisplayVersion) { $version = [string]$_.DisplayVersion }
                [pscustomobject]@{ Name = [string]$_.DisplayName; Version = $version }
            }
    }
}

function Get-MajorVersion([string]$version) {
    if ($version -match '^\s*(\d+)') { return [int]$Matches[1] }
    return -1
}

# Returns one row per component: Installed, Status text, and whether it starts checked.
function Get-ComponentStatus {
    $programs = @(Get-InstalledPrograms)
    $state = Get-State
    foreach ($c in $Components) {
        $matching = @($programs | Where-Object { $_.Name -match $c.NamePattern })
        $best = $null
        foreach ($p in $matching) {
            if (-not $best -or (Get-MajorVersion $p.Version) -gt (Get-MajorVersion $best.Version)) { $best = $p }
        }
        $installed = $false
        $status = 'Not installed'
        if ($best) {
            $major = Get-MajorVersion $best.Version
            if ($c.MinMajor -gt 0 -and $major -ge 0 -and $major -lt $c.MinMajor) {
                $status = "Found version $($best.Version); version $($c.MinMajor) or newer is needed"
            } else {
                $installed = $true
                $status = 'Already installed'
                if ($best.Version) { $status += ", version $($best.Version)" }
            }
        }
        if ($installed -and ($state.InstalledByUs -contains $c.Id)) { $status += ' (installed by win-macnifier)' }
        [pscustomobject]@{
            Component    = $c
            Installed    = $installed
            Status       = $status
            CheckDefault = (-not $installed) -and (-not $c.Optional)
        }
    }
}

# Returns a list of possible conflicts as readable strings. Reads only; changes nothing.
function Get-Conflicts {
    $conflicts = New-Object System.Collections.Generic.List[string]

    # 1. PowerToys Keyboard Manager remaps that use the Win key (virtual key 91 or 92).
    $kbm = Join-Path $env:LOCALAPPDATA 'Microsoft\PowerToys\Keyboard Manager\default.json'
    if (Test-Path $kbm) {
        try {
            $json = Get-Content -Path $kbm -Raw | ConvertFrom-Json
            $winShortcuts = 0
            $loneWin = 0
            if ($json.PSObject.Properties['remapShortcuts'] -and $json.remapShortcuts.PSObject.Properties['global']) {
                foreach ($r in @($json.remapShortcuts.global)) {
                    $keys = ([string]$r.originalKeys).Split(';')
                    if ($keys -contains '91' -or $keys -contains '92') { $winShortcuts++ }
                }
            }
            if ($json.PSObject.Properties['remapKeys'] -and $json.remapKeys.PSObject.Properties['inProcess']) {
                foreach ($r in @($json.remapKeys.inProcess)) {
                    $keys = ([string]$r.originalKeys).Split(';')
                    if ($keys -contains '91' -or $keys -contains '92') { $loneWin++ }
                }
            }
            if ($winShortcuts -gt 0) {
                $conflicts.Add("PowerToys Keyboard Manager has $winShortcuts shortcut remap(s) using the Win key. They may overlap the win-macnifier shortcuts.")
            }
            if ($loneWin -gt 0) {
                $conflicts.Add("PowerToys Keyboard Manager remaps the Win key itself ($loneWin remap). This changes how every Win shortcut behaves.")
            }
        } catch {
            $conflicts.Add('PowerToys Keyboard Manager settings exist but could not be read.')
        }
    }

    # 2. AutoHotkey scripts that start with Windows.
    $startupDirs = @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup'))
    $shell = $null
    try { $shell = New-Object -ComObject WScript.Shell } catch { }
    foreach ($dir in $startupDirs) {
        if (-not $dir -or -not (Test-Path $dir)) { continue }
        foreach ($f in Get-ChildItem -Path $dir -File -ErrorAction SilentlyContinue) {
            $isAhk = $f.Extension -ieq '.ahk'
            if (-not $isAhk -and $f.Extension -ieq '.lnk' -and $shell) {
                try {
                    $lnk = $shell.CreateShortcut($f.FullName)
                    $isAhk = ($lnk.TargetPath -like '*.ahk') -or ($lnk.Arguments -like '*.ahk*')
                } catch { }
            }
            if ($isAhk) { $conflicts.Add("AutoHotkey script starts with Windows: $($f.Name). Its hotkeys may overlap.") }
        }
    }

    # 3. Running programs that hook the keyboard or the clipboard.
    $watch = @{
        'AutoHotkey'      = 'An AutoHotkey script is running.'
        'Ditto'           = 'Ditto (clipboard manager) is running.'
        'CopyQ'           = 'CopyQ (clipboard manager) is running.'
        'ClipboardFusion' = 'ClipboardFusion (clipboard manager) is running.'
        'ClipAngel'       = 'Clip Angel (clipboard manager) is running.'
    }
    $running = @(Get-Process -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique)
    foreach ($key in $watch.Keys) {
        if (@($running | Where-Object { $_ -like "$key*" }).Count -gt 0) { $conflicts.Add($watch[$key]) }
    }

    # 4. A system-wide scancode map (SharpKeys, KeyTweak and similar tools write it).
    try {
        $layout = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Keyboard Layout' -ErrorAction Stop
        if ($layout.PSObject.Properties['Scancode Map']) {
            $conflicts.Add('A system-wide key remap (Scancode Map, e.g. from SharpKeys) is active.')
        }
    } catch { }

    return ,$conflicts
}

function Test-Winget {
    return [bool](Get-Command winget.exe -ErrorAction SilentlyContinue)
}

# --------------------------------------------------------------------------------------------
# Console mode
# --------------------------------------------------------------------------------------------

if ($ScanOnly) {
    if (-not (Test-Winget)) { Write-Host 'winget was not found. Install "App Installer" from the Microsoft Store.' }
    Write-Host ''
    Write-Host 'Components'
    foreach ($row in Get-ComponentStatus) {
        $mark = if ($row.CheckDefault) { '[x]' } else { '[ ]' }
        Write-Host ("  {0} {1,-15} {2}" -f $mark, $row.Component.Name, $row.Status)
    }
    Write-Host ''
    Write-Host 'Possible conflicts'
    $conflictList = Get-Conflicts
    if ($conflictList.Count -eq 0) { Write-Host '  None found.' }
    foreach ($c in $conflictList) { Write-Host "  - $c" }
    return
}

# --------------------------------------------------------------------------------------------
# Window
# --------------------------------------------------------------------------------------------

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object System.Windows.Forms.Form
$form.Text = 'win-macnifier setup'
$form.Size = New-Object System.Drawing.Size(860, 640)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$form.MinimumSize = New-Object System.Drawing.Size(700, 520)

$intro = New-Object System.Windows.Forms.Label
$intro.Text = 'Check the components to install. Components already on this PC are unchecked. Review the possible conflicts below before installing.'
$intro.Location = New-Object System.Drawing.Point(12, 10)
$intro.Size = New-Object System.Drawing.Size(820, 34)
$intro.Anchor = 'Top, Left, Right'
$form.Controls.Add($intro)

$list = New-Object System.Windows.Forms.ListView
$list.View = 'Details'
$list.CheckBoxes = $true
$list.FullRowSelect = $true
$list.Location = New-Object System.Drawing.Point(12, 48)
$list.Size = New-Object System.Drawing.Size(820, 150)
$list.Anchor = 'Top, Left, Right'
[void]$list.Columns.Add('Component', 130)
[void]$list.Columns.Add('Provided by', 160)
[void]$list.Columns.Add('Status', 250)
[void]$list.Columns.Add('What it does', 270)
$form.Controls.Add($list)

$conflictLabel = New-Object System.Windows.Forms.Label
$conflictLabel.Text = 'Possible conflicts'
$conflictLabel.Location = New-Object System.Drawing.Point(12, 208)
$conflictLabel.AutoSize = $true
$form.Controls.Add($conflictLabel)

$conflictBox = New-Object System.Windows.Forms.ListBox
$conflictBox.Location = New-Object System.Drawing.Point(12, 228)
$conflictBox.Size = New-Object System.Drawing.Size(820, 100)
$conflictBox.Anchor = 'Top, Left, Right'
$conflictBox.HorizontalScrollbar = $true
$form.Controls.Add($conflictBox)

$logLabel = New-Object System.Windows.Forms.Label
$logLabel.Text = 'Log'
$logLabel.Location = New-Object System.Drawing.Point(12, 338)
$logLabel.AutoSize = $true
$form.Controls.Add($logLabel)

$log = New-Object System.Windows.Forms.TextBox
$log.Multiline = $true
$log.ScrollBars = 'Vertical'
$log.ReadOnly = $true
$log.Location = New-Object System.Drawing.Point(12, 358)
$log.Size = New-Object System.Drawing.Size(820, 190)
$log.Anchor = 'Top, Bottom, Left, Right'
$log.Font = New-Object System.Drawing.Font('Consolas', 9)
$form.Controls.Add($log)

function New-Button($text, $x) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text
    $b.Size = New-Object System.Drawing.Size(150, 30)
    $b.Location = New-Object System.Drawing.Point($x, 560)
    $b.Anchor = 'Bottom, Left'
    $form.Controls.Add($b)
    return $b
}
$btnScan      = New-Button 'Scan again' 12
$btnInstall   = New-Button 'Install checked' 172
$btnUninstall = New-Button 'Remove checked' 332
$btnClose     = New-Button 'Close' 682
$btnClose.Anchor = 'Bottom, Right'

function Write-Log([string]$text) {
    $log.AppendText($text + [Environment]::NewLine)
    [System.Windows.Forms.Application]::DoEvents()
}

function Set-Busy([bool]$busy) {
    foreach ($b in @($btnScan, $btnInstall, $btnUninstall, $btnClose)) { $b.Enabled = -not $busy }
    $list.Enabled = -not $busy
    if ($busy) { $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor }
    else { $form.Cursor = [System.Windows.Forms.Cursors]::Default }
}

function Update-Scan {
    $list.Items.Clear()
    foreach ($row in Get-ComponentStatus) {
        $item = New-Object System.Windows.Forms.ListViewItem($row.Component.Name)
        [void]$item.SubItems.Add($row.Component.Provider)
        [void]$item.SubItems.Add($row.Status)
        [void]$item.SubItems.Add($row.Component.Description)
        $item.Checked = $row.CheckDefault
        $item.Tag = $row
        if ($row.Installed) { $item.ForeColor = [System.Drawing.Color]::DimGray }
        [void]$list.Items.Add($item)
    }
    $conflictBox.Items.Clear()
    $conflictList = Get-Conflicts
    if ($conflictList.Count -eq 0) { [void]$conflictBox.Items.Add('None found.') }
    foreach ($c in $conflictList) { [void]$conflictBox.Items.Add($c) }
    Write-Log "Scan finished: $($list.Items.Count) components, $($conflictList.Count) possible conflict(s)."
}

# Lines made only of winget's progress spinner or progress bar characters are not logged.
$ProgressBarChars = '[' + [char]0x2580 + '-' + [char]0x259F + ']'

# Runs winget without a console window, keeps the window responsive while it runs, and copies its
# output to the log.
function Invoke-Winget([string[]]$arguments) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'winget.exe'
    $psi.Arguments = $arguments -join ' '
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $p = [System.Diagnostics.Process]::Start($psi)
    $stdout = $p.StandardOutput.ReadToEndAsync()
    $stderr = $p.StandardError.ReadToEndAsync()
    while (-not $p.HasExited) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 150
    }
    $p.WaitForExit()
    foreach ($line in (($stdout.Result + "`n" + $stderr.Result) -split "`r?`n|`r")) {
        $clean = $line.Trim()
        if ($clean -and $clean -notmatch '^[\-\\\|/ ]+$' -and $clean -notmatch $ProgressBarChars) { Write-Log "  $clean" }
    }
    return $p.ExitCode
}

function Get-CheckedRows {
    $rows = @()
    foreach ($item in $list.Items) { if ($item.Checked) { $rows += $item.Tag } }
    return $rows
}

function Get-OneStatus([string]$id) {
    return @(Get-ComponentStatus | Where-Object { $_.Component.Id -eq $id })[0]
}

$btnScan.Add_Click({
    Set-Busy $true
    try { Update-Scan } finally { Set-Busy $false }
})

$btnInstall.Add_Click({
    $rows = @(Get-CheckedRows)
    if ($rows.Count -eq 0) { Write-Log 'Nothing is checked.'; return }
    if (-not (Test-Winget)) {
        Write-Log 'winget was not found. Install "App Installer" from the Microsoft Store, then scan again.'
        return
    }
    Set-Busy $true
    try {
        $state = Get-State
        foreach ($row in $rows) {
            $c = $row.Component
            if ($row.Installed) { Write-Log "$($c.Name): already installed, skipped."; continue }
            Write-Log "Installing $($c.Name) with winget ($($c.WingetId))..."
            $code = Invoke-Winget @('install', '--id', $c.WingetId, '--exact', '--source', 'winget',
                '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
            if ((Get-OneStatus $c.Id).Installed) {
                Write-Log "$($c.Name): installed."
                $state.InstalledByUs = @($state.InstalledByUs) + $c.Id
                Save-State $state
            } else {
                Write-Log "$($c.Name): installation did not finish (winget exit code $code)."
            }
        }
        Update-Scan
    } finally { Set-Busy $false }
})

$btnUninstall.Add_Click({
    $rows = @(Get-CheckedRows)
    if ($rows.Count -eq 0) { Write-Log 'Check the components to remove first.'; return }
    $state = Get-State
    $removable = @($rows | Where-Object { $state.InstalledByUs -contains $_.Component.Id })
    foreach ($row in $rows) {
        if ($state.InstalledByUs -notcontains $row.Component.Id) {
            Write-Log "$($row.Component.Name): not installed by win-macnifier, left untouched."
        }
    }
    if ($removable.Count -eq 0) { return }
    $names = ($removable | ForEach-Object { $_.Component.Name }) -join ', '
    $answer = [System.Windows.Forms.MessageBox]::Show("Remove $names from this PC?", 'win-macnifier setup',
        [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    Set-Busy $true
    try {
        foreach ($row in $removable) {
            $c = $row.Component
            Write-Log "Removing $($c.Name)..."
            $code = Invoke-Winget @('uninstall', '--id', $c.WingetId, '--exact', '--silent',
                '--accept-source-agreements', '--disable-interactivity')
            if (-not (Get-OneStatus $c.Id).Installed) {
                Write-Log "$($c.Name): removed."
                $state.InstalledByUs = @($state.InstalledByUs | Where-Object { $_ -ne $c.Id })
                Save-State $state
            } else {
                Write-Log "$($c.Name): removal did not finish (winget exit code $code)."
            }
        }
        Update-Scan
    } finally { Set-Busy $false }
})

$btnClose.Add_Click({ $form.Close() })

$form.Add_Shown({
    Set-Busy $true
    try {
        if (-not (Test-Winget)) { Write-Log 'winget was not found. Install "App Installer" from the Microsoft Store.' }
        Write-Log 'Scanning this PC...'
        Update-Scan
    } finally { Set-Busy $false }
})

[void]$form.ShowDialog()
