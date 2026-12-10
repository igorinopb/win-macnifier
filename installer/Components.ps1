# win-macnifier installer logic: components, scan, conflicts and the install / remove / fix actions.
# Dot-sourced by Setup.ps1. No UI code here. Original work, MIT license.

$RepoRoot  = Split-Path $PSScriptRoot -Parent
$AppRoot   = Join-Path $env:LOCALAPPDATA 'win-macnifier'
$AppDir    = Join-Path $AppRoot 'app'
$BackupDir = Join-Path $AppRoot 'backup'
$StateFile = Join-Path $AppRoot 'state.json'

$ShortcutsScriptName = 'win-macnifier-shortcuts.ahk'
$ShortcutsScript     = Join-Path $AppDir "shortcuts\$ShortcutsScriptName"
$StartupLinkName     = 'win-macnifier shortcuts.lnk'
$KbmFile = Join-Path $env:LOCALAPPDATA 'Microsoft\PowerToys\Keyboard Manager\default.json'

# --------------------------------------------------------------------------------------------
# State: what this installer installed or turned off (so removal never touches anything else)
# --------------------------------------------------------------------------------------------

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
    if (-not (Test-Path $AppRoot)) { New-Item -ItemType Directory -Path $AppRoot | Out-Null }
    [pscustomobject]@{ InstalledByUs = @($state.InstalledByUs | Sort-Object -Unique) } |
        ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8
}

# --------------------------------------------------------------------------------------------
# Components
# --------------------------------------------------------------------------------------------

$Components = @(
    [pscustomobject]@{
        Id = 'powertoys'; Kind = 'winget'; Name = 'PowerToys'; Provider = 'Microsoft (MIT)'
        WingetId = 'Microsoft.PowerToys'; NamePattern = '^PowerToys'; MinMajor = 0; Optional = $false; Requires = ''
        Description = 'Spotlight-like search (Command Palette), Quick Look (Peek), window zones (FancyZones).'
    },
    [pscustomobject]@{
        Id = 'autohotkey'; Kind = 'winget'; Name = 'AutoHotkey v2'; Provider = 'AutoHotkey (GPL-2.0)'
        WingetId = 'AutoHotkey.AutoHotkey'; NamePattern = '^AutoHotkey'; MinMajor = 2; Optional = $false; Requires = ''
        Description = 'Runs the win-macnifier shortcuts.'
    },
    [pscustomobject]@{
        Id = 'shortcuts'; Kind = 'local'; Name = 'Mac-style shortcuts'; Provider = 'win-macnifier (MIT)'
        WingetId = ''; NamePattern = ''; MinMajor = 0; Optional = $false; Requires = 'autohotkey'
        Description = 'Win works like Cmd (copy, paste, tabs, quit...) and Alt like Option. Win+Shift+V opens the clipboard history. Starts with Windows.'
    },
    [pscustomobject]@{
        Id = 'windhawk'; Kind = 'winget'; Name = 'Windhawk'; Provider = 'Ramen Software (GPL-3.0)'
        WingetId = 'RamenSoftware.Windhawk'; NamePattern = '^Windhawk'; MinMajor = 0; Optional = $true; Requires = ''
        Description = 'Optional. Mods such as window buttons on the left.'
    }
)

function Get-Component([string]$id) { return @($Components | Where-Object { $_.Id -eq $id })[0] }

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

# True when the installed copy of the shortcuts differs from the copy in this download.
function Test-ShortcutsOutdated {
    foreach ($name in @($ShortcutsScriptName, 'shortcuts.ini')) {
        $src = Join-Path $RepoRoot "shortcuts\$name"
        $dst = Join-Path $AppDir "shortcuts\$name"
        if (-not (Test-Path $dst)) { return $true }
        if ((Get-FileHash $src).Hash -ne (Get-FileHash $dst).Hash) { return $true }
    }
    return $false
}

