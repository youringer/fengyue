' 枫阅后端守护：每 30 秒检查 18921，挂了就拉起
Set WshShell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
Do
    ok = False
    On Error Resume Next
    Set http = CreateObject("Microsoft.XMLHTTP")
    http.Open "GET", "http://127.0.0.1:18921/healthz", False
    http.Send
    If http.Status = 200 Then ok = True
    On Error GoTo 0
    If Not ok Then
        WshShell.CurrentDirectory = "E:\fengyue"
        WshShell.Run """E:\fengyue\lite-api\target\release\fqapi-server.exe"" --token fengyue2026 --data-dir E:\fengyue\data --listen 127.0.0.1:18921", 0, False
    End If
    WScript.Sleep 30000
Loop
