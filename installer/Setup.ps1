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
    Open the window, save a PNG of it to this path after the scan (and of two sample dialogs next to it), and
    close. Changes nothing. Used by CI.
#>
param(
    [switch]$ScanOnly,
    [string]$Screenshot
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# Install.cmd hides the console, so show unexpected errors in a dialog instead of losing them. The standard
# Windows message box is only the last resort, when the app's own dialog cannot be shown.
trap {
    if (-not $ScanOnly -and -not $Screenshot) {
        $detail = "$($_.Exception.Message)`n`nLine $($_.InvocationInfo.ScriptLineNumber)"
        try {
            if (-not (Get-Command Show-MacDialog -ErrorAction SilentlyContinue)) { . (Join-Path $PSScriptRoot '..\ui\Glass.ps1') }
            [void](Show-MacDialog -Heading 'win-macnifier setup stopped because of an error' -Message $detail)
        } catch {
            Add-Type -AssemblyName PresentationFramework
            [void][System.Windows.MessageBox]::Show("win-macnifier setup stopped because of an error:`n`n$detail", 'win-macnifier setup')
        }
    }
    break
}

. (Join-Path $PSScriptRoot 'Components.ps1')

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
        Write-Host ("  {0} {1,-20} {2}" -f $mark, $row.Component.Name, $row.Status)
    }
    Write-Host ''
    Write-Host 'Possible conflicts'
    $conflictList = Get-Conflicts
    if ($conflictList.Count -eq 0) { Write-Host '  None found.' }
    foreach ($c in $conflictList) {
        Write-Host "  - $($c.Text)"
        if ($c.FixLabel) { Write-Host "      fix offered: $($c.FixLabel)" }
    }
    Write-Host ''
    Write-Host ("Shortcut list: {0} shortcuts" -f (Read-Ini (Join-Path $RepoRoot 'shortcuts\shortcuts.ini')).Count)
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
    foreach ($cb in $CheckBoxes.Values) { $cb.IsEnabled = (-not $busy) -and $cb.Tag.Selectable }
    foreach ($cb in $FixBoxes) { $cb.IsEnabled = -not $busy }
    if ($busy) { $window.Cursor = [System.Windows.Input.Cursors]::Wait } else { $window.Cursor = $null }
}

$FixBoxes = New-Object System.Collections.Generic.List[object]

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
        $cb.IsEnabled = $row.Selectable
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

        switch ($row.Pill) {
            'Installed' { $pill = New-Pill $row.Status '#30D158' '#2630D158' }
            'Update'    { $pill = New-Pill 'Update available' '#0A84FF' '#260A84FF' }
            'Stopped'   { $pill = New-Pill 'Not running' '#FF9F0A' '#26FF9F0A' }
            'Old'       { $pill = New-Pill 'Update needed' '#FF9F0A' '#26FF9F0A'; $pill.ToolTip = $row.Status }
            default     { $pill = New-Pill 'Not installed' '#A1A1AA' '#1FFFFFFF' }
        }
        [void]$ui.ComponentRows.Children.Add((New-Row $cb $body $pill))
    }

    $ui.ConflictRows.Children.Clear()
    $FixBoxes.Clear()
    $conflictList = Get-Conflicts
    if ($conflictList.Count -eq 0) {
        [void]$ui.ConflictRows.Children.Add((New-Row (New-TickBadge) (New-Text 'No conflicts found.' 'Body') $null))
    }
    $first = $true
    foreach ($conflict in $conflictList) {
        if (-not $first) { [void]$ui.ConflictRows.Children.Add((New-RowSeparator)) }
        $first = $false
        $body = New-Object System.Windows.Controls.StackPanel
        [void]$body.Children.Add((New-Text $conflict.Text 'Body'))
        $fix = $null
        if ($conflict.FixLabel) {
            $hint = New-Text $conflict.FixLabel 'Caption'
            $hint.Margin = New-Object System.Windows.Thickness(0, 2, 0, 0)
            [void]$body.Children.Add($hint)
            $fix = New-Object System.Windows.Controls.CheckBox
            $fix.Style = $theme['MacCheckBox']
            $fix.IsChecked = $true
            $fix.Tag = $conflict
            $fix.ToolTip = $conflict.FixLabel
            $FixBoxes.Add($fix)
        }
        [void]$ui.ConflictRows.Children.Add((New-Row (New-WarningBadge) $body $fix))
    }

    $checked = @($CheckBoxes.Values | Where-Object { $_.IsChecked }).Count
    Set-Status ("{0} to install, {1} note(s) before installing." -f $checked, $conflictList.Count)
    Write-Log "Scan finished: $($CheckBoxes.Count) components, $($conflictList.Count) note(s)."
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