# One row per component. Pill is what the UI shows: Installed / Update / Missing / Old.
function Get-ComponentStatus {
    $programs = @(Get-InstalledPrograms)
    $state = Get-State
    foreach ($c in $Components) {
        $installed = $false
        $outdated = $false
        $status = 'Not installed'
        $pill = 'Missing'
        if ($c.Kind -eq 'winget') {
            $best = $null
            foreach ($p in @($programs | Where-Object { $_.Name -match $c.NamePattern })) {
                if (-not $best -or (Get-MajorVersion $p.Version) -gt (Get-MajorVersion $best.Version)) { $best = $p }
            }
            if ($best) {
                $major = Get-MajorVersion $best.Version
                if ($c.MinMajor -gt 0 -and $major -ge 0 -and $major -lt $c.MinMajor) {
                    $status = "Found version $($best.Version); version $($c.MinMajor) or newer is needed"
                    $pill = 'Old'
                } else {
                    $installed = $true
                    $pill = 'Installed'
                    $status = 'Installed'
                    if ($best.Version) { $status += " $($best.Version)" }
                }
            }
        } elseif ($c.Id -eq 'shortcuts') {
            if (Test-Path $ShortcutsScript) {
                $installed = $true
                $outdated = Test-ShortcutsOutdated
                if ($outdated) { $status = 'Update available'; $pill = 'Update' } else { $status = 'Installed'; $pill = 'Installed' }
            }
        }
        $selectable = (-not $installed) -or $outdated
        [pscustomobject]@{
            Component    = $c
            Installed    = $installed
            Outdated     = $outdated
            Selectable   = $selectable
            Status       = $status
            Pill         = $pill
            ByUs         = ($state.InstalledByUs -contains $c.Id)
            CheckDefault = $selectable -and (-not $c.Optional)
        }
    }
}

# --------------------------------------------------------------------------------------------
# Shortcut list helpers
# --------------------------------------------------------------------------------------------

# Minimal INI reader: returns an ordered dictionary of section name -> hashtable of key = value.
function Read-Ini([string]$path) {
    $result = [ordered]@{}
    $section = $null
    foreach ($line in Get-Content -Path $path) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith(';')) { continue }
        if ($t -match '^\[(.+)\]$') { $section = $Matches[1]; $result[$section] = @{}; continue }
        if ($section -and $t -match '^([^=]+)=(.*)$') { $result[$section][$Matches[1].Trim()] = $Matches[2].Trim() }
    }
    return $result
}

# Turns a PowerToys key list ("91;67") into a comparable form where left/right modifiers are the same.
function ConvertTo-KeyChord([string]$vkList) {
    $parts = foreach ($k in ($vkList -split ';')) {
        switch ($k.Trim()) {
            { $_ -in '91', '92' }        { 'Win' }
            { $_ -in '16', '160', '161' } { 'Shift' }
            { $_ -in '17', '162', '163' } { 'Ctrl' }
            { $_ -in '18', '164', '165' } { 'Alt' }
            ''                            { }
            default                       { $_ }
        }
    }
    return (@($parts | Sort-Object) -join '+')
}

function Get-OurKeyChords {
    $set = @{}
    $ini = Read-Ini (Join-Path $RepoRoot 'shortcuts\shortcuts.ini')
    foreach ($id in $ini.Keys) {
        if ($ini[$id].ContainsKey('vk')) { $set[(ConvertTo-KeyChord $ini[$id]['vk'])] = $id }
    }
    return $set
}

# --------------------------------------------------------------------------------------------
# Conflicts. Each one has Text, and optionally FixLabel + FixId (an action the user can tick).
# --------------------------------------------------------------------------------------------

function New-Conflict([string]$text, [string]$fixLabel = '', [string]$fixId = '', $data = $null) {
    return [pscustomobject]@{ Text = $text; FixLabel = $fixLabel; FixId = $fixId; Data = $data }
}

