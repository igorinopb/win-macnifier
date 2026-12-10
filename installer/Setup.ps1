<#
.SYNOPSIS
    win-macnifier installer: scans Windows, shows a component checklist, installs or removes components.

.DESCRIPTION
    Started by Install.cmd. Written for Windows PowerShell 5.1 (built into Windows).
    Third-party tools are installed with winget from their official packages.
    Uninstall only removes components that this installer installed itself.

.PARAMETER ScanOnly
    Print the scan (components and conflicts) to the console and exit. Changes nothing.

.PARAMETER Screenshot
    Open the window, save a PNG of it to this path after the scan, and close. Changes nothing. Used by CI.
#>
param(
    [switch]$ScanOnly,
    [string]$Screenshot
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# Install.cmd hides the console, so show unexpected errors in a message box instead of losing them.
trap {
    if (-not $ScanOnly -and -not $Screenshot) {
        Add-Type -AssemblyName PresentationFramework
        [void][System.Windows.MessageBox]::Show("win-macnifier setup stopped because of an error:`n`n$($_.Exception.Message)`n`nLine $($_.InvocationInfo.ScriptLineNumber)", 'win-macnifier setup')
    }
    break
}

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

. (Join-Path $PSScriptRoot '..\ui\Glass.ps1')

$window = Import-Xaml (Join-Path $PSScriptRoot 'SetupWindow.xaml')
$theme = Import-MacTheme $window
Enable-GlassWindow $window
Set-AppIcon $window $window.FindName('AppIcon')

$ui = @{}
foreach ($name in 'BtnClose', 'BtnMinimize', 'ComponentRows', 'ConflictRows', 'BtnDetails', 'DetailsCard', 'Log',
                  'Status', 'BtnScan', 'BtnRemove', 'BtnInstall', 'Subtitle') {
    $ui[$name] = $window.FindName($name)
}
$CheckBoxes = @{}

function New-Brush([string]$hex) {
    return (New-Object System.Windows.Media.BrushConverter).ConvertFromString($hex)
}

function New-Text([string]$text, [string]$style) {
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $text
    $t.Style = $theme[$style]
    return $t
}

function New-RowSeparator {
    $line = New-Object System.Windows.Controls.Border
    $line.Height = 1
    $line.Background = $theme['Separator']
    $line.Margin = New-Object System.Windows.Thickness(46, 0, 0, 0)
    return $line
}

function New-Pill([string]$text, [string]$fg, [string]$bg) {
    $pill = New-Object System.Windows.Controls.Border
    $pill.Style = $theme['Pill']
    $pill.Background = New-Brush $bg
    $label = New-Object System.Windows.Controls.TextBlock
    $label.Text = $text
    $label.FontSize = 11
    $label.FontWeight = 'SemiBold'
    $label.Foreground = New-Brush $fg
    $pill.Child = $label
    return $pill
}

# A small round badge: a filled circle with a mark drawn on top. An Ellipse is used instead of a rounded
# Border because a Border with CornerRadius = half its size gets flattened edges at some display scales.
function New-RoundBadge([string]$fill, [string]$markData, [string]$markColor, [double]$markThickness) {
    $badge = New-Object System.Windows.Controls.Grid
    $badge.Width = 18; $badge.Height = 18
    $badge.VerticalAlignment = 'Top'
    $badge.Margin = New-Object System.Windows.Thickness(0, 1, 0, 0)
    $badge.SnapsToDevicePixels = $false
    $badge.UseLayoutRounding = $false
    $dot = New-Object System.Windows.Shapes.Ellipse
    $dot.Width = 18; $dot.Height = 18
    $dot.Fill = New-Brush $fill
    [void]$badge.Children.Add($dot)
    $mark = New-Object System.Windows.Shapes.Path
    $mark.Data = [System.Windows.Media.Geometry]::Parse($markData)
    $mark.Stroke = New-Brush $markColor
    $mark.StrokeThickness = $markThickness
    $mark.StrokeStartLineCap = 'Round'; $mark.StrokeEndLineCap = 'Round'; $mark.StrokeLineJoin = 'Round'
    [void]$badge.Children.Add($mark)
    return $badge
}

function New-WarningBadge { return (New-RoundBadge '#FF9F0A' 'M9,4.6 L9,10 M9,13.3 L9,13.4' '#1C1C1F' 2.2) }
function New-TickBadge { return (New-RoundBadge '#30D158' 'M4.5,9.5 L7.5,12.5 L13.5,6' '#FFFFFF' 1.8) }

function New-Row([System.Windows.UIElement]$lead, [System.Windows.UIElement]$body, [System.Windows.UIElement]$trail) {
    $grid = New-Object System.Windows.Controls.Grid
    $grid.Margin = New-Object System.Windows.Thickness(14, 11, 14, 11)
    foreach ($w in @('Auto', '*', 'Auto')) {
        $col = New-Object System.Windows.Controls.ColumnDefinition
        $col.Width = (New-Object System.Windows.GridLengthConverter).ConvertFromString($w)
        $grid.ColumnDefinitions.Add($col)
    }
    $lead.SetValue([System.Windows.Controls.Grid]::ColumnProperty, 0)
    $body.SetValue([System.Windows.Controls.Grid]::ColumnProperty, 1)
    $body.SetValue([System.Windows.FrameworkElement]::MarginProperty, (New-Object System.Windows.Thickness(14, 0, 12, 0)))
    [void]$grid.Children.Add($lead)
    [void]$grid.Children.Add($body)
    if ($trail) {
        $trail.SetValue([System.Windows.Controls.Grid]::ColumnProperty, 2)
        [void]$grid.Children.Add($trail)
    }
    return $grid
}

function Write-Log([string]$text) {
    $ui.Log.AppendText($text + [Environment]::NewLine)
    $ui.Log.ScrollToEnd()
    Invoke-UiEvents
}

function Set-Status([string]$text) {
    $ui.Status.Text = $text
    Invoke-UiEvents
}

function Set-Busy([bool]$busy) {
    foreach ($b in @($ui.BtnScan, $ui.BtnRemove, $ui.BtnInstall, $ui.BtnClose)) { $b.IsEnabled = -not $busy }
    foreach ($cb in $CheckBoxes.Values) { $cb.IsEnabled = (-not $busy) -and ($cb.Tag.Installed -eq $false) }
    if ($busy) { $window.Cursor = [System.Windows.Input.Cursors]::Wait } else { $window.Cursor = $null }
}

function Update-Scan {
    $ui.ComponentRows.Children.Clear()
    $CheckBoxes.Clear()
    $first = $true
    foreach ($row in Get-ComponentStatus) {
        $c = $row.Component
        if (-not $first) { [void]$ui.ComponentRows.Children.Add((New-RowSeparator)) }
        $first = $false

        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $theme['MacCheckBox']
        $cb.IsChecked = $row.CheckDefault
        $cb.IsEnabled = -not $row.Installed
        $cb.Tag = $row
        $CheckBoxes[$c.Id] = $cb

        $body = New-Object System.Windows.Controls.StackPanel
        $title = New-Text $c.Name 'Body'
        $title.FontWeight = 'SemiBold'
        [void]$body.Children.Add($title)
        $desc = New-Text $c.Description 'Caption'
        $desc.Margin = New-Object System.Windows.Thickness(0, 2, 0, 0)
        [void]$body.Children.Add($desc)
        $by = New-Text ("Provided by " + $c.Provider) 'Caption'
        $by.Foreground = $theme['TextTertiary']
        [void]$body.Children.Add($by)

        if ($row.Installed) {
            $pill = New-Pill ($row.Status -replace '^Already installed, version ', 'Installed ' -replace '^Already installed', 'Installed') '#30D158' '#2630D158'
        } elseif ($row.Status -like 'Found version*') {
            $pill = New-Pill 'Update needed' '#FF9F0A' '#26FF9F0A'
            $pill.ToolTip = $row.Status
        } else {
            $pill = New-Pill 'Not installed' '#A1A1AA' '#1FFFFFFF'
        }
        [void]$ui.ComponentRows.Children.Add((New-Row $cb $body $pill))
    }

    $ui.ConflictRows.Children.Clear()
    $conflictList = Get-Conflicts
    if ($conflictList.Count -eq 0) {
        [void]$ui.ConflictRows.Children.Add((New-Row (New-TickBadge) (New-Text 'No conflicts found.' 'Body') $null))
    }
    $first = $true
    foreach ($text in $conflictList) {
        if (-not $first) { [void]$ui.ConflictRows.Children.Add((New-RowSeparator)) }
        $first = $false
        [void]$ui.ConflictRows.Children.Add((New-Row (New-WarningBadge) (New-Text $text 'Body') $null))
    }

    $checked = @($CheckBoxes.Values | Where-Object { $_.IsChecked }).Count
    Set-Status ("{0} to install, {1} possible conflict(s)." -f $checked, $conflictList.Count)
    Write-Log "Scan finished: $($CheckBoxes.Count) components, $($conflictList.Count) possible conflict(s)."
}

# Lines made only of winget's progress spinner or progress bar characters are not logged.
$ProgressBarChars = '[' + [char]0x2580 + '-' + [char]0x259F + ']'

# Runs winget without a console window, keeps the window responsive while it runs, and copies its
# output to the details log.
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
        Invoke-UiEvents
        Start-Sleep -Milliseconds 100
    }
    $p.WaitForExit()
    foreach ($line in (($stdout.Result + "`n" + $stderr.Result) -split "`r?`n|`r")) {
        $clean = $line.Trim()
        if ($clean -and $clean -notmatch '^[\-\\\|/ ]+$' -and $clean -notmatch $ProgressBarChars) { Write-Log "  $clean" }
    }
    return $p.ExitCode
}