# Runs winget as administrator (Windows asks for permission). Its output cannot be copied to the log.
# Returns winget's exit code, or -1 when it did not start (for example, the permission was refused).
function Invoke-WingetElevated([string[]]$arguments) {
    try {
        $p = Start-Process -FilePath 'winget.exe' -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden -PassThru -ErrorAction Stop
    } catch {
        Write-Log "  Administrator permission was not given ($($_.Exception.Message))."
        return -1
    }
    $null = $p.Handle  # keeps the exit code readable
    while (-not $p.HasExited) {
        Invoke-UiEvents
        Start-Sleep -Milliseconds 100
    }
    return $p.ExitCode
}

# Installs a winget package. Scope 'machine' runs winget as administrator, so the setup really installs for
# all users (a setup that is not elevated may quietly install for the current user only); if that does not
# work, the package is installed the normal way.
function Install-WingetPackage([string]$wingetId, [string]$scope) {
    $common = @('install', '--id', $wingetId, '--exact', '--source', 'winget',
        '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    if ($scope -eq 'machine') {
        Write-Log '  For all users: Windows asks for permission.'
        $code = Invoke-WingetElevated ($common + @('--scope', 'machine'))
        if ($code -eq 0) { return 0 }
        Write-Log "  Not installed for all users (exit code $code), so it is installed for your user."
    }
    return (Invoke-Winget $common)
}

# Moves AutoHotkey to an installation for all users, whose UI Access build lets the shortcuts work in
# administrator windows. An installation for the current user only is removed first: the AutoHotkey setup
# would otherwise reinstall into the folder it already uses. Returns $true when the UI Access build is there.
function Install-AhkForAllUsers {
    $c = Get-Component 'autohotkey'
    $base = @('--id', $c.WingetId, '--exact', '--source', 'winget', '--silent', '--accept-source-agreements', '--disable-interactivity')
    if (Test-AutoHotkeyPerUser) {
        Set-Status 'Removing AutoHotkey for this user only...'
        Write-Log 'Removing the AutoHotkey installation that is only for your user (scripts are not touched)...'
        $code = Invoke-Winget (@('uninstall') + $base + @('--scope', 'user'))
        if ($code -ne 0) { Write-Log "  winget exit code $code" }
        # Still there: use the quiet uninstall command that AutoHotkey registered, if it has one.
        foreach ($i in @(Get-AutoHotkeyInstalls | Where-Object { -not $_.AllUsers -and $_.QuietUninstall })) {
            Write-Log '  Using the AutoHotkey uninstaller instead...'
            Start-Process -FilePath 'cmd.exe' -ArgumentList '/s', '/c', ('"' + $i.QuietUninstall + '"') -WindowStyle Hidden -Wait
        }
    }
    Set-Status 'Installing AutoHotkey for all users...'
    Write-Log 'Installing AutoHotkey for all users (Windows asks for permission)...'
    $code = Invoke-WingetElevated (@('install') + $base + @('--scope', 'machine', '--force', '--accept-package-agreements'))
    $ahk = Find-AutoHotkeyExe
    if ($ahk -and $ahk.UiAccess) {
        Write-Log 'AutoHotkey for all users is installed: the shortcuts work in administrator windows too.'
        return $true
    }
    if (-not $ahk) {
        # For example when the Windows permission was refused: put AutoHotkey back for this user.
        Write-Log "AutoHotkey for all users was not installed (winget exit code $code), so it is installed again for your user."
        [void](Invoke-Winget (@('install') + $base + @('--accept-package-agreements')))
    } else {
        Write-Log "AutoHotkey for all users was not installed (winget exit code $code). To do it by hand: uninstall AutoHotkey in Windows Settings > Apps, click Scan Again here, and install it from the list."
    }
    $ui.DetailsCard.Visibility = 'Visible'; $ui.BtnDetails.Content = 'Hide'
    return $false
}

