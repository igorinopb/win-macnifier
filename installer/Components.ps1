# win-macnifier installer logic: components, scan, conflicts and the install / remove / fix actions.
# Dot-sourced by Setup.ps1 and the tests. No UI code here. Original work, MIT license.

$RepoRoot  = Split-Path $PSScriptRoot -Parent
$AppRoot   = Join-Path $env:LOCALAPPDATA 'win-macnifier'
$AppDir    = Join-Path $AppRoot 'app'
$BackupDir = Join-Path $AppRoot 'backup'
$StateFile = Join-Path $AppRoot 'state.json'
$UserFile  = Join-Path $env:APPDATA 'win-macnifier\shortcuts.ini'

$ShortcutsScriptName = 'win-macnifier-shortcuts.ahk'
$ShortcutsScript     = Join-Path $AppDir "shortcuts\$ShortcutsScriptName"
$DefaultsIni         = Join-Path $RepoRoot 'shortcuts\shortcuts.ini'
$StartupLinkName     = 'win-macnifier shortcuts.lnk'
$KbmDir         = Join-Path $env:LOCALAPPDATA 'Microsoft\PowerToys\Keyboard Manager'
$KbmFile        = Join-Path $KbmDir 'default.json'
# Keyboard Manager keeps its remaps in a profile file named by settings.json (normally default.json).
try {
    $kbmSettings = Get-Content -Path (Join-Path $KbmDir 'settings.json') -Raw -ErrorAction Stop | ConvertFrom-Json
    $profileName = [string]$kbmSettings.properties.activeConfiguration.value
    if ($profileName -and (Test-Path (Join-Path $KbmDir "$profileName.json"))) { $KbmFile = Join-Path $KbmDir "$profileName.json" }
} catch { }
$PtSettingsFile = Join-Path $env:LOCALAPPDATA 'Microsoft\PowerToys\settings.json'

# --------------------------------------------------------------------------------------------
# State: what this installer installed (so removal never touches anything else)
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

# Scope: the winget scope to ask for first ('' = winget's choice). AutoHotkey for all users has UI Access,
# which the shortcuts need to work in administrator windows.
$Components = @(
    [pscustomobject]@{
        Id = 'powertoys'; Kind = 'winget'; Name = 'PowerToys'; Provider = 'Microsoft (MIT)'
        WingetId = 'Microsoft.PowerToys'; NamePattern = '^PowerToys'; MinMajor = 0; Optional = $false; Requires = ''; Scope = ''
        Description = 'Spotlight-like search (Command Palette), Quick Look (Peek), window zones (FancyZones).'
    },
    [pscustomobject]@{
        Id = 'autohotkey'; Kind = 'winget'; Name = 'AutoHotkey v2'; Provider = 'AutoHotkey (GPL-2.0)'
        WingetId = 'AutoHotkey.AutoHotkey'; NamePattern = '^AutoHotkey'; MinMajor = 2; Optional = $false; Requires = ''; Scope = 'machine'
        Description = 'Runs the win-macnifier shortcuts.'
    },
    [pscustomobject]@{
        Id = 'shortcuts'; Kind = 'local'; Name = 'Mac-style shortcuts'; Provider = 'win-macnifier (MIT)'
        WingetId = ''; NamePattern = ''; MinMajor = 0; Optional = $false; Requires = 'autohotkey'; Scope = ''
        Description = 'Win works like Cmd (copy, paste, tabs, quit...) and Alt like Option (Alt+C types c with cedilla). Win+Shift+V opens the clipboard history. Starts with Windows.'
    }
)

