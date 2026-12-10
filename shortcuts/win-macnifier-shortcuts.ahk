; win-macnifier shortcuts: the Win key works like the Mac Cmd key and Alt like Option.
; Original work, MIT license. Requires AutoHotkey v2 (installed by the win-macnifier installer).
;
; The shortcut list is shortcuts.ini next to this script. A user's on/off choices live in
; %APPDATA%\win-macnifier\shortcuts.ini, section [enabled], one line per shortcut id (1 = on, 0 = off).
; The script reloads by itself when that file changes.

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
global UserFileTime := ""

SetupTray()
LoadShortcuts()
UserFileTime := GetUserFileTime()
SetTimer(WatchUserFile, 2000)

SetupTray() {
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
    tray.Add("Edit my choices", OpenUserFile)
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
        FileAppend("; 1 = on, 0 = off. Ids are the section names in " DefaultsFile "`r`n[enabled]`r`n", UserFile)
    Run('notepad.exe "' UserFile '"')
}

GetUserFileTime() {
    return FileExist(UserFile) ? FileGetTime(UserFile, "M") : ""
}

WatchUserFile() {
    global UserFileTime
    if GetUserFileTime() != UserFileTime
        Reload()
}

LoadShortcuts() {
    failed := ""
    sections := IniRead(DefaultsFile)
    for id in StrSplit(sections, "`n", "`r") {
        if id = ""
            continue
        keys := IniRead(DefaultsFile, id, "hotkey", "")
        if keys = ""
            continue
        enabled := IniRead(DefaultsFile, id, "enabled", "1")
        if FileExist(UserFile)
            enabled := IniRead(UserFile, "enabled", id, enabled)
        if enabled != "1"
            continue
        action := IniRead(DefaultsFile, id, "action", "send")
        keysToSend := IniRead(DefaultsFile, id, "send", "")
        try {
            Hotkey(keys, MakeAction(action, keysToSend), "On")
        } catch as err {
            failed .= id " (" err.Message ")`n"
        }
    }
    if failed != ""
        TrayTip("Some shortcuts could not be turned on:`n" failed, "win-macnifier", "Iconx")
}

; Each call returns a new function, so every hotkey keeps its own keys to send.
MakeAction(action, keysToSend) {
    switch action {
        case "send":
            return (*) => Send(keysToSend)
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

; Win+Shift+V: wait for Shift to be released, then send a real Win+V, which opens the Windows clipboard history.
; Keys sent by this script do not trigger its own hotkeys, so this does not loop into the Win+V paste shortcut.
OpenClipboardHistory(*) {
    KeyWait("Shift")
    Send("#v")
}
