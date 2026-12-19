' Start-FinancialGUI.vbs - launcher tanpa jendela console utk Jendela Finansial (mode viewer mandiri)
Dim sh, dirRepo
dirRepo = CreateObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName)
Set sh = CreateObject("WScript.Shell")
sh.Run "powershell -NoProfile -ExecutionPolicy Bypass -File """ & dirRepo & "\Core\FinancialGUI.ps1""", 0, False
