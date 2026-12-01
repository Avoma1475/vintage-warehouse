# Maximize Roblox Studio and bring it to the foreground: the 3D viewport renders into screen_capture only then.
# Prints True when Studio ended up as the foreground window. Always exits 0.
$ErrorActionPreference = 'SilentlyContinue'
Add-Type -Name W -Namespace StudioFocus -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr h, int c);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h);
[DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow();
'@
$p = Get-Process RobloxStudioBeta | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
if (-not $p) { 'False'; exit 0 }
[StudioFocus.W]::ShowWindow($p.MainWindowHandle, 3) | Out-Null
# SetForegroundWindow alone is refused for a background caller; AppActivate gets past the foreground lock.
(New-Object -ComObject WScript.Shell).AppActivate($p.Id) | Out-Null
[StudioFocus.W]::SetForegroundWindow($p.MainWindowHandle) | Out-Null
Start-Sleep -Milliseconds 150
[string]([StudioFocus.W]::GetForegroundWindow() -eq $p.MainWindowHandle)
exit 0