function Get-OneStatus([string]$id) {
    return @(Get-ComponentStatus | Where-Object { $_.Component.Id -eq $id })[0]
}

function Show-Message([string]$text, [bool]$ask) {
    $buttons = [System.Windows.MessageBoxButton]::OK
    if ($ask) { $buttons = [System.Windows.MessageBoxButton]::YesNo }
    return [System.Windows.MessageBox]::Show($window, $text, 'win-macnifier setup', $buttons)
}

$ui.BtnClose.Add_Click({ $window.Close() })
$ui.BtnMinimize.Add_Click({ $window.WindowState = 'Minimized' })
$window.FindName('BtnZoom').Add_Click({
    if ($window.WindowState -eq 'Maximized') { $window.WindowState = 'Normal' } else { $window.WindowState = 'Maximized' }
})
# A maximized borderless window reaches slightly past the screen edges; pad it so nothing is cut off.
$window.Add_StateChanged({
    if ($window.WindowState -eq 'Maximized') { $window.BorderThickness = New-Object System.Windows.Thickness(7) }
    else { $window.BorderThickness = New-Object System.Windows.Thickness(0) }
})

$ui.BtnDetails.Add_Click({
    if ($ui.DetailsCard.Visibility -eq 'Visible') {
        $ui.DetailsCard.Visibility = 'Collapsed'; $ui.BtnDetails.Content = 'Show'
    } else {
        $ui.DetailsCard.Visibility = 'Visible'; $ui.BtnDetails.Content = 'Hide'
    }
})