function Get-OneStatus([string]$id) {
    return @(Get-ComponentStatus -List (@($Components) + @($RetiredComponents)) | Where-Object { $_.Component.Id -eq $id })[0]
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

$LogAction = { param($line) Write-Log $line }
$RestoreCheckText = 'Also put back the PowerToys remaps and startup scripts that win-macnifier turned off'

$ui.BtnInstall.Add_Click({
    $rows = @($CheckBoxes.Values | Where-Object { $_.IsChecked -and $_.IsEnabled } | ForEach-Object { $_.Tag })
    $fixes = @($FixBoxes | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag })
    if ($rows.Count -eq 0 -and $fixes.Count -eq 0) { Set-Status 'Nothing to do. Check a component first.'; return }

    # Add required components that are neither installed nor checked (e.g. AutoHotkey for the shortcuts).
    foreach ($row in @($rows)) {
        if ($row.Component.Requires) {
            $req = $CheckBoxes[$row.Component.Requires].Tag
            if (-not $req.Installed -and @($rows | Where-Object { $_.Component.Id -eq $req.Component.Id }).Count -eq 0) {
                $rows = @($req) + $rows
                Write-Log "$($row.Component.Name) needs $($req.Component.Name), so it is installed too."
            }
        }
    }
    $wingetRows = @($rows | Where-Object { $_.Component.Kind -eq 'winget' })
    $localRows = @($rows | Where-Object { $_.Component.Kind -eq 'local' })
    if ($wingetRows.Count -gt 0 -and -not (Test-Winget)) {
        [void](Show-MacDialog -Owner $window -Heading 'winget was not found' -Message 'Install "App Installer" from the Microsoft Store, then click Scan Again.')
        return
    }
    Set-Busy $true
    try {
        # Installing AutoHotkey can close the running shortcuts; they are started again at the end.
        $shortcutsWereRunning = [bool](Get-ShortcutsProcess)
        $ahkChanged = @($wingetRows | Where-Object { $_.Component.Id -eq 'autohotkey' }).Count -gt 0
        $state = Get-State
        foreach ($row in $wingetRows) {
            $c = $row.Component
            Set-Status "Installing $($c.Name)..."
            Write-Log "Installing $($c.Name) with winget ($($c.WingetId))..."
            $code = Install-WingetPackage $c.WingetId $c.Scope
            if ((Get-OneStatus $c.Id).Installed) {
                Write-Log "$($c.Name): installed."
                $state.InstalledByUs = @($state.InstalledByUs) + $c.Id
                Save-State $state
            } else {
                Write-Log "$($c.Name): installation did not finish (winget exit code $code)."
                $ui.DetailsCard.Visibility = 'Visible'; $ui.BtnDetails.Content = 'Hide'
            }
        }
        foreach ($fix in $fixes) {
            Set-Status 'Applying fixes...'
            try {
                switch ($fix.FixId) {
                    'powertoys-remaps' { Move-PowerToysRemaps $LogAction }
                    'startup-ahk'      { Disable-StartupAhk $fix.Data $LogAction }
                    'ahk-machine'      { [void](Install-AhkForAllUsers); $ahkChanged = $true }
                }
            } catch { Write-Log "Could not apply a fix: $($_.Exception.Message)" }
        }
        foreach ($row in $localRows) {
            $c = $row.Component
            Set-Status "Installing $($c.Name)..."
            try {
                if ($c.Requires -and -not (Get-OneStatus $c.Requires).Installed) {
                    Write-Log "$($c.Name): skipped, $((Get-Component $c.Requires).Name) is not installed."
                    continue
                }
                switch ($c.Id) { 'shortcuts' { Install-Shortcuts $LogAction } }
                $state.InstalledByUs = @($state.InstalledByUs) + $c.Id
                Save-State $state
            } catch {
                Write-Log "$($c.Name): installation failed: $($_.Exception.Message)"
                $ui.DetailsCard.Visibility = 'Visible'; $ui.BtnDetails.Content = 'Hide'
            }
        }
        # Shortcuts that are installed but were not part of this install: start them again (with the AutoHotkey
        # build there is now) if AutoHotkey changed or if they stopped while it was being installed.
        $shortcutsDone = @($localRows | Where-Object { $_.Component.Id -eq 'shortcuts' }).Count -gt 0
        if ((Test-Path $ShortcutsScript) -and -not $shortcutsDone -and
            ($ahkChanged -or ($shortcutsWereRunning -and -not (Get-ShortcutsProcess)))) {
            Set-Status 'Starting the shortcuts again...'
            try { Install-Shortcuts $LogAction } catch { Write-Log "Could not start the shortcuts again: $($_.Exception.Message)" }
        }
        Update-Scan
        Set-Status 'Done.'
    } finally { Set-Busy $false }
})

