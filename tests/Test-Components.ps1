# Checks the installer logic on a Windows machine without changing anything real: every file it touches is
# pointed at a temporary folder. Run by CI. Exits with 1 on failure.
#   -AhkExe  path to AutoHotkey64.exe: also loads the generated personal shortcuts in the real script.
param([string]$AhkExe)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\installer\Components.ps1')

$failed = 0
function Assert($condition, [string]$message) {
    if ($condition) { Write-Host "ok   $message" } else { Write-Host "FAIL $message"; $script:failed++ }
}
$log = { param($l) Write-Host "     log: $l" }

# --- Key conversion -------------------------------------------------------------------------
Assert ((ConvertTo-KeyChord '91;67') -eq (ConvertTo-KeyChord '67;92')) 'Win+C equals C+RWin'
Assert ((ConvertTo-KeyChord '260;67') -eq (ConvertTo-KeyChord '91;67')) 'PowerToys "Win" (260) equals left Win'
Assert ((ConvertTo-AhkHotkey '260;67') -eq '$#c') 'PowerToys "Win" (260) hotkey is $#c'
Assert ((ConvertTo-AhkHotkey '91;160;83') -eq '$#+s') 'Win+Shift+S hotkey is $#+s'
Assert ((ConvertTo-AhkHotkey '164;67') -eq '$!c') 'Alt+C hotkey is $!c'
Assert ((ConvertTo-AhkHotkey '162;160;37') -eq '$^+Left') 'Ctrl+Shift+Left hotkey'
Assert ((ConvertTo-AhkSend '162;165;188') -eq '{LCtrl down}{RAlt down}{vkBC}{RAlt up}{LCtrl up}') 'Ctrl+AltGr+comma send'
Assert ((ConvertTo-AhkSend '36') -eq '{Home}') 'Home send'
Assert ((Format-KeyList '91;160;83') -eq 'Win+Shift+S') 'readable label'
Assert ($null -eq (ConvertTo-AhkHotkey '91;160')) 'modifiers only are rejected'

# --- Default list -----------------------------------------------------------------------------
$ini = Read-Ini $DefaultsIni
Assert ($ini.Count -ge 40) "shortcut list has $($ini.Count) entries"
$hotkeys = @{}; $chords = @{}
foreach ($id in $ini.Keys) {
    $e = $ini[$id]
    Assert ($e.Contains('hotkey') -and $e.Contains('action') -and $e.Contains('vk') -and $e.Contains('label')) "$id has hotkey, action, vk, label"
    if ($e['action'] -eq 'send') { Assert ($e.Contains('send')) "$id has send" }
    Assert (-not $hotkeys.ContainsKey($e['hotkey'])) "$id hotkey is unique"
    $hotkeys[$e['hotkey']] = $id
    $chord = ConvertTo-KeyChord $e['vk']
    Assert (-not $chords.ContainsKey($chord)) "$id key chord is unique"
    $chords[$chord] = $id
}

