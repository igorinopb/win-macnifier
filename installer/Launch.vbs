' Starts the installer window without ever showing a console window (window style 0 = hidden from the start).
Set shell = CreateObject("WScript.Shell")
here = CreateObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName)
cmd = "powershell.exe -NoProfile -STA -NoLogo -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & here & "\Setup.ps1"""
For Each a In WScript.Arguments
  cmd = cmd & " " & a
Next
shell.Run cmd, 0, False