function Get-StartupAhkScripts {
    $found = @()
    $shell = $null
    try { $shell = New-Object -ComObject WScript.Shell } catch { }
    foreach ($dir in @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup'))) {
        if (-not $dir -or -not (Test-Path $dir)) { continue }
        foreach ($f in Get-ChildItem -Path $dir -File -ErrorAction SilentlyContinue) {
            if ($f.Name -eq $StartupLinkName) { continue }
            $script = $null
            if ($f.Extension -ieq '.ahk') { $script = $f.FullName }
            elseif ($f.Extension -ieq '.lnk' -and $shell) {
                try {
                    $lnk = $shell.CreateShortcut($f.FullName)
                    if ($lnk.TargetPath -like '*.ahk') { $script = $lnk.TargetPath }
                    elseif ($lnk.Arguments -match '"?([^"]+\.ahk)"?') { $script = $Matches[1] }
                } catch { }
            }
            if ($script) { $found += [pscustomobject]@{ Entry = $f.FullName; Script = $script } }
        }
    }
    return $found
}

function Get-AhkProcesses {
    return @(Get-CimInstance Win32_Process -Filter "Name LIKE 'AutoHotkey%'" -ErrorAction SilentlyContinue |
        Where-Object { -not $_.CommandLine -or $_.CommandLine -notlike "*$ShortcutsScriptName*" })
}

