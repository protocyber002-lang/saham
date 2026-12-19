' Start-LedgerGUI.vbs - launcher tanpa jendela console utk Buku Besar (LedgerGUI)
Dim sh, dirRepo
dirRepo = CreateObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName)
Set sh = CreateObject("WScript.Shell")
sh.Run "powershell -NoProfile -ExecutionPolicy Bypass -File """ & dirRepo & "\Core\LedgerGUI.ps1""", 0, False
