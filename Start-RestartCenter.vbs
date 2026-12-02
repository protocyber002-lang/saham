' Start-RestartCenter.vbs - buka Restart Center tanpa jendela console
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
dirRepo = fso.GetParentFolderName(WScript.ScriptFullName)
sh.Run "powershell -NoProfile -ExecutionPolicy Bypass -File """ & dirRepo & "\Core\ReloadGUI.ps1""", 0, False
