# Checks the installer logic on a Windows machine without changing anything real: it points the PowerToys
# settings path at a temporary file. Run by CI. Exits with 1 on failure.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\installer\Components.ps1')

$failed = 0
function Assert($condition, [string]$message) {
    if ($condition) { Write-Host "ok   $message" } else { Write-Host "FAIL $message"; $script:failed++ }
}

# Key chords: left/right modifiers compare equal, order does not matter.
Assert ((ConvertTo-KeyChord '91;67') -eq (ConvertTo-KeyChord '67;92')) 'Win+C equals C+RWin'
Assert ((ConvertTo-KeyChord '91;160;84') -eq 'Shift+Win+84' -or (ConvertTo-KeyChord '91;160;84') -eq '84+Shift+Win') 'Win+Shift+T chord'

# Every shortcut has the fields the script needs, and ids/hotkeys/chords are unique.
$ini = Read-Ini (Join-Path $PSScriptRoot '..\shortcuts\shortcuts.ini')
Assert ($ini.Count -ge 30) "shortcut list has $($ini.Count) entries"
$hotkeys = @{}; $chords = @{}
foreach ($id in $ini.Keys) {
    $e = $ini[$id]
    Assert ($e.ContainsKey('hotkey') -and $e.ContainsKey('action') -and $e.ContainsKey('vk') -and $e.ContainsKey('label')) "$id has hotkey, action, vk, label"
    if ($e['action'] -eq 'send') { Assert ($e.ContainsKey('send')) "$id has send" }
    Assert (-not $hotkeys.ContainsKey($e['hotkey'])) "$id hotkey is unique"
    $hotkeys[$e['hotkey']] = $id
    $chord = ConvertTo-KeyChord $e['vk']
    Assert (-not $chords.ContainsKey($chord)) "$id key chord is unique"
    $chords[$chord] = $id
}

# PowerToys remaps: overlapping ones are removed, others kept, backup written.
$tmp = Join-Path $env:TEMP ('wm-test-' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $tmp | Out-Null
$KbmFile = Join-Path $tmp 'default.json'
$BackupDir = Join-Path $tmp 'backup'
@'
{"remapKeys":{"inProcess":[]},"remapKeysToText":{"inProcess":[]},
 "remapShortcuts":{"global":[
   {"originalKeys":"91;67","newRemapKeys":"162;67"},
   {"originalKeys":"164;37","newRemapKeys":"162;37"},
   {"originalKeys":"91;160;83","newRemapKeys":"164;160;83"},
   {"originalKeys":"164;67","newRemapKeys":"162;165;188"}
 ],"appSpecific":[]},
 "remapShortcutsToText":{"global":[],"appSpecific":[]}}
'@ | Set-Content -Path $KbmFile -Encoding ASCII
$conf = Get-Conflicts
Assert (@($conf | Where-Object { $_.FixId -eq 'powertoys-remaps' }).Count -eq 1) 'overlapping PowerToys remaps reported with a fix'
Assert (@($conf | Where-Object { $_.Text -like '*1 other Win-key remap*' }).Count -eq 1) 'other Win remap reported as kept'
Disable-PowerToysRemaps { param($l) Write-Host "     log: $l" }
$after = Get-Content $KbmFile -Raw | ConvertFrom-Json
$left = @($after.remapShortcuts.global | ForEach-Object { $_.originalKeys })
Assert ($left.Count -eq 2) "two remaps kept (got $($left.Count))"
Assert ($left -contains '91;160;83' -and $left -contains '164;67') 'kept the ones win-macnifier does not define'
Assert ($null -ne $after.remapShortcutsToText) 'other settings sections kept'
$bytes = [System.IO.File]::ReadAllBytes($KbmFile)
Assert (-not ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB)) 'written without a byte order mark'
Assert ((Test-HasBackups)) 'backup exists'
Restore-Backups { param($l) Write-Host "     log: $l" }
$restored = Get-Content $KbmFile -Raw | ConvertFrom-Json
Assert (@($restored.remapShortcuts.global).Count -eq 4) 'restore puts all four remaps back'
Remove-Item $tmp -Recurse -Force

if ($failed -gt 0) { Write-Host "$failed check(s) failed"; exit 1 }
Write-Host 'All checks passed'