# Components that earlier versions could install and this one no longer offers. They are never scanned or
# installed, but Remove... still uninstalls them when this installer put them on the PC, so nothing is left behind.
# Windhawk was only offered for a mod that moves the window buttons to the left, which was dropped as unreliable.
$RetiredComponents = @(
    [pscustomobject]@{
        Id = 'windhawk'; Kind = 'winget'; Name = 'Windhawk'; Provider = 'Ramen Software (GPL-3.0)'
        WingetId = 'RamenSoftware.Windhawk'; NamePattern = '^Windhawk'; MinMajor = 0; Optional = $true; Requires = ''; Scope = ''
        Description = 'No longer offered.'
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

# True when the installed copy of the shortcuts differs from the copy in this download, or when its startup
# entry does not use the AutoHotkey that is installed now (for example after AutoHotkey moved to all users).
function Test-ShortcutsOutdated {
    foreach ($name in @($ShortcutsScriptName, 'shortcuts.ini')) {
        $src = Join-Path $RepoRoot "shortcuts\$name"
        $dst = Join-Path $AppDir "shortcuts\$name"
        if (-not (Test-Path $dst)) { return $true }
        if ((Get-FileHash $src).Hash -ne (Get-FileHash $dst).Hash) { return $true }
    }
    $linkPath = Join-Path ([Environment]::GetFolderPath('Startup')) $StartupLinkName
    if (-not (Test-Path $linkPath)) { return $true }
    $ahk = Find-AutoHotkeyExe
    if ($ahk) {
        try {
            $target = (New-Object -ComObject WScript.Shell).CreateShortcut($linkPath).TargetPath
            if (-not $target -or (Split-Path $target -Parent) -ne (Split-Path $ahk.Path -Parent)) { return $true }
        } catch { }
    }
    return $false
}

# One row per component. Pill is what the UI shows: Installed / Update / Missing / Old.
# -List checks other components (for example retired ones, after Remove...) instead of the offered ones.
function Get-ComponentStatus {
    param($List = $Components)
    $programs = @(Get-InstalledPrograms)
    $state = Get-State
    foreach ($c in $List) {
        $installed = $false
        $outdated = $false
        $status = 'Not installed'
        $pill = 'Missing'
        if ($c.Kind -eq 'winget') {
            $best = $null
            foreach ($p in @($programs | Where-Object { $_.Name -match $c.NamePattern })) {
                if (-not $best -or (Get-MajorVersion $p.Version) -gt (Get-MajorVersion $best.Version)) { $best = $p }
            }
            # AutoHotkey can run the shortcuts without an entry in the list of installed programs (for example
            # a copy that was unpacked by hand, or an entry with a different name), so the program file counts too.
            if ($c.Id -eq 'autohotkey') {
                $exe = Find-AutoHotkeyExe
                if ($exe -and (-not $best -or (Get-MajorVersion $best.Version) -lt $c.MinMajor)) {
                    $best = [pscustomobject]@{ Name = 'AutoHotkey'; Version = $exe.Version }
                }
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
                if ($outdated) { $status = 'Update available'; $pill = 'Update' }
                elseif (-not (Get-ShortcutsProcess)) {
                    # Installed but not running: selectable, so Install starts them again.
                    $status = 'Installed, not running'; $pill = 'Stopped'; $outdated = $true
                }
                else { $status = 'Installed'; $pill = 'Installed' }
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
# INI files
# --------------------------------------------------------------------------------------------

# Minimal INI reader: an ordered dictionary of section name -> ordered dictionary of key = value.
# Surrounding double quotes are removed from values, as Windows does.
function Read-Ini([string]$path) {
    $result = [ordered]@{}
    if (-not (Test-Path $path)) { return $result }
    $section = $null
    foreach ($line in Get-Content -Path $path) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith(';')) { continue }
        if ($t -match '^\[(.+)\]$') {
            $section = $Matches[1]
            if (-not $result.Contains($section)) { $result[$section] = [ordered]@{} }
            continue
        }
        if ($section -and $t -match '^([^=]+)=(.*)$') {
            $value = $Matches[2].Trim()
            if ($value.Length -ge 2 -and $value.StartsWith('"') -and $value.EndsWith('"')) { $value = $value.Substring(1, $value.Length - 2) }
            $result[$section][$Matches[1].Trim()] = $value
        }
    }
    return $result
}

# Writes an INI file as UTF-16 with a byte order mark: the format Windows and AutoHotkey read best,
# and it keeps any character (for example in a text shortcut).
function Write-Ini([string]$path, $data, [string[]]$header = @()) {
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($h in $header) { $lines.Add($h) }
    foreach ($section in $data.Keys) {
        $lines.Add("[$section]")
        foreach ($key in $data[$section].Keys) {
            $value = [string]$data[$section][$key]
            if ($value -ne $value.Trim()) { $value = '"' + $value + '"' }
            $lines.Add("$key=$value")
        }
        $lines.Add('')
    }
    $dir = Split-Path $path -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllLines($path, $lines, [System.Text.Encoding]::Unicode)
}

$UserFileHeader = @(
    '; win-macnifier: your own shortcut choices (this file is yours; win-macnifier never ships it).',
    '; [enabled] turns shortcuts on (1) or off (0) by id. Other sections add or change shortcuts;',
    '; the fields are described in the shortcuts.ini that comes with win-macnifier.'
)

# --------------------------------------------------------------------------------------------
# Keys: PowerToys virtual-key lists ("91;160;83") to readable names and AutoHotkey syntax
# --------------------------------------------------------------------------------------------

# 260 (0x104) is the code PowerToys uses for "Win, left or right" (Windows itself has no such key code).
$ModifierInfo = @{
    91  = @{ Kind = 'Win';   Hotkey = '#'; Send = 'LWin';   Label = 'Win' }
    92  = @{ Kind = 'Win';   Hotkey = '#'; Send = 'RWin';   Label = 'Win' }
    260 = @{ Kind = 'Win';   Hotkey = '#'; Send = 'LWin';   Label = 'Win' }
    16  = @{ Kind = 'Shift'; Hotkey = '+'; Send = 'Shift';  Label = 'Shift' }
    160 = @{ Kind = 'Shift'; Hotkey = '+'; Send = 'LShift'; Label = 'Shift' }
    161 = @{ Kind = 'Shift'; Hotkey = '+'; Send = 'RShift'; Label = 'Shift' }
    17  = @{ Kind = 'Ctrl';  Hotkey = '^'; Send = 'Ctrl';   Label = 'Ctrl' }
    162 = @{ Kind = 'Ctrl';  Hotkey = '^'; Send = 'LCtrl';  Label = 'Ctrl' }
    163 = @{ Kind = 'Ctrl';  Hotkey = '^'; Send = 'RCtrl';  Label = 'Ctrl' }
    18  = @{ Kind = 'Alt';   Hotkey = '!'; Send = 'Alt';    Label = 'Alt' }
    164 = @{ Kind = 'Alt';   Hotkey = '!'; Send = 'LAlt';   Label = 'Alt' }
    165 = @{ Kind = 'Alt';   Hotkey = '!'; Send = 'RAlt';   Label = 'AltGr' }
}

$KeyNames = @{
    8 = 'Backspace'; 9 = 'Tab'; 13 = 'Enter'; 19 = 'Pause'; 20 = 'CapsLock'; 27 = 'Escape'; 32 = 'Space'
    33 = 'PgUp'; 34 = 'PgDn'; 35 = 'End'; 36 = 'Home'; 37 = 'Left'; 38 = 'Up'; 39 = 'Right'; 40 = 'Down'
    44 = 'PrintScreen'; 45 = 'Insert'; 46 = 'Delete'; 93 = 'AppsKey'
}
$KeyLabels = @{ 186 = ';'; 187 = '='; 188 = ','; 189 = '-'; 190 = '.'; 191 = '/'; 192 = '`'; 219 = '['; 220 = '\'; 221 = ']'; 222 = "'"; 256 = 'Disable' }
# PowerToys stores "Disable" (the keys do nothing) as this code.
$VkDisabled = '256'

# AutoHotkey name of a non-modifier key.
function Get-AhkKeyName([int]$vk) {
    if ($vk -ge 65 -and $vk -le 90) { return ([string][char]$vk).ToLower() }
    if ($vk -ge 48 -and $vk -le 57) { return [string][char]$vk }
    if ($vk -ge 112 -and $vk -le 135) { return 'F' + ($vk - 111) }
    if ($KeyNames.ContainsKey($vk)) { return $KeyNames[$vk] }
    return ('vk{0:X2}' -f $vk)
}

function Get-KeyLabel([int]$vk) {
    if ($ModifierInfo.ContainsKey($vk)) { return $ModifierInfo[$vk].Label }
    if ($vk -ge 65 -and $vk -le 90) { return [string][char]$vk }
    if ($KeyLabels.ContainsKey($vk)) { return $KeyLabels[$vk] }
    return (Get-AhkKeyName $vk)
}

function Split-VkList([string]$vkList) {
    $mods = @(); $main = @()
    foreach ($part in ($vkList -split ';')) {
        $t = $part.Trim()
        if ($t -eq '') { continue }
        $vk = [int]$t
        if ($ModifierInfo.ContainsKey($vk)) { $mods += $vk } else { $main += $vk }
    }
    return [pscustomobject]@{ Mods = $mods; Main = $main }
}

# A comparable form of a key list where left and right modifiers are the same and order does not matter.
function ConvertTo-KeyChord([string]$vkList) {
    $split = Split-VkList $vkList
    $parts = @($split.Mods | ForEach-Object { $ModifierInfo[$_].Kind }) + @($split.Main | ForEach-Object { [string]$_ })
    return (@($parts | Sort-Object -Unique) -join '+')
}

function Format-KeyList([string]$vkList) {
    $split = Split-VkList $vkList
    return ((@($split.Mods) + @($split.Main) | ForEach-Object { Get-KeyLabel $_ }) -join '+')
}

# "91;160;83" -> "$#+s". Returns $null when the list is not modifiers plus exactly one key.
function ConvertTo-AhkHotkey([string]$vkList, [switch]$AnyModifiers) {
    $split = Split-VkList $vkList
    if ($split.Main.Count -ne 1) { return $null }
    $prefix = ''
    foreach ($kind in @('Win', 'Ctrl', 'Alt', 'Shift')) {
        $m = @($split.Mods | Where-Object { $ModifierInfo[$_].Kind -eq $kind })
        if ($m.Count -gt 0) { $prefix += $ModifierInfo[$m[0]].Hotkey }
    }
    if ($AnyModifiers) { return '*' + (Get-AhkKeyName $split.Main[0]) }
    return '$' + $prefix + (Get-AhkKeyName $split.Main[0])
}

# "162;165;188" -> "{LCtrl down}{RAlt down}{vkBC}{RAlt up}{LCtrl up}" (exact left/right modifiers).
function ConvertTo-AhkSend([string]$vkList) {
    $split = Split-VkList $vkList
    if ($split.Main.Count -lt 1) { return $null }
    $down = ($split.Mods | ForEach-Object { '{' + $ModifierInfo[$_].Send + ' down}' }) -join ''
    $keys = ($split.Main | ForEach-Object { '{' + (Get-AhkKeyName $_) + '}' }) -join ''
    $mods = @($split.Mods)
    [array]::Reverse($mods)
    $up = ($mods | ForEach-Object { '{' + $ModifierInfo[$_].Send + ' up}' }) -join ''
    return $down + $keys + $up
}

function Get-ShortcutDefaults {
    $ini = Read-Ini $DefaultsIni
    $byChord = @{}
    foreach ($id in $ini.Keys) {
        if ($ini[$id].Contains('vk')) { $byChord[(ConvertTo-KeyChord $ini[$id]['vk'])] = $id }
    }
    return @{ Ini = $ini; ByChord = $byChord }
}

# --------------------------------------------------------------------------------------------
# PowerToys Keyboard Manager migration plan
# --------------------------------------------------------------------------------------------

function Get-PropertyValue($object, [string]$name) {
    if ($null -ne $object -and $object.PSObject.Properties[$name]) { return $object.$name }
    return $null
}

function Get-KbmLists($json) {
    # Every list of remaps in the PowerToys file, as (Path, Kind, Items).
    $lists = @()
    foreach ($section in @('remapShortcuts', 'remapShortcutsToText')) {
        $s = Get-PropertyValue $json $section
        foreach ($scope in @('global', 'appSpecific')) {
            $items = Get-PropertyValue $s $scope
            if ($null -ne $items) { $lists += [pscustomobject]@{ Section = $section; Scope = $scope; Kind = 'shortcut'; Items = @($items) } }
        }
    }
    foreach ($section in @('remapKeys', 'remapKeysToText')) {
        $items = Get-PropertyValue (Get-PropertyValue $json $section) 'inProcess'
        if ($null -ne $items) { $lists += [pscustomobject]@{ Section = $section; Scope = 'inProcess'; Kind = 'key'; Items = @($items) } }
    }
    return $lists
}

function Get-SafeId([string]$text) {
    return (($text.ToLower() -replace '[^a-z0-9]+', '-').Trim('-'))
}

# Decides, for every PowerToys remap, one of:
#   Drop    win-macnifier already has a Mac-style shortcut on the same keys (it replaces the remap)
#   Enable  win-macnifier has the same keys as an off-by-default shortcut: turn it on for this user
#           (with the user's own target keys when they differ)
#   Move    becomes a personal shortcut in the user's file
#   Keep    cannot be expressed (runs a program, opens a link, remaps a modifier key...): stays in PowerToys
function Get-PowerToysPlan {
    $plan = [pscustomobject]@{ Exists = $false; Drop = @(); Enable = @(); Move = @(); Keep = @(); Error = $null }
    if (-not (Test-Path $KbmFile)) { return $plan }
    $plan.Exists = $true
    try { $json = Get-Content -Path $KbmFile -Raw | ConvertFrom-Json } catch { $plan.Error = $_.Exception.Message; return $plan }

    $defaults = Get-ShortcutDefaults
    $usedIds = @{}
    foreach ($list in Get-KbmLists $json) {
        foreach ($item in $list.Items) {
            $from = [string](Get-PropertyValue $item 'originalKeys')
            $to = [string](Get-PropertyValue $item 'newRemapKeys')
            $text = [string](Get-PropertyValue $item 'unicodeText')
            $op = Get-PropertyValue $item 'operationType'
            $app = [string](Get-PropertyValue $item 'targetApp')
            if ($app -and $app -notlike '*.exe') { $app += '.exe' }
            $entry = [pscustomobject]@{ List = $list; Item = $item; Label = ''; Id = ''; Fields = $null; Reason = '' }
            $entry.Label = (Format-KeyList $from) + ' -> ' + $(if ($text) { '"' + $text + '"' } elseif ($to) { Format-KeyList $to } else { '?' })
            if ($app) { $entry.Label += " (only in $app)" }

            $opensSomething = $false
            foreach ($field in @('runProgramFilePath', 'openUri', 'uriToOpen', 'uri', 'url')) {
                $v = Get-PropertyValue $item $field
                if ($v -is [string] -and $v.Trim()) { $opensSomething = $true }
            }
            if (($null -ne $op -and [int]$op -ne 0) -or $opensSomething) { $entry.Reason = 'runs a program or opens a link'; $plan.Keep += $entry; continue }
            # Two-step chords (for example Ctrl+K, then D) are not converted.
            $isChord = $false
            foreach ($p in $item.PSObject.Properties) {
                if ($p.Name -like '*chord*' -and @('', '0', 'False') -notcontains [string]$p.Value) { $isChord = $true }
            }
            if ($isChord) { $entry.Reason = 'is a two-step chord'; $plan.Keep += $entry; continue }
            # Newer PowerToys versions can switch single remaps off; keep that choice.
            $active = $true
            foreach ($flag in @('isActive', 'active', 'enabled', 'isEnabled')) {
                $v = Get-PropertyValue $item $flag
                if ($null -ne $v -and -not [bool]$v) { $active = $false }
            }
            foreach ($flag in @('disabled', 'isDisabled')) {
                $v = Get-PropertyValue $item $flag
                if ($null -ne $v -and [bool]$v) { $active = $false }
            }
            if ($text -match "[`r`n]") { $entry.Reason = 'types text with line breaks'; $plan.Keep += $entry; continue }

            $fields = [ordered]@{ group = 'Moved from PowerToys'; label = $entry.Label }
            if ($list.Kind -eq 'key') {
                $src = Split-VkList $from
                if ($src.Mods.Count -gt 0 -or $src.Main.Count -ne 1) { $entry.Reason = 'remaps a modifier key'; $plan.Keep += $entry; continue }
                $tgt = Split-VkList $to
                if ($text) {
                    $fields.hotkey = ConvertTo-AhkHotkey $from; $fields.action = 'text'; $fields.text = $text
                } elseif ($to -eq $VkDisabled) {
                    $fields.hotkey = ConvertTo-AhkHotkey $from -AnyModifiers; $fields.action = 'none'
                } elseif ($tgt.Mods.Count + $tgt.Main.Count -eq 1) {
                    $fields.hotkey = ConvertTo-AhkHotkey $from -AnyModifiers; $fields.action = 'key-remap'
                    $targetVk = @($tgt.Mods + $tgt.Main)[0]
                    $fields.send = $(if ($ModifierInfo.ContainsKey($targetVk)) { $ModifierInfo[$targetVk].Send } else { Get-AhkKeyName $targetVk })
                } elseif ($to) {
                    $fields.hotkey = ConvertTo-AhkHotkey $from; $fields.action = 'send'; $fields.send = ConvertTo-AhkSend $to
                } else { $entry.Reason = 'has no target'; $plan.Keep += $entry; continue }
            } else {
                $hotkey = ConvertTo-AhkHotkey $from
                if (-not $hotkey) { $entry.Reason = 'is not modifiers plus one key'; $plan.Keep += $entry; continue }
                $fields.hotkey = $hotkey
                if ($text) { $fields.action = 'text'; $fields.text = $text }
                elseif ($to -eq $VkDisabled) { $fields.action = 'none' }
                elseif ($to -and (ConvertTo-AhkSend $to)) { $fields.action = 'send'; $fields.send = ConvertTo-AhkSend $to }
                else { $entry.Reason = 'has no target'; $plan.Keep += $entry; continue }
            }
            if ($app) { $fields.app = $app }
            $fields.vk = $from
            $fields.enabled = $(if ($active) { '1' } else { '0' })
            $entry | Add-Member -NotePropertyName Active -NotePropertyValue $active
            $entry | Add-Member -NotePropertyName Target -NotePropertyValue $to
            $entry.Fields = $fields

            $chord = ConvertTo-KeyChord $from
            if (-not $app -and $list.Kind -eq 'shortcut' -and $defaults.ByChord.ContainsKey($chord)) {
                $id = $defaults.ByChord[$chord]
                $entry.Id = $id
                # Ours is on by default, or the PowerToys remap was switched off: ours simply replaces it.
                if ($defaults.Ini[$id]['enabled'] -eq '1' -or -not $active) { $plan.Drop += $entry }
                else { $plan.Enable += $entry }
                continue
            }
            $id = 'moved-' + (Get-SafeId ((Format-KeyList $from) + $(if ($app) { '-' + $app } else { '' })))
            $n = 2
            $base = $id
            while ($usedIds.ContainsKey($id)) { $id = "$base-$n"; $n++ }
            $usedIds[$id] = $true
            $entry.Id = $id
            $plan.Move += $entry
        }
    }
    return $plan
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

# Top-level windows of the class AutoHotkey: every running script has one (hidden), titled with the full path of
# its script. Their titles can be read even when the process cannot: Windows does not let a normal program read
# the command line of a UI Access AutoHotkey (the build for administrator windows).
$AhkWindowsCode = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class WmAhkWindows {
    delegate bool EnumProc(IntPtr hwnd, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc callback, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd, StringBuilder text, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hwnd, StringBuilder text, int max);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    public class Item { public IntPtr Handle; public uint ProcessId; public string Title; }
    public static List<Item> List() {
        List<Item> list = new List<Item>();
        EnumProc callback = delegate(IntPtr hwnd, IntPtr lParam) {
            StringBuilder cls = new StringBuilder(64);
            GetClassName(hwnd, cls, cls.Capacity);
            if (cls.ToString() == "AutoHotkey") {
                StringBuilder title = new StringBuilder(1024);
                GetWindowText(hwnd, title, title.Capacity);
                uint pid;
                GetWindowThreadProcessId(hwnd, out pid);
                Item item = new Item(); item.Handle = hwnd; item.ProcessId = pid; item.Title = title.ToString();
                list.Add(item);
            }
            return true;
        };
        EnumWindows(callback, IntPtr.Zero);
        GC.KeepAlive(callback);
        return list;
    }
}
'@

# Tests set this to act as if no command line could be read, as for a UI Access AutoHotkey on a normal PC.
$AhkHideCommandLines = $false

# Running AutoHotkey processes. Script holds the command line, or the titles of the process's AutoHotkey
# windows when the command line cannot be read; either way it contains the path of the script.
function Get-AhkScripts {
    $windows = @()
    try {
        if (-not ('WmAhkWindows' -as [type])) { Add-Type -TypeDefinition $AhkWindowsCode -ErrorAction Stop }
        $windows = @([WmAhkWindows]::List())
    } catch { }
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name LIKE 'AutoHotkey%'" -ErrorAction SilentlyContinue)) {
        $text = ''
        if (-not $AhkHideCommandLines) { $text = [string]$p.CommandLine }
        if (-not $text) { $text = (@($windows | Where-Object { $_.ProcessId -eq $p.ProcessId } | ForEach-Object { $_.Title }) -join ' | ') }
        [pscustomobject]@{ ProcessId = [int]$p.ProcessId; Name = [string]$p.Name; ExecutablePath = [string]$p.ExecutablePath; Script = $text }
    }
}

function Get-AhkProcesses {
    return @(Get-AhkScripts | Where-Object { -not $_.Script -or $_.Script -notlike "*$ShortcutsScriptName*" })
}

function Get-Conflicts {
    $conflicts = New-Object System.Collections.Generic.List[object]

    # 1. PowerToys Keyboard Manager remaps: everything that can be expressed moves to win-macnifier.
    $plan = Get-PowerToysPlan
    if ($plan.Error) {
        $conflicts.Add((New-Conflict 'PowerToys Keyboard Manager settings exist but could not be read.'))
    } elseif ($plan.Exists) {
        $total = $plan.Drop.Count + $plan.Enable.Count + $plan.Move.Count + $plan.Keep.Count
        $movable = $total - $plan.Keep.Count
        if ($movable -gt 0) {
            $parts = @()
            if ($plan.Drop.Count) { $parts += "$($plan.Drop.Count) on keys where a win-macnifier Mac-style shortcut takes over" }
            if ($plan.Enable.Count + $plan.Move.Count) { $parts += "$($plan.Enable.Count + $plan.Move.Count) to keep as your own shortcuts" }
            if ($plan.Keep.Count) { $parts += "$($plan.Keep.Count) that must stay in PowerToys" }
            $label = 'Move them to win-macnifier, so all shortcuts are in one place'
            if ($plan.Keep.Count -eq 0) { $label += ', and turn off Keyboard Manager' }
            $label += ' (backup kept; Remove... restores it)'
            $conflicts.Add((New-Conflict ("PowerToys Keyboard Manager has $total remap(s): " + ($parts -join ', ') + '.') $label 'powertoys-remaps' $plan))
        }
        foreach ($k in $plan.Keep) {
            $conflicts.Add((New-Conflict "PowerToys remap $($k.Label) stays in PowerToys: it $($k.Reason)."))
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
        $cmd = [string]$_.Script
        -not @($startupScripts | Where-Object { $cmd -like "*$_*" }).Count
    })
    if ($others.Count -gt 0) {
        $conflicts.Add((New-Conflict "$($others.Count) other AutoHotkey script(s) are running. Check that they do not use the same keys."))
    }

    # 4. Shortcuts in administrator windows (Task Manager, Registry Editor...) need the UI Access build of AutoHotkey,
    #    which only an installation for all users has.
    $ahk = Find-AutoHotkeyExe
    if ($ahk -and -not $ahk.UiAccess) {
        $conflicts.Add((New-Conflict 'AutoHotkey is installed without UI Access, so the shortcuts will not work while an administrator window (Task Manager, Registry Editor...) is in front.' `
            'Move AutoHotkey to an installation for all users, which has UI Access (Windows asks for permission)' 'ahk-machine'))
    }

    # 5. Clipboard managers.
    $watch = @{ 'Ditto' = 'Ditto'; 'CopyQ' = 'CopyQ'; 'ClipboardFusion' = 'ClipboardFusion'; 'ClipAngel' = 'Clip Angel' }
    $running = @(Get-Process -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique)
    foreach ($key in $watch.Keys) {
        if (@($running | Where-Object { $_ -like "$key*" }).Count -gt 0) {
            $conflicts.Add((New-Conflict "$($watch[$key]) (clipboard manager) is running. Its hotkeys may overlap Win+V."))
        }
    }

    # 6. A system-wide scancode map (SharpKeys, KeyTweak and similar tools write it).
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

# Stops PowerToys and returns the path to start it again (or $null when it was not running). PowerToys
# running as administrator cannot be closed from here; then the user is asked to restart it.
function Stop-PowerToys($log) {
    $runner = @(Get-Process -Name 'PowerToys' -ErrorAction SilentlyContinue)[0]
    if (-not $runner) { return $null }
    $path = $runner.Path
    Get-Process -Name 'PowerToys', 'PowerToys.*' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 800
    if (@(Get-Process -Name 'PowerToys' -ErrorAction SilentlyContinue).Count -gt 0) {
        & $log 'PowerToys could not be closed (it may run as administrator): quit PowerToys and start it again to apply the changes.'
        return $null
    }
    return $path
}

function Start-PowerToys($path, $log) {
    if ($path) { Start-Process -FilePath $path; & $log 'PowerToys restarted.' }
}

$PtBackupDir = Join-Path $BackupDir 'powertoys'
$PtManifest  = Join-Path $PtBackupDir 'manifest.json'

function Get-PtManifest {
    if (Test-Path $PtManifest) { return (Get-Content $PtManifest -Raw | ConvertFrom-Json) }
    return [pscustomobject]@{ KbmBackup = ''; SettingsBackup = ''; UserIds = @(); EnabledIds = @() }
}

function Move-PowerToysRemaps($log) {
    $plan = Get-PowerToysPlan
    if (-not $plan.Exists -or $plan.Error) { return }
    New-Item -ItemType Directory -Path $PtBackupDir -Force | Out-Null
    $manifest = Get-PtManifest
    $stamp = Get-TimeStamp

    $ptPath = Stop-PowerToys $log
    try {
        # Back up first. The first backup is the state before win-macnifier; later runs keep it.
        if (-not $manifest.KbmBackup) {
            $manifest.KbmBackup = Join-Path $PtBackupDir "default-$stamp.json"
            Copy-Item -Path $KbmFile -Destination $manifest.KbmBackup
        }
        if ((Test-Path $PtSettingsFile) -and -not $manifest.SettingsBackup) {
            $manifest.SettingsBackup = Join-Path $PtBackupDir "settings-$stamp.json"
            Copy-Item -Path $PtSettingsFile -Destination $manifest.SettingsBackup
        }

        # Personal shortcuts and switches go to the user's file.
        $user = Read-Ini $UserFile
        if (-not $user.Contains('enabled')) { $user.Insert(0, 'enabled', [ordered]@{}) }
        $userIds = @($manifest.UserIds | Where-Object { $_ })
        $enabledIds = @($manifest.EnabledIds | Where-Object { $_ })
        foreach ($e in $plan.Move) {
            $user[$e.Id] = $e.Fields
            $userIds += $e.Id
        }
        $defaults = Get-ShortcutDefaults
        foreach ($e in $plan.Enable) {
            $user['enabled'][$e.Id] = '1'
            $enabledIds += $e.Id
            # The user's remap does something else than ours (other keys, or text): keep what it does.
            # A section the user already has for this shortcut is their own choice and is left alone.
            $ours = $defaults.Ini[$e.Id]
            $same = $e.Fields.action -eq 'send' -and $ours.Contains('sends_vk') -and $e.Target -and
                ((ConvertTo-KeyChord $e.Target) -eq (ConvertTo-KeyChord $ours['sends_vk']))
            if (-not $same -and -not $user.Contains($e.Id)) {
                $override = [ordered]@{ action = $e.Fields.action }
                foreach ($k in @('send', 'text')) { if ($e.Fields.Contains($k)) { $override[$k] = $e.Fields[$k] } }
                $user[$e.Id] = $override
                $userIds += $e.Id
            }
        }
        Write-Ini $UserFile $user $UserFileHeader
        $manifest.UserIds = @($userIds | Sort-Object -Unique)
        $manifest.EnabledIds = @($enabledIds | Sort-Object -Unique)

        # Remove what moved (or is replaced) from PowerToys; keep what must stay.
        $json = Get-Content -Path $KbmFile -Raw | ConvertFrom-Json
        $keepItems = @($plan.Keep | ForEach-Object { $_.Item })
        $leftover = 0
        foreach ($list in Get-KbmLists $json) {
            $original = $list.Items
            $remaining = @($original | Where-Object {
                $orig = [string](Get-PropertyValue $_ 'originalKeys')
                $tgt = [string](Get-PropertyValue $_ 'newRemapKeys')
                $txt = [string](Get-PropertyValue $_ 'unicodeText')
                $app = [string](Get-PropertyValue $_ 'targetApp')
                @($keepItems | Where-Object {
                    ([string](Get-PropertyValue $_ 'originalKeys')) -eq $orig -and ([string](Get-PropertyValue $_ 'newRemapKeys')) -eq $tgt -and
                    ([string](Get-PropertyValue $_ 'unicodeText')) -eq $txt -and ([string](Get-PropertyValue $_ 'targetApp')) -eq $app
                }).Count -gt 0
            })
            $leftover += $remaining.Count
            $container = $json.($list.Section)
            $container.($list.Scope) = $remaining
        }
        Write-Utf8NoBom $KbmFile ($json | ConvertTo-Json -Depth 20)
        & $log ("PowerToys: {0} remap(s) replaced by win-macnifier's Mac-style shortcuts, {1} moved to your own shortcuts, {2} kept in PowerToys. Backup in {3}." -f `
            $plan.Drop.Count, ($plan.Move.Count + $plan.Enable.Count), $leftover, $PtBackupDir)

        # Nothing left: turn the Keyboard Manager module off.
        if ($leftover -eq 0 -and (Test-Path $PtSettingsFile)) {
            $settings = Get-Content -Path $PtSettingsFile -Raw | ConvertFrom-Json
            $enabled = Get-PropertyValue $settings 'enabled'
            if ($enabled -and $enabled.PSObject.Properties['Keyboard Manager']) {
                $enabled.'Keyboard Manager' = $false
                Write-Utf8NoBom $PtSettingsFile ($settings | ConvertTo-Json -Depth 20)
                & $log 'PowerToys: Keyboard Manager turned off (all its remaps are in win-macnifier now).'
            }
        }
        $manifest | ConvertTo-Json | Set-Content -Path $PtManifest -Encoding UTF8
    } finally {
        Start-PowerToys $ptPath $log
    }
}

# Stops the AutoHotkey processes that run this script. A UI Access AutoHotkey cannot be stopped by a normal
# program, so whatever is left is closed by a one-line script run with the same UI Access AutoHotkey.
function Stop-AhkScript([string]$scriptPath) {
    $left = @()
    foreach ($p in @(Get-AhkScripts | Where-Object { $_.Script -and $_.Script -like "*$scriptPath*" })) {
        try { Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop } catch { $left += $p.ProcessId }
    }
    if ($left.Count -gt 0) { Close-AhkProcessesWithAhk $left }
}

function Close-AhkProcessesWithAhk([int[]]$processIds) {
    $ahk = Find-AutoHotkeyExe
    if (-not $ahk -or -not $processIds) { return }
    $helper = Join-Path $env:TEMP ('wm-close-' + [guid]::NewGuid() + '.ahk')
    $lines = @('#Requires AutoHotkey v2.0', '#NoTrayIcon', 'DetectHiddenWindows true')
    foreach ($id in $processIds) { $lines += "try WinClose 'ahk_class AutoHotkey ahk_pid $id'" }
    Set-Content -Path $helper -Value $lines -Encoding ASCII
    try {
        # ShellExecute (Start-Process), which the UI Access build needs.
        $p = Start-Process -FilePath $ahk.Path -ArgumentList ('"' + $helper + '"') -PassThru -ErrorAction Stop
        $null = $p.Handle
        [void]$p.WaitForExit(10000)
        foreach ($i in 1..30) {
            if (-not @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { $processIds -contains [int]$_.ProcessId }).Count) { break }
            Start-Sleep -Milliseconds 100
        }
    } catch { } finally { Remove-Item $helper -Force -ErrorAction SilentlyContinue }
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

# AutoHotkey installations from the Windows list of installed programs: folder and whether it is for all users
# (HKLM) or only for the current user (HKCU).
function Get-AutoHotkeyInstalls {
    $found = @()
    foreach ($root in @(
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'; AllUsers = $true },
        @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'; AllUsers = $true },
        @{ Path = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'; AllUsers = $false })) {
        foreach ($p in @(Get-ItemProperty -Path $root.Path -ErrorAction SilentlyContinue)) {
            if (-not ($p.PSObject.Properties['DisplayName'] -and [string]$p.DisplayName -like 'AutoHotkey*')) { continue }
            $location = ''; $quiet = ''
            if ($p.PSObject.Properties['InstallLocation']) { $location = [string]$p.InstallLocation }
            if ($p.PSObject.Properties['QuietUninstallString']) { $quiet = [string]$p.QuietUninstallString }
            $found += [pscustomobject]@{ Name = [string]$p.DisplayName; Location = $location.Trim('"'); AllUsers = $root.AllUsers; QuietUninstall = $quiet }
        }
    }
    return $found
}

# The AutoHotkey v2 program to run the shortcuts with. The UI Access build (only present when AutoHotkey is
# installed for all users, in Program Files) lets the shortcuts work in administrator windows too.
# Version is the file version of the program (AutoHotkey 2.x); only v2 programs are returned.
function Find-AutoHotkeyExe {
    $machineDirs = @(Join-Path $env:ProgramFiles 'AutoHotkey')
    $userDirs = @(Join-Path $env:LOCALAPPDATA 'Programs\AutoHotkey')
    foreach ($i in Get-AutoHotkeyInstalls) {
        if (-not $i.Location) { continue }
        if ($i.AllUsers) { $machineDirs += $i.Location } else { $userDirs += $i.Location }
    }
    # The AutoHotkey setup also records its folder here, even when the uninstall entry is missing.
    foreach ($key in @(@{ Path = 'HKLM:\SOFTWARE\AutoHotkey'; AllUsers = $true }, @{ Path = 'HKCU:\SOFTWARE\AutoHotkey'; AllUsers = $false })) {
        $dir = ''
        try { $dir = [string](Get-ItemProperty -Path $key.Path -Name InstallDir -ErrorAction Stop).InstallDir } catch { }
        if (-not $dir) { continue }
        if ($key.AllUsers) { $machineDirs += $dir.Trim('"') } else { $userDirs += $dir.Trim('"') }
    }
    $candidates = @()
    foreach ($d in $machineDirs) { $candidates += @{ Path = (Join-Path $d 'v2\AutoHotkey64_UIA.exe'); UiAccess = $true } }
    foreach ($d in @($machineDirs) + @($userDirs)) {
        $candidates += @{ Path = (Join-Path $d 'v2\AutoHotkey64.exe'); UiAccess = $false }
        $candidates += @{ Path = (Join-Path $d 'AutoHotkey64.exe'); UiAccess = $false }
    }
    foreach ($c in $candidates) {
        if (-not (Test-Path $c.Path)) { continue }
        $version = ''
        try { $version = [string](Get-Item $c.Path).VersionInfo.ProductVersion } catch { }
        if (-not $version) { try { $version = [string](Get-Item $c.Path).VersionInfo.FileVersion } catch { } }
        $version = ($version -replace '[^0-9.].*$', '').Trim()
        if ($version -and (Get-MajorVersion $version) -lt 2) { continue }
        return [pscustomobject]@{ Path = $c.Path; UiAccess = $c.UiAccess; Version = $version }
    }
    return $null
}

# True when an AutoHotkey installation exists only for the current user (it has no UI Access build).
function Test-AutoHotkeyPerUser {
    if (Test-Path (Join-Path $env:LOCALAPPDATA 'Programs\AutoHotkey\v2\AutoHotkey64.exe')) { return $true }
    return (@(Get-AutoHotkeyInstalls | Where-Object { -not $_.AllUsers }).Count -gt 0)
}

function Install-Shortcuts($log) {
    Stop-AhkScript $ShortcutsScriptName
    $dst = Join-Path $AppDir 'shortcuts'
    New-Item -ItemType Directory -Path $dst -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $AppDir 'assets') -Force | Out-Null
    Copy-Item -Path (Join-Path $RepoRoot "shortcuts\$ShortcutsScriptName"), $DefaultsIni -Destination $dst -Force
    Copy-Item -Path (Join-Path $RepoRoot 'assets\icon.ico') -Destination (Join-Path $AppDir 'assets') -Force

    # Start-Process uses ShellExecute, which the UI Access build needs. If that build cannot start on this PC,
    # the normal build next to it is used.
    $ahk = Find-AutoHotkeyExe
    $exe = $null
    $uiAccess = $false
    $scriptArg = '"' + $ShortcutsScript + '"'
    if ($ahk) {
        try {
            Start-Process -FilePath $ahk.Path -ArgumentList $scriptArg -ErrorAction Stop
            $exe = $ahk.Path
            $uiAccess = $ahk.UiAccess
        } catch {
            $plain = Join-Path (Split-Path $ahk.Path -Parent) 'AutoHotkey64.exe'
            if (-not $ahk.UiAccess -or -not (Test-Path $plain)) { throw }
            & $log "The UI Access build of AutoHotkey did not start ($($_.Exception.Message)), so the normal one is used."
            Start-Process -FilePath $plain -ArgumentList $scriptArg -ErrorAction Stop
            $exe = $plain
        }
    } else {
        Start-Process -FilePath $ShortcutsScript -ErrorAction Stop
    }

    $shell = New-Object -ComObject WScript.Shell
    $link = $shell.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Startup')) $StartupLinkName))
    if ($exe) { $link.TargetPath = $exe; $link.Arguments = $scriptArg }
    else { $link.TargetPath = $ShortcutsScript }
    $link.WorkingDirectory = $dst
    $link.IconLocation = (Join-Path $AppDir 'assets\icon.ico')
    $link.Description = 'win-macnifier shortcuts'
    $link.Save()

    Start-Sleep -Milliseconds 1500
    if (-not (Get-ShortcutsProcess)) { & $log 'Warning: the shortcuts were installed but are not running. Open the Startup folder entry "win-macnifier shortcuts" to see why.' }
    else { & $log 'Mac-style shortcuts installed, started, and set to start with Windows.' }
    if ($uiAccess) { & $log 'They also work in administrator windows (UI Access).' }
    else { & $log 'Note: they do not work in administrator windows, because AutoHotkey is not installed for all users.' }
}

# The running AutoHotkey process of the shortcuts script, if any.
function Get-ShortcutsProcess {
    return @(Get-AhkScripts | Where-Object { $_.Script -and $_.Script -like "*$ShortcutsScriptName*" })[0]
}

function Uninstall-Shortcuts($log) {
    Stop-AhkScript $ShortcutsScriptName
    $link = Join-Path ([Environment]::GetFolderPath('Startup')) $StartupLinkName
    if (Test-Path $link) { Remove-Item $link -Force }
    $dir = Join-Path $AppDir 'shortcuts'
    if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
    & $log 'Mac-style shortcuts removed. Your own shortcuts and choices are kept in %APPDATA%\win-macnifier.'
}

function Test-HasBackups {
    return (Test-Path $PtManifest) -or (Test-Path (Join-Path $BackupDir 'startup\moved.json'))
}

# Puts back what the fixes changed: the PowerToys files as they were before win-macnifier (and the shortcuts
# that were moved out of them are taken out of the user's file), and the startup scripts that were moved.
function Restore-Backups($log) {
    if (Test-Path $PtManifest) {
        $manifest = Get-PtManifest
        $ptPath = Stop-PowerToys $log
        try {
            if ($manifest.KbmBackup -and (Test-Path $manifest.KbmBackup)) { Copy-Item -Path $manifest.KbmBackup -Destination $KbmFile -Force }
            if ($manifest.SettingsBackup -and (Test-Path $manifest.SettingsBackup)) { Copy-Item -Path $manifest.SettingsBackup -Destination $PtSettingsFile -Force }
            if (Test-Path $UserFile) {
                $user = Read-Ini $UserFile
                foreach ($id in @($manifest.UserIds | Where-Object { $_ })) { if ($user.Contains($id)) { $user.Remove($id) } }
                if ($user.Contains('enabled')) {
                    foreach ($id in @($manifest.EnabledIds | Where-Object { $_ })) { if ($user['enabled'].Contains($id)) { $user['enabled'].Remove($id) } }
                }
                Write-Ini $UserFile $user $UserFileHeader
            }
            Remove-Item $PtBackupDir -Recurse -Force
            & $log 'PowerToys remaps restored, and the copies in your win-macnifier shortcuts removed.'
        } finally {
            Start-PowerToys $ptPath $log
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