# --- PowerToys migration ----------------------------------------------------------------------
$tmp = Join-Path $env:TEMP ('wm-test-' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $tmp | Out-Null
$KbmFile = Join-Path $tmp 'default.json'
$PtSettingsFile = Join-Path $tmp 'settings.json'
$UserFile = Join-Path $tmp 'user\shortcuts.ini'
$BackupDir = Join-Path $tmp 'backup'
$PtBackupDir = Join-Path $BackupDir 'powertoys'
$PtManifest = Join-Path $PtBackupDir 'manifest.json'
$settingsJson = '{"enabled":{"Keyboard Manager":true,"FancyZones":true},"theme":"dark"}'

function Set-TestFiles([string]$kbm) {
    if (Test-Path $tmp) { Get-ChildItem $tmp | Remove-Item -Recurse -Force }
    Set-Content -Path $KbmFile -Value $kbm -Encoding ASCII
    Set-Content -Path $PtSettingsFile -Value $settingsJson -Encoding ASCII
}

# Scenario 1: a mix, two of which must stay in PowerToys.
Set-TestFiles @'
{"remapKeys":{"inProcess":[
   {"originalKeys":"20","newRemapKeys":"27"},
   {"originalKeys":"45","newRemapKeys":"256"},
   {"originalKeys":"91","newRemapKeys":"162"}
 ]},
 "remapKeysToText":{"inProcess":[]},
 "remapShortcuts":{"global":[
   {"originalKeys":"91;67","newRemapKeys":"162;67"},
   {"originalKeys":"164;37","newRemapKeys":"162;37"},
   {"originalKeys":"91;160;83","newRemapKeys":"164;160;83"},
   {"originalKeys":"164;67","newRemapKeys":"162;165;188"},
   {"originalKeys":"91;72","newRemapKeys":"162;72"},
   {"originalKeys":"260;90","newRemapKeys":"162;90"},
   {"originalKeys":"162;75","secondKeyOfChord":68,"newRemapKeys":"162;83"},
   {"originalKeys":"91;75","newRemapKeys":"","runProgramFilePath":"C:\\Tools\\app.exe","operationType":1}
 ],"appSpecific":[
   {"originalKeys":"162;68","newRemapKeys":"162;81","targetApp":"msedge"}
 ]},
 "remapShortcutsToText":{"global":[
   {"originalKeys":"91;74","unicodeText":"hello there"}
 ],"appSpecific":[]}}
'@
$plan = Get-PowerToysPlan
Assert ($plan.Drop.Count -eq 4) "drop: Win+C, Alt+Left, Alt+C, Win+Z (got $($plan.Drop.Count))"
Assert ($plan.Enable.Count -eq 1 -and $plan.Enable[0].Id -eq 'screenshot-app') 'enable: Win+Shift+S turns on screenshot-app'
Assert ($plan.Move.Count -eq 5) "move: Win+H, Edge Ctrl+D, Win+J text, CapsLock, Insert disabled (got $($plan.Move.Count))"
Assert ($plan.Keep.Count -eq 3) "keep: program launcher, two-step chord, Win key remap (got $($plan.Keep.Count))"
Assert (@($plan.Keep | Where-Object { $_.Reason -eq 'is a two-step chord' }).Count -eq 1) 'two-step chord is kept'
$conf = Get-Conflicts
Assert (@($conf | Where-Object { $_.FixId -eq 'powertoys-remaps' }).Count -eq 1) 'conflict offers the move'
Assert (@($conf | Where-Object { $_.Text -like '*stays in PowerToys*' }).Count -eq 3) 'the three kept remaps are listed'

Move-PowerToysRemaps $log
$user = Read-Ini $UserFile
Assert ($user['enabled']['screenshot-app'] -eq '1') 'screenshot-app switched on in the user file'
Assert (-not $user.Contains('screenshot-app')) 'no override when the target is the same'
$winH = $user['moved-win-h']
Assert ($winH -and $winH['hotkey'] -eq '$#h' -and $winH['send'] -eq '{LCtrl down}{h}{LCtrl up}') 'Win+H moved with hotkey and send'
$edge = @($user.Keys | Where-Object { $_ -like 'moved-ctrl-d*' })
Assert ($edge.Count -eq 1 -and $user[$edge[0]]['app'] -eq 'msedge.exe' -and $user[$edge[0]]['hotkey'] -eq '$^d') 'Edge-only remap moved with app=msedge.exe'
Assert ($user['moved-win-j']['action'] -eq 'text' -and $user['moved-win-j']['text'] -eq 'hello there') 'text remap moved'
Assert ($user['moved-capslock']['action'] -eq 'key-remap' -and $user['moved-capslock']['hotkey'] -eq '*CapsLock' -and $user['moved-capslock']['send'] -eq 'Escape') 'key remap moved'
Assert ($user['moved-insert']['action'] -eq 'none' -and $user['moved-insert']['hotkey'] -eq '*Insert') 'disabled key moved as action=none'
$after = Get-Content $KbmFile -Raw | ConvertFrom-Json
$leftGlobal = @($after.remapShortcuts.global | ForEach-Object { $_.originalKeys })
Assert ($leftGlobal.Count -eq 2 -and $leftGlobal -contains '91;75' -and $leftGlobal -contains '162;75') 'only the program launcher and the chord stay in global shortcuts'
Assert (@($after.remapKeys.inProcess).Count -eq 1 -and $after.remapKeys.inProcess[0].originalKeys -eq '91') 'only the Win key remap stays in key remaps'
Assert (@($after.remapShortcuts.appSpecific).Count -eq 0 -and @($after.remapShortcutsToText.global).Count -eq 0) 'app and text remaps removed'
$bytes = [System.IO.File]::ReadAllBytes($KbmFile)
Assert (-not ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB)) 'PowerToys file written without a byte order mark'
Assert ((Get-Content $PtSettingsFile -Raw | ConvertFrom-Json).enabled.'Keyboard Manager' -eq $true) 'Keyboard Manager stays on while remaps remain'
Assert ((Test-HasBackups)) 'backup exists'
$scenario1User = Join-Path $env:TEMP 'wm-test-user-shortcuts.ini'
Copy-Item $UserFile $scenario1User -Force

Restore-Backups $log
$restored = Get-Content $KbmFile -Raw | ConvertFrom-Json
Assert (@($restored.remapShortcuts.global).Count -eq 8) 'restore puts the eight global remaps back'
$user = Read-Ini $UserFile
Assert (-not $user.Contains('moved-win-h') -and -not $user['enabled'].Contains('screenshot-app')) 'restore removes the moved shortcuts from the user file'
Assert (-not (Test-HasBackups)) 'backup cleared after restore'

# Scenario 2: everything can move, so Keyboard Manager is turned off; a personal choice already in the file stays.
Set-TestFiles @'
{"remapKeys":{"inProcess":[]},
 "remapShortcuts":{"global":[
   {"originalKeys":"91;86","newRemapKeys":"162;86"},
   {"originalKeys":"91;77","newRemapKeys":"162;77"},
   {"originalKeys":"91;160;83","newRemapKeys":"162;160;83"}
 ],"appSpecific":[]}}