# Removes every component that this installer installed itself; tools that were already on the PC stay.
# Also offers to restore what the fixes turned off.
$ui.BtnRemove.Add_Click({
    $state = Get-State
    $removable = @(@($Components) + @($RetiredComponents) | Where-Object { $state.InstalledByUs -contains $_.Id })
    $hasBackups = Test-HasBackups
    if ($removable.Count -eq 0 -and -not $hasBackups) {
        [void](Show-MacDialog -Owner $window -Heading 'Nothing to remove' `
            -Message 'win-macnifier has not installed anything on this PC. Tools that were here before are never removed.')
        return
    }
    if ($removable.Count -gt 0) {
        $names = ($removable | ForEach-Object { $_.Name }) -join ', '
        $answer = Show-MacDialog -Owner $window -Heading 'Remove what win-macnifier installed?' `
            -Message "$names. Tools that were already on this PC are not touched." -Primary 'Remove' -Secondary 'Cancel' -Destructive `
            -CheckText $(if ($hasBackups) { $RestoreCheckText } else { '' })
        if ($answer.Button -ne 'Primary') { return }
        $restore = $hasBackups -and $answer.Checked
    } else {
        $answer = Show-MacDialog -Owner $window -Heading 'Put back what win-macnifier turned off?' `
            -Message 'The PowerToys remaps and startup scripts that win-macnifier moved away are restored.' -Primary 'Restore' -Secondary 'Cancel'
        if ($answer.Button -ne 'Primary') { return }
        $restore = $true
    }
    Set-Busy $true
    try {
        # Local components first: they depend on the winget ones.
        foreach ($c in @($removable | Sort-Object { if ($_.Kind -eq 'local') { 0 } else { 1 } })) {
            Set-Status "Removing $($c.Name)..."
            Write-Log "Removing $($c.Name)..."
            try {
                if ($c.Kind -eq 'local') {
                    switch ($c.Id) { 'shortcuts' { Uninstall-Shortcuts $LogAction } }
                    $done = $true
                } else {
                    $code = Invoke-Winget @('uninstall', '--id', $c.WingetId, '--exact', '--silent',
                        '--accept-source-agreements', '--disable-interactivity')
                    $done = -not (Get-OneStatus $c.Id).Installed
                    if (-not $done) { Write-Log "$($c.Name): removal did not finish (winget exit code $code)." }
                }
                if ($done) {
                    Write-Log "$($c.Name): removed."
                    $state.InstalledByUs = @($state.InstalledByUs | Where-Object { $_ -ne $c.Id })
                    Save-State $state
                }
            } catch { Write-Log "$($c.Name): removal failed: $($_.Exception.Message)" }
        }
        if ($restore) {
            try { Restore-Backups $LogAction } catch { Write-Log "Restore failed: $($_.Exception.Message)" }
        }
        Update-Scan
        Set-Status 'Done.'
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
            # The two kinds of dialog over the window, to review their look too: <name>-dialog.png, <name>-notice.png
            $base = Join-Path ([System.IO.Path]::GetDirectoryName($Screenshot)) ([System.IO.Path]::GetFileNameWithoutExtension($Screenshot))
            [void](Show-MacDialog -Owner $window -Heading 'Remove what win-macnifier installed?' `
                -Message 'Mac-style shortcuts, AutoHotkey v2. Tools that were already on this PC are not touched.' `
                -Primary 'Remove' -Secondary 'Cancel' -Destructive -CheckText $RestoreCheckText -ScreenshotPath "$base-dialog.png")
            [void](Show-MacDialog -Owner $window -Heading 'winget was not found' `
                -Message 'Install "App Installer" from the Microsoft Store, then click Scan Again.' -ScreenshotPath "$base-notice.png")
            $window.Close()
        })
        $script:ShotTimer.Start()
    }
})

[void]$window.ShowDialog()