function Get-Conflicts {
    $conflicts = New-Object System.Collections.Generic.List[object]

    # 1. PowerToys Keyboard Manager remaps.
    if (Test-Path $KbmFile) {
        try {
            $json = Get-Content -Path $KbmFile -Raw | ConvertFrom-Json
            $ours = Get-OurKeyChords
            $overlap = 0
            $otherWin = 0
            if ($json.PSObject.Properties['remapShortcuts'] -and $json.remapShortcuts.PSObject.Properties['global']) {
                foreach ($r in @($json.remapShortcuts.global)) {
                    $chord = ConvertTo-KeyChord ([string]$r.originalKeys)
                    if ($ours.ContainsKey($chord)) { $overlap++ }
                    elseif ($chord -match '(^|\+)Win(\+|$)') { $otherWin++ }
                }
            }
            if ($overlap -gt 0) {
                $conflicts.Add((New-Conflict "PowerToys Keyboard Manager has $overlap remap(s) on the same keys as the win-macnifier shortcuts." `
                    'Turn those remaps off (a backup is kept; Remove... restores it)' 'powertoys-remaps'))
            }
            if ($otherWin -gt 0) {
                $conflicts.Add((New-Conflict "PowerToys Keyboard Manager has $otherWin other Win-key remap(s). They are kept."))
            }
            if ($json.PSObject.Properties['remapKeys'] -and $json.remapKeys.PSObject.Properties['inProcess']) {
                foreach ($r in @($json.remapKeys.inProcess)) {
                    if ((ConvertTo-KeyChord ([string]$r.originalKeys)) -eq 'Win') {
                        $conflicts.Add((New-Conflict 'PowerToys Keyboard Manager remaps the Win key itself. The Win shortcuts will not work until that remap is removed in PowerToys.'))
                        break
                    }
                }
            }
        } catch {
            $conflicts.Add((New-Conflict 'PowerToys Keyboard Manager settings exist but could not be read.'))
        }
    }

    # 2. AutoHotkey scripts that start with Windows.
    foreach ($s in Get-StartupAhkScripts) {
        $name = Split-Path $s.Entry -Leaf
        $conflicts.Add((New-Conflict "AutoHotkey script starts with Windows: $name. Its hotkeys may overlap." `
            'Stop it and take it out of Startup (kept in a backup; Remove... restores it)' 'startup-ahk' $s))
    }

    # 3. Other AutoHotkey scripts that are running right now.
    $startupScripts = @(Get-StartupAhkScripts | ForEach-Object { $_.Script })
    $others = @(Get-AhkProcesses | Where-Object {
        $cmd = [string]$_.CommandLine
        -not @($startupScripts | Where-Object { $cmd -like "*$_*" }).Count
    })
    if ($others.Count -gt 0) {
        $conflicts.Add((New-Conflict "$($others.Count) other AutoHotkey script(s) are running. Check that they do not use the same keys."))
    }

    # 4. Clipboard managers.
    $watch = @{ 'Ditto' = 'Ditto'; 'CopyQ' = 'CopyQ'; 'ClipboardFusion' = 'ClipboardFusion'; 'ClipAngel' = 'Clip Angel' }
    $running = @(Get-Process -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique)
    foreach ($key in $watch.Keys) {
        if (@($running | Where-Object { $_ -like "$key*" }).Count -gt 0) {
            $conflicts.Add((New-Conflict "$($watch[$key]) (clipboard manager) is running. Its hotkeys may overlap Win+V."))
        }
    }

    # 5. A system-wide scancode map (SharpKeys, KeyTweak and similar tools write it).
    try {
        $layout = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Keyboard Layout' -ErrorAction Stop
        if ($layout.PSObject.Properties['Scancode Map']) {
            $conflicts.Add((New-Conflict 'A system-wide key remap (Scancode Map, e.g. from SharpKeys) is active.'))
        }
    } catch { }

    return ,$conflicts
}

# --------------------------------------------------------------------------------------------
# Actions. Each takes a $log scriptblock that receives one line of text.
# --------------------------------------------------------------------------------------------

function Get-TimeStamp { return (Get-Date -Format 'yyyyMMdd-HHmmss') }

function Write-Utf8NoBom([string]$path, [string]$text) {
    [System.IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
}

function Restart-PowerToys($log) {
    $runner = @(Get-Process -Name 'PowerToys' -ErrorAction SilentlyContinue)[0]
    if (-not $runner) { return }
    $path = $runner.Path
    & $log 'Restarting PowerToys so it reloads the remaps...'
    Get-Process -Name 'PowerToys', 'PowerToys.*' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 800
    if ($path) { Start-Process -FilePath $path }
}

function Disable-PowerToysRemaps($log) {
    if (-not (Test-Path $KbmFile)) { return }
    $dir = Join-Path $BackupDir 'powertoys'
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Copy-Item -Path $KbmFile -Destination (Join-Path $dir ("default-{0}.json" -f (Get-TimeStamp)))
    $json = Get-Content -Path $KbmFile -Raw | ConvertFrom-Json
    $ours = Get-OurKeyChords
    $keep = @($json.remapShortcuts.global | Where-Object { -not $ours.ContainsKey((ConvertTo-KeyChord ([string]$_.originalKeys))) })
    $removed = @($json.remapShortcuts.global).Count - $keep.Count
    $json.remapShortcuts.global = $keep
    Write-Utf8NoBom $KbmFile ($json | ConvertTo-Json -Depth 20)
    & $log "PowerToys: turned off $removed overlapping remap(s). Backup in $dir."
    Restart-PowerToys $log
}

function Stop-AhkScript([string]$scriptPath) {
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name LIKE 'AutoHotkey%'" -ErrorAction SilentlyContinue)) {
        if ($p.CommandLine -and $p.CommandLine -like "*$scriptPath*") {
            Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
        }
    }
}

function Disable-StartupAhk($entry, $log) {
    $dir = Join-Path $BackupDir 'startup'
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Stop-AhkScript $entry.Script
    $record = [pscustomobject]@{ From = $entry.Entry }
    Move-Item -Path $entry.Entry -Destination $dir -Force
    $records = @()
    $list = Join-Path $dir 'moved.json'
    if (Test-Path $list) { $records = @(Get-Content $list -Raw | ConvertFrom-Json) }
    $records += $record
    ConvertTo-Json -InputObject @($records) | Set-Content -Path $list -Encoding UTF8
    & $log "Stopped and moved out of Startup: $(Split-Path $entry.Entry -Leaf). Backup in $dir."
}

function Find-AutoHotkeyExe {
    $candidates = @(
        (Join-Path $env:ProgramFiles 'AutoHotkey\v2\AutoHotkey64.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\AutoHotkey\v2\AutoHotkey64.exe')
    )
    foreach ($c in $candidates) { if (Test-Path $c) { return $c } }
    return $null
}

function Install-Shortcuts($log) {
    Stop-AhkScript $ShortcutsScriptName
    $dst = Join-Path $AppDir 'shortcuts'
    New-Item -ItemType Directory -Path $dst -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $AppDir 'assets') -Force | Out-Null
    Copy-Item -Path (Join-Path $RepoRoot "shortcuts\$ShortcutsScriptName"), (Join-Path $RepoRoot 'shortcuts\shortcuts.ini') -Destination $dst -Force
    Copy-Item -Path (Join-Path $RepoRoot 'assets\icon.ico') -Destination (Join-Path $AppDir 'assets') -Force

    $exe = Find-AutoHotkeyExe
    $shell = New-Object -ComObject WScript.Shell
    $link = $shell.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Startup')) $StartupLinkName))
    if ($exe) { $link.TargetPath = $exe; $link.Arguments = '"' + $ShortcutsScript + '"' }
    else { $link.TargetPath = $ShortcutsScript }
    $link.WorkingDirectory = $dst
    $link.IconLocation = (Join-Path $AppDir 'assets\icon.ico')
    $link.Description = 'win-macnifier shortcuts'
    $link.Save()

    if ($exe) { Start-Process -FilePath $exe -ArgumentList ('"' + $ShortcutsScript + '"') }
    else { Start-Process -FilePath $ShortcutsScript }
    & $log 'Mac-style shortcuts installed, started, and set to start with Windows.'
}

function Uninstall-Shortcuts($log) {
    Stop-AhkScript $ShortcutsScriptName
    $link = Join-Path ([Environment]::GetFolderPath('Startup')) $StartupLinkName
    if (Test-Path $link) { Remove-Item $link -Force }
    $dir = Join-Path $AppDir 'shortcuts'
    if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
    & $log 'Mac-style shortcuts removed. Your on/off choices are kept in %APPDATA%\win-macnifier.'
}

function Test-HasBackups {
    $pt = Join-Path $BackupDir 'powertoys'
    $st = Join-Path $BackupDir 'startup\moved.json'
    return ((Test-Path $pt) -and @(Get-ChildItem $pt -Filter 'default-*.json').Count -gt 0) -or (Test-Path $st)
}

# Puts back what the fixes turned off: the oldest PowerToys backup (the state before win-macnifier) and
# the startup scripts that were moved.
function Restore-Backups($log) {
    $pt = Join-Path $BackupDir 'powertoys'
    if (Test-Path $pt) {
        $first = @(Get-ChildItem $pt -Filter 'default-*.json' | Sort-Object Name)[0]
        if ($first) {
            Copy-Item -Path $first.FullName -Destination $KbmFile -Force
            Remove-Item $pt -Recurse -Force
            & $log 'PowerToys remaps restored.'
            Restart-PowerToys $log
        }
    }
    $list = Join-Path $BackupDir 'startup\moved.json'
    if (Test-Path $list) {
        foreach ($r in @(Get-Content $list -Raw | ConvertFrom-Json)) {
            $file = Join-Path (Join-Path $BackupDir 'startup') (Split-Path $r.From -Leaf)
            if (Test-Path $file) {
                Move-Item -Path $file -Destination $r.From -Force
                Start-Process -FilePath $r.From
                & $log "Restored to Startup and started: $(Split-Path $r.From -Leaf)."
            }
        }
        Remove-Item $list -Force
    }
}