'@
Write-Ini $UserFile ([ordered]@{ enabled = [ordered]@{ 'zoom-in' = '0' } }) $UserFileHeader
Move-PowerToysRemaps $log
$after = Get-Content $KbmFile -Raw | ConvertFrom-Json
Assert (@($after.remapShortcuts.global).Count -eq 0) 'all remaps left PowerToys'
Assert ((Get-Content $PtSettingsFile -Raw | ConvertFrom-Json).enabled.'Keyboard Manager' -eq $false) 'Keyboard Manager turned off'
Assert ((Get-Content $PtSettingsFile -Raw | ConvertFrom-Json).enabled.FancyZones -eq $true) 'other PowerToys settings kept'
$user = Read-Ini $UserFile
Assert ($user['enabled']['zoom-in'] -eq '0') 'existing personal choice kept'
Assert ($user['screenshot-app']['send'] -eq '{LCtrl down}{LShift down}{s}{LShift up}{LCtrl up}') 'different target kept as an override'
Restore-Backups $log
Assert ((Get-Content $PtSettingsFile -Raw | ConvertFrom-Json).enabled.'Keyboard Manager' -eq $true) 'restore turns Keyboard Manager back on'
Assert ((Read-Ini $UserFile)['enabled']['zoom-in'] -eq '0') 'restore keeps choices it did not make'

Remove-Item $tmp -Recurse -Force

# --- The real script loads the defaults and the generated personal shortcuts ------------------
if ($AhkExe) {
    $script = Join-Path $PSScriptRoot "..\shortcuts\$ShortcutsScriptName"
    foreach ($case in @(@{ Name = 'defaults'; Args = @() }, @{ Name = 'moved personal shortcuts'; Args = @('--user-file', $scenario1User) })) {
        $out = Join-Path $env:TEMP 'wm-ahk-check.txt'
        $err = Join-Path $env:TEMP 'wm-ahk-check-err.txt'
        $argList = @('/ErrorStdOut', ('"' + $script + '"'), '--check') + @($case.Args | ForEach-Object { '"' + $_ + '"' })
        $p = Start-Process -FilePath $AhkExe -ArgumentList $argList -PassThru -NoNewWindow -RedirectStandardOutput $out -RedirectStandardError $err
        $null = $p.Handle  # keeps the exit code readable after the process ends
        if (-not $p.WaitForExit(60000)) { $p.Kill(); Write-Host 'AutoHotkey did not finish within 60 seconds.' }
        Write-Host (Get-Content $out -Raw) (Get-Content $err -Raw)
        Assert ($p.HasExited -and $p.ExitCode -eq 0) "AutoHotkey loads every shortcut ($($case.Name))"
    }
}

# --- AutoHotkey counts as installed when only its program file is found ----------------------
# Some PCs have AutoHotkey v2 without a matching entry in the list of installed programs (or with an old v1
# entry). The scan must not offer to install it again then.
if ($AhkExe) {
    $realLocal = $env:LOCALAPPDATA
    $fakeLocal = Join-Path $env:TEMP ('wm-local-' + [guid]::NewGuid())
    $fakeAhkDir = Join-Path $fakeLocal 'Programs\AutoHotkey\v2'
    New-Item -ItemType Directory -Path $fakeAhkDir -Force | Out-Null
    Copy-Item -Path $AhkExe -Destination (Join-Path $fakeAhkDir 'AutoHotkey64.exe')
    $realPrograms = ${function:Get-InstalledPrograms}
    try {
        $env:LOCALAPPDATA = $fakeLocal
        $found = Find-AutoHotkeyExe
        Assert ($found -and (Get-MajorVersion $found.Version) -eq 2) "AutoHotkey program found with its version ($($found.Version))"
        foreach ($case in @(
            @{ Name = 'no entry'; Programs = @() },
            @{ Name = 'old v1 entry'; Programs = @([pscustomobject]@{ Name = 'AutoHotkey 1.1.37.02'; Version = '1.1.37.02' }) })) {
            $programs = $case.Programs
            ${function:Get-InstalledPrograms} = { $programs }.GetNewClosure()
            $row = @(Get-ComponentStatus | Where-Object { $_.Component.Id -eq 'autohotkey' })[0]
            Assert ($row.Installed -and -not $row.CheckDefault) "AutoHotkey shown as installed and not checked ($($case.Name)): $($row.Status)"
        }
        ${function:Get-InstalledPrograms} = { @() }
        Remove-Item $fakeLocal -Recurse -Force
        if (-not (Find-AutoHotkeyExe)) {
            $row = @(Get-ComponentStatus | Where-Object { $_.Component.Id -eq 'autohotkey' })[0]
            Assert (-not $row.Installed -and $row.CheckDefault) 'AutoHotkey missing is still offered and checked'
        }
    } finally {
        $env:LOCALAPPDATA = $realLocal
        ${function:Get-InstalledPrograms} = $realPrograms
        if (Test-Path $fakeLocal) { Remove-Item $fakeLocal -Recurse -Force }
    }
}

if ($failed -gt 0) { Write-Host "$failed check(s) failed"; exit 1 }
Write-Host 'All checks passed'
