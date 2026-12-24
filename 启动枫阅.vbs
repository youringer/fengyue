Set WshShell = CreateObject("WScript.Shell")
' fanqie-lite-api backend
WshShell.CurrentDirectory = "E:\fengyue"
WshShell.Run """E:\fengyue\lite-api\target\release\fqapi-server.exe"" --token fengyue2026 --data-dir E:\fengyue\data --listen 127.0.0.1:18921", 0, False
WScript.Sleep 3000
' fengyue web frontend
WshShell.Run """C:\Users\admin\AppData\Local\Programs\Python\Python313\python.exe"" site_v5.py", 0, False
' watchdog: restart backend if it dies
WshShell.Run """C:\Users\admin\AppData\Local\Programs\Python\Python313\python.exe"" watchdog.py", 0, False