$ui.BtnScan.Add_Click({
    Set-Busy $true
    try { Update-Scan } finally { Set-Busy $false }
})

$ui.BtnInstall.Add_Click({
    $rows = @($CheckBoxes.Values | Where-Object { $_.IsChecked -and $_.IsEnabled } | ForEach-Object { $_.Tag })
    if ($rows.Count -eq 0) { Set-Status 'Nothing to install. Check a component first.'; return }
    if (-not (Test-Winget)) {
        [void](Show-Message 'winget was not found. Install "App Installer" from the Microsoft Store, then click Scan Again.' $false)
        return
    }
    Set-Busy $true
    try {
        $state = Get-State
        foreach ($row in $rows) {
            $c = $row.Component
            Set-Status "Installing $($c.Name)..."
            Write-Log "Installing $($c.Name) with winget ($($c.WingetId))..."
            $code = Invoke-Winget @('install', '--id', $c.WingetId, '--exact', '--source', 'winget',
                '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
            if ((Get-OneStatus $c.Id).Installed) {
                Write-Log "$($c.Name): installed."
                $state.InstalledByUs = @($state.InstalledByUs) + $c.Id
                Save-State $state
            } else {
                Write-Log "$($c.Name): installation did not finish (winget exit code $code)."
                $ui.DetailsCard.Visibility = 'Visible'; $ui.BtnDetails.Content = 'Hide'
            }
        }
        Update-Scan
    } finally { Set-Busy $false }
})

# Removes every component that this installer installed itself; tools that were already on the PC stay.
$ui.BtnRemove.Add_Click({
    $state = Get-State
    $removable = @($Components | Where-Object { $state.InstalledByUs -contains $_.Id })
    if ($removable.Count -eq 0) {
        [void](Show-Message 'win-macnifier has not installed anything on this PC, so there is nothing to remove. Tools that were here before are never removed.' $false)
        return
    }
    $names = ($removable | ForEach-Object { $_.Name }) -join ', '
    $answer = Show-Message "Remove what win-macnifier installed ($names)? Tools that were already on this PC are not touched." $true
    if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { return }
    Set-Busy $true
    try {
        foreach ($c in $removable) {
            Set-Status "Removing $($c.Name)..."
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

$window.Add_ContentRendered({
    Set-Busy $true
    try {
        if (-not (Test-Winget)) { Write-Log 'winget was not found. Install "App Installer" from the Microsoft Store.' }
        Write-Log 'Scanning this PC...'
        Update-Scan
    } finally { Set-Busy $false }

    if ($Screenshot) {
        $script:ShotTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:ShotTimer.Interval = [TimeSpan]::FromSeconds(2)
        $script:ShotTimer.Add_Tick({
            $script:ShotTimer.Stop()
            Save-WindowScreenshot $window $Screenshot
            $window.Close()
        })
        $script:ShotTimer.Start()
    }
})

[void]$window.ShowDialog()
