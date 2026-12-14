; win-macnifier shortcuts: the Win key works like the Mac Cmd key and Alt like Option.
; Original work, MIT license. Requires AutoHotkey v2 (installed by the win-macnifier installer).
;
; Two files are read:
;   shortcuts.ini next to this script                 the default list (part of win-macnifier)
;   %APPDATA%\win-macnifier\shortcuts.ini             the user's own file (never part of win-macnifier):
;       [enabled]  one line per shortcut id, 1 = on, 0 = off
;       [any-id]   a section with the same fields as the default list adds a personal shortcut, or, when the
;                  id matches a default one, changes that shortcut's fields
; The script reloads by itself when the user's file changes.
;
; Fields of a shortcut section:
;   hotkey   AutoHotkey v2 hotkey (# Win, ! Alt, + Shift, ^ Ctrl, $ keyboard hook, * any modifiers)
;   action   send | text | key-remap | none (the keys do nothing) | clipboard-history | minimize | alttab
;   send     keys to send (action=send), or the target key name (action=key-remap)
;   text     text to type (action=text)
;   app      optional program name, e.g. chrome.exe: the shortcut only works while that program is active
;   enabled  1 or 0
;
; Command line (used by tests): --check        load every shortcut, print problems, exit with 0 or 1
;                               --user-file F  read the user's file from F instead

#Requires AutoHotkey v2.0
#SingleInstance Force
#UseHook true
Persistent
SendMode "Input"
; Masks lone Win/Alt releases so sending keys while Win or Alt is held does not open Start or the menu bar.
A_MenuMaskKey := "vkE8"

global DefaultsFile := A_ScriptDir "\shortcuts.ini"
global UserDir := A_AppData "\win-macnifier"
global UserFile := UserDir "\shortcuts.ini"
global CheckMode := false
global UserFileTime := ""
global Missing := "<<missing>>"
; Modifier keys the script watches so that none is left logically held down (see ReleaseStuckModifiers).
global Modifiers := ["LWin", "RWin", "LCtrl", "RCtrl", "LAlt", "RAlt", "LShift", "RShift"]
; Target keys a key-remap shortcut is holding down right now, with the source key that holds each one.
global RemapHeld := Map()

ParseArgs()
if CheckMode {
    ; No error dialogs in check mode: print the error and exit, so a test never waits for a click.
    OnError(CheckModeError)
    problems := LoadShortcuts()
    FileAppend(problems = "" ? "OK: all shortcuts loaded`n" : "Problems:`n" problems, "*")
    ExitApp(problems = "" ? 0 : 1)
}

SetupTray()
problems := LoadShortcuts()
if problems != ""
    TrayTip("Some shortcuts could not be turned on:`n" problems, "win-macnifier", "Iconx")
UserFileTime := GetUserFileTime()
SetTimer(WatchUserFile, 2000)
WatchModifiers()
OnExit(ReleaseOnExit)

ParseArgs() {
    global CheckMode, UserFile, UserDir
    i := 1
    while i <= A_Args.Length {
        if A_Args[i] = "--check"
            CheckMode := true
        else if A_Args[i] = "--user-file" && i < A_Args.Length {
            i++
            UserFile := A_Args[i]
            SplitPath(UserFile, , &UserDir)
        }
        i++
    }
}

CheckModeError(err, *) {
    FileAppend("Error: " err.Message "`n", "*")
    ExitApp(2)
}

SetupTray() {
    ; Dark menus, like the other win-macnifier windows. uxtheme ordinals 135 (SetPreferredAppMode, 2 = dark)
    ; and 136 (FlushMenuThemes) exist since Windows 10 1903; without them the menu simply stays light.
    try {
        uxtheme := DllCall("LoadLibrary", "Str", "uxtheme.dll", "Ptr")
        DllCall(DllCall("GetProcAddress", "Ptr", uxtheme, "Ptr", 135, "Ptr"), "Int", 2)
        DllCall(DllCall("GetProcAddress", "Ptr", uxtheme, "Ptr", 136, "Ptr"))
    }
    icon := A_ScriptDir "\..\assets\icon.ico"
    if FileExist(icon)
        TraySetIcon(icon)
    A_IconTip := "win-macnifier shortcuts"
    tray := A_TrayMenu
    tray.Delete()
    tray.Add("win-macnifier shortcuts", (*) => 0)
    tray.Disable("win-macnifier shortcuts")
    tray.Add()
    tray.Add("Pause shortcuts", TogglePause)
    tray.Add("Edit my shortcuts", OpenUserFile)
    tray.Add("Reload", (*) => Reload())
    tray.Add()
    tray.Add("Quit", (*) => ExitApp())
}

TogglePause(itemName, *) {
    Suspend(-1)
    if A_IsSuspended
        A_TrayMenu.Check(itemName)
    else
        A_TrayMenu.Uncheck(itemName)
}

OpenUserFile(*) {
    if !DirExist(UserDir)
        DirCreate(UserDir)
    if !FileExist(UserFile)
        FileAppend("; win-macnifier: your own shortcut choices. See " DefaultsFile " for the fields.`r`n"
            . "; [enabled] turns shortcuts on (1) or off (0) by id.`r`n[enabled]`r`n", UserFile, "UTF-16")
    Run('notepad.exe "' UserFile '"')
}

GetUserFileTime() {
    return FileExist(UserFile) ? FileGetTime(UserFile, "M") : ""
}

WatchUserFile() {
    if GetUserFileTime() != UserFileTime
        Reload()
}

SectionNames(file) {
    names := []
    if !FileExist(file)
        return names
    for name in StrSplit(IniRead(file), "`n", "`r")
        if name != ""
            names.Push(name)
    return names
}

; A field of a shortcut: the user's file wins over the default list.
Field(id, key, fallback := "") {
    if FileExist(UserFile) {
        v := IniRead(UserFile, id, key, Missing)
        if v != Missing
            return v
    }
    v := IniRead(DefaultsFile, id, key, Missing)
    return v != Missing ? v : fallback
}

IsEnabled(id) {
    if FileExist(UserFile) {
        v := IniRead(UserFile, "enabled", id, Missing)
        if v != Missing
            return v = "1"
    }
    return Field(id, "enabled", "1") = "1"
}

; Loads every shortcut and returns a text listing the ones that failed (empty when all loaded).
LoadShortcuts() {
    problems := ""
    seen := Map()
    ids := []
    for id in SectionNames(DefaultsFile)
        if !seen.Has(id)
            seen[id] := true, ids.Push(id)
    for id in SectionNames(UserFile)
        if id != "enabled" && !seen.Has(id)
            seen[id] := true, ids.Push(id)

    for id in ids {
        keys := Field(id, "hotkey")
        if keys = "" || !IsEnabled(id)
            continue
        action := Field(id, "action", "send")
        app := Field(id, "app")
        try {
            if app != ""
                HotIfWinActive("ahk_exe " app)
            if action = "key-remap" {
                target := Field(id, "send")
                if target = ""
                    throw ValueError("no target key")
                Hotkey(keys, MakeKeyDown(target, HotkeyKeyName(keys)), "On")
                Hotkey(keys " up", MakeKeyUp(target), "On")
            } else {
                Hotkey(keys, MakeAction(action, Field(id, "send"), Field(id, "text")), "On")
            }
        } catch as err {
            problems .= id " (" err.Message ")`n"
        }
        HotIfWinActive()
    }
    return problems
}

; Each call returns a new function, so every hotkey keeps its own keys to send.
MakeAction(action, keysToSend, text) {
    switch action {
        case "send":
            if keysToSend = ""
                throw ValueError("nothing to send")
            return (*) => SendShortcut(keysToSend)
        case "text":
            return (*) => SendShortcutText(text)
        case "none":
            return (*) => 0
        case "clipboard-history":
            return OpenClipboardHistory
        case "minimize":
            return (*) => WinMinimize("A")
        case "alttab":
            return "AltTab"
        default:
            throw ValueError("unknown action: " action)
    }
}

SendShortcut(keys) {
    MaskAlt()
    Send(keys)
}

SendShortcutText(text) {
    MaskAlt()
    SendText(text)
}

; An Alt shortcut that sends other keys (Alt+Left sends Ctrl+Left) lets go of Alt while Ctrl is down. Windows 11
; Notepad and other WinUI apps take that for a lone Alt tap: they select their menu bar and show the access-key
; letters, so the arrow never reaches the text. A key that is not a modifier, pressed while only Alt is down,
; tells them Alt is being used as a modifier. vkE8 is unassigned (it is also the menu mask key set at the top).
MaskAlt() {
    if GetKeyState("Alt")
        Send("{Blind}{vkE8}")
}

MakeKeyDown(target, source) {
    return (*) => (RemapHeld[target] := source, Send("{Blind}{" target " down}"))
}

MakeKeyUp(target) {
    return (*) => (RemapHeld.Has(target) && RemapHeld.Delete(target), Send("{Blind}{" target " up}"))
}

; The key a hotkey is pressed with, without its modifier symbols: "*CapsLock" -> "CapsLock", "$#h" -> "h".
HotkeyKeyName(keys) {
    keys := RegExReplace(keys, "i)\s+up$")
    return StrLen(keys) > 1 ? RegExReplace(keys, "^[~*$<>^!+#]+(?=.)") : keys
}

; Stuck-key protection. A shortcut that sends other keys while Win or Alt is held lets go of that key, sends,
; and presses it again; if the real key is released in the middle of that (or its key-up never reaches the
; script, for example while another program has the focus with higher rights), Windows is left believing that
; Win, Ctrl or Alt is still held: no shortcut works, not even the Win key alone. So each time a real modifier
; key is released, and every second while one is logically down, the script lets go of every modifier that
; Windows sees as held but that is not physically held (unless a key-remap shortcut holds it on purpose).
WatchModifiers() {
    for key in Modifiers
        Hotkey("~*" key " up", (*) => SetTimer(ReleaseStuckModifiers, -150), "On")
    SetTimer(CheckStuckModifiers, 1000)
}

; The timer only acts on a key found stuck on two checks in a row, so it never races a shortcut that is sending.
CheckStuckModifiers() {
    static seen := Map()
    stuck := Map()
    for key in StuckModifiers()
        stuck[key] := true
    for key in stuck
        if seen.Has(key) {
            ReleaseStuckModifiers()
            break
        }
    seen := stuck
}

; Modifiers that Windows sees as held but that nobody is physically holding and no key-remap holds on purpose.
StuckModifiers() {
    list := []
    winHeld := GetKeyState("LWin", "P") || GetKeyState("RWin", "P")
    for key in Modifiers {
        if GetKeyState(key, "P") || RemapHeld.Has(key)
            continue
        ; The Win+Tab app switcher holds Alt down on purpose while Win is held.
        if winHeld && InStr(key, "Alt")
            continue
        if GetKeyState(key) || DllCall("GetAsyncKeyState", "Int", GetKeyVK(key), "Short") < 0
            list.Push(key)
    }
    return list
}

ReleaseStuckModifiers() {
    ; A key-remap whose source key is no longer held lets go of its target.
    for target, source in RemapHeld.Clone()
        if !GetKeyState(source, "P") {
            RemapHeld.Delete(target)
            Send("{Blind}{" target " up}")
        }
    ; vkE8 first, so letting go of Win or Alt does not open Start or a menu bar.
    for key in StuckModifiers()
        Send("{Blind}{vkE8}{" key " up}")
}

ReleaseOnExit(*) {
    for target in RemapHeld.Clone()
        Send("{Blind}{" target " up}")
    for key in Modifiers
        if !GetKeyState(key, "P") && (GetKeyState(key) || DllCall("GetAsyncKeyState", "Int", GetKeyVK(key), "Short") < 0)
            Send("{Blind}{vkE8}{" key " up}")
}

; Win+Shift+V: wait for Shift to be released, then send a real Win+V, which opens the Windows clipboard history.
; Keys sent by this script do not trigger its own hotkeys, so this does not loop into the Win+V paste shortcut.
OpenClipboardHistory(*) {
    KeyWait("Shift")
    Send("#v")
}
