# Shared helpers for driving Roblox Studio from an agent session. Dot-source only; defines functions, runs nothing.
# Windows PowerShell 5.1: no ternary, no ??, no && chaining. No Set-StrictMode here (it would leak into the caller).

# Repo root is always two levels above this file; never a user-supplied path.
$script:StudioRepoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

# Set by Get-PlaceLockOwner when it deletes a lock whose PID is dead.
$script:StaleLockRemoved = $false

# Logs go to stderr so stdout stays a single JSON line for callers.
function Write-StudioLog {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Message,
        [ValidateSet('INFO', 'WARN', 'STOP', 'OK')][string]$Level = 'INFO'
    )
    $line = "[{0}] [{1}] {2}" -f (Get-Date).ToString('HH:mm:ss'), $Level, $Message
    [Console]::Error.WriteLine($line)
}

# Resolves a repo-relative path (or passes an absolute one through).
function Resolve-RepoPath {
    param([Parameter(Mandatory)][string]$Path)
    if ([System.IO.Path]::IsPathRooted($Path)) { return [System.IO.Path]::GetFullPath($Path) }
    return [System.IO.Path]::GetFullPath((Join-Path $script:StudioRepoRoot $Path))
}

# Rokit first: a leftover ~/.aftman/bin/rojo.exe earlier on PATH fails on a missing aftman.toml.
function Resolve-RojoExe {
    $rokit = Join-Path $env:USERPROFILE '.rokit\bin\rojo.exe'
    if (Test-Path -LiteralPath $rokit) { return $rokit }
    $cmd = Get-Command rojo -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and ($cmd.Source -notlike '*.aftman*')) { return $cmd.Source }
    throw "rojo not found. Expected $rokit; run 'rokit install' in the repo root."
}

# The Versions\version-<hash> folder changes on every Studio update, so the newest exe wins.
function Resolve-StudioExe {
    $glob = Join-Path $env:LOCALAPPDATA 'Roblox\Versions\*\RobloxStudioBeta.exe'
    $candidates = Get-ChildItem -Path $glob -ErrorAction SilentlyContinue
    if (-not $candidates) { throw 'RobloxStudioBeta.exe not found under %LOCALAPPDATA%\Roblox\Versions.' }
    return ($candidates | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
}

# Returns the lock PID only if it is a live RobloxStudioBeta; otherwise deletes the stale lock and returns $null.
function Get-PlaceLockOwner {
    param([Parameter(Mandatory)][string]$PlacePath)

    $lockPath = "$PlacePath.lock"
    if (-not (Test-Path -LiteralPath $lockPath)) { return $null }

    $owner = 0
    try {
        $first = Get-Content -LiteralPath $lockPath -TotalCount 1 -ErrorAction Stop
        if ($first) { $owner = [int]($first.ToString().Trim()) }
    } catch {
        Write-StudioLog "Lock file unreadable, treating as stale: $lockPath" 'WARN'
        $owner = 0
    }

    if ($owner -gt 0) {
        $proc = Get-Process -Id $owner -ErrorAction SilentlyContinue
        if ($proc -and $proc.ProcessName -eq 'RobloxStudioBeta') { return $owner }
    }

    Write-StudioLog "Removing stale lock (owner PID $owner is gone): $lockPath" 'WARN'
    Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
    $script:StaleLockRemoved = $true
    return $null
}

function Test-PlaceOpen {
    param([Parameter(Mandatory)][string]$PlacePath)
    $owner = Get-PlaceLockOwner -PlacePath $PlacePath
    if ($owner) { return $true }
    return $false
}

# One compact JSON line; PS 5.1 ConvertTo-Json handles $null and booleans correctly.
function ConvertTo-JsonLine {
    param([Parameter(Mandatory)]$Value)
    return ($Value | ConvertTo-Json -Compress -Depth 5)
}

# Caches place state in build/.place-state.json (UTF-8, no BOM) for the session-start hook.
function Write-PlaceStateCache {
    param(
        [Parameter(Mandatory)][string]$PlacePath,
        [Parameter(Mandatory)]$State
    )
    $dir = Split-Path -Parent $PlacePath
    if (-not (Test-Path -LiteralPath $dir)) { return }
    $copy = [ordered]@{}
    foreach ($key in $State.Keys) { $copy[$key] = $State[$key] }
    $copy['updated'] = (Get-Date).ToUniversalTime().ToString('o')
    $json = ConvertTo-JsonLine $copy
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    try {
        [System.IO.File]::WriteAllText((Join-Path $dir '.place-state.json'), $json + "`n", $utf8)
    } catch {
        Write-StudioLog "Could not write place-state cache: $($_.Exception.Message)" 'WARN'
    }
}

# Closes only the Studio holding THIS place's lock: WM_CLOSE first, then kill that PID (the place is a build artifact).
# -NoPrompt kills it straight away: WM_CLOSE makes Studio pop its "Save and exit?" dialog over the
# user's screen (owner 2026-12-03), and the place is rebuilt from the repo anyway.
function Close-Place {
    param(
        [Parameter(Mandatory)][string]$PlacePath,
        [int]$GraceSeconds = 5,
        [int]$TimeoutSeconds = 30,
        [switch]$NoPrompt
    )

    $owner = Get-PlaceLockOwner -PlacePath $PlacePath
    if (-not $owner) { return $true }

    $proc = Get-Process -Id $owner -ErrorAction SilentlyContinue
    if (-not $proc) { return $true }

    Write-StudioLog "Closing Studio (PID $owner) holding $([System.IO.Path]::GetFileName($PlacePath))"
    $exited = $false
    if (-not $NoPrompt) {
        try {
            $null = $proc.CloseMainWindow()
            $exited = $proc.WaitForExit($GraceSeconds * 1000)
        } catch {
            $exited = $false
        }
    }

    if ($NoPrompt -and -not $exited) {
        try { Stop-Process -Id $owner -Force -ErrorAction Stop } catch { }
    } elseif (-not $exited) {
        Write-StudioLog 'Graceful close refused (unsaved-changes prompt); forcing.' 'WARN'
        try { Stop-Process -Id $owner -Force -ErrorAction Stop } catch { }
    }

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        if (-not (Get-Process -Id $owner -ErrorAction SilentlyContinue)) { break }
        Start-Sleep -Milliseconds 250
    }

    if (Get-Process -Id $owner -ErrorAction SilentlyContinue) {
        Write-StudioLog "Studio PID $owner would not exit." 'STOP'
        return $false
    }

    # A forced kill leaves the lock behind; this call removes it.
    $null = Get-PlaceLockOwner -PlacePath $PlacePath
    Write-StudioLog 'Studio closed; lock released.' 'OK'
    return $true
}

# rojo build into the place; refuses if the place is open and verifies the output was actually rewritten.
function Invoke-RojoBuild {
    param(
        [string]$ProjectFile = 'default.project.json',
        [string]$OutFile = 'RockPaperScissors.rbxl'
    )

    $project = Resolve-RepoPath $ProjectFile
    $place = Resolve-RepoPath $OutFile
    if (-not (Test-Path -LiteralPath $project)) { throw "Project file not found: $project" }
    if (Test-PlaceOpen -PlacePath $place) { throw "Refusing to build: $OutFile is open in Studio. Close it first." }

    $rojo = Resolve-RojoExe
    $outDir = Split-Path -Parent $place
    if (-not (Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }

    $before = $null
    if (Test-Path -LiteralPath $place) { $before = (Get-Item -LiteralPath $place).LastWriteTimeUtc }

    Write-StudioLog "Building $ProjectFile -> $OutFile"
    # EAP Continue so PS 5.1 does not turn rojo's stderr into a terminating NativeCommandError.
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $output = & $rojo build $project -o $place 2>&1 | ForEach-Object { "$_" }
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    foreach ($line in $output) { if ($line) { Write-StudioLog "rojo: $line" } }
    if ($code -ne 0) { throw "rojo build failed (exit $code): $(($output | Select-Object -Last 3) -join ' | ')" }

    # rojo can exit 0 having written nothing (e.g. a locked file), so prove the artifact moved.
    if (-not (Test-Path -LiteralPath $place)) { throw "rojo reported success but $OutFile does not exist." }
    $after = (Get-Item -LiteralPath $place).LastWriteTimeUtc
    if ($before -and ($after -le $before)) { throw "rojo reported success but $OutFile was not rewritten." }

    $kb = [math]::Round((Get-Item -LiteralPath $place).Length / 1KB)
    Write-StudioLog "Built $OutFile ($kb KB)" 'OK'
    return $place
}

# Deletes this place's stale Auto-Recovery files so Studio never raises the recovery dialog on launch.
function Remove-PlaceAutoRecovery {
    param([Parameter(Mandatory)][string]$PlacePath)
    $autoSaveDir = Join-Path $env:LOCALAPPDATA 'Roblox\RobloxStudio\AutoSaves'
    $base = [System.IO.Path]::GetFileNameWithoutExtension($PlacePath)
    $files = Get-ChildItem -LiteralPath $autoSaveDir -Filter "${base}_AutoRecovery_*.rbxl*" -File -ErrorAction SilentlyContinue
    $removed = 0
    foreach ($file in $files) {
        try {
            Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
            $removed++
        } catch {
            Write-StudioLog "Could not delete $($file.Name): $($_.Exception.Message)" 'WARN'
        }
    }
    if ($removed -gt 0) { Write-StudioLog "Deleted $removed stale Auto-Recovery file(s) for $base." }
    return $removed
}

# Win32 bits for keeping Studio out of the user's way while it loads
function Initialize-WindowApi {
    if ('VW.Win' -as [type]) { return }
    Add-Type -Namespace VW -Name Win -MemberDefinition @'
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr h, int cmd);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
public delegate bool EnumProc(IntPtr h, IntPtr l);
[DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
public static System.Collections.Generic.List<IntPtr> WindowsOf(System.Collections.Generic.HashSet<uint> pids) {
    var list = new System.Collections.Generic.List<IntPtr>();
    EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p); if (pids.Contains(p) && IsWindowVisible(h)) list.Add(h); return true; }, IntPtr.Zero);
    return list;
}
'@
}

# For $Seconds after a background launch: any Studio window (the Roblox loading screen, the
# editor, dialogs) that shows up un-minimized is minimized at once without taking focus, and if
# Studio grabbed the foreground, focus goes back to the window the user was in (owner 2026-12-03:
# "nothing pops up in front of my screen").
function Keep-StudioInBackground {
    param([IntPtr]$UserWindow, [int]$Seconds = 35)
    Initialize-WindowApi
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        $pids = New-Object 'System.Collections.Generic.HashSet[uint32]'
        foreach ($p in (Get-Process -Name 'RobloxStudioBeta', 'RobloxStudioLauncherBeta', 'RobloxStudioInstaller' -ErrorAction SilentlyContinue)) {
            $null = $pids.Add([uint32]$p.Id)
        }
        if ($pids.Count -gt 0) {
            $stole = $false
            foreach ($h in [VW.Win]::WindowsOf($pids)) {
                if (-not [VW.Win]::IsIconic($h)) { $null = [VW.Win]::ShowWindowAsync($h, 7) } # SW_SHOWMINNOACTIVE
            }
            $fg = [VW.Win]::GetForegroundWindow()
            $fgPid = [uint32]0
            $null = [VW.Win]::GetWindowThreadProcessId($fg, [ref]$fgPid)
            if ($pids.Contains($fgPid)) { $stole = $true }
            if ($stole -and $UserWindow -ne [IntPtr]::Zero) { $null = [VW.Win]::SetForegroundWindow($UserWindow) }
        }
        Start-Sleep -Milliseconds 100
    }
}

# Launches Studio by exe path (never Start-Process the .rbxlx: the file-picker dialog hangs) and waits for the lock.
function Start-Place {
    param(
        [Parameter(Mandatory)][string]$PlacePath,
        [int]$TimeoutSeconds = 180,
        # Launch minimized so Studio doesn't pop up over whatever the user is doing
        [switch]$Background
    )

    $existing = Get-PlaceLockOwner -PlacePath $PlacePath
    if ($existing) {
        Write-StudioLog "Place already open (PID $existing)." 'OK'
        return $existing
    }

    $null = Remove-PlaceAutoRecovery -PlacePath $PlacePath
    $exe = Resolve-StudioExe
    $leaf = [System.IO.Path]::GetFileName($PlacePath)
    Write-StudioLog "Launching Studio on $leaf"
    $style = if ($Background) { 'Minimized' } else { 'Normal' }
    $userWindow = [IntPtr]::Zero
    if ($Background) {
        Initialize-WindowApi
        $userWindow = [VW.Win]::GetForegroundWindow()
    }
    Start-Process -FilePath $exe -WindowStyle $style -ArgumentList @('-task', 'EditFile', '-localPlaceFile', "`"$PlacePath`"")
    if ($Background) {
        # the loading screen ignores "minimized"; keep everything down until Studio has loaded
        Keep-StudioInBackground -UserWindow $userWindow -Seconds 35
    }

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 2
        $owner = Get-PlaceLockOwner -PlacePath $PlacePath
        if ($owner) {
            Write-StudioLog "Place open (PID $owner)." 'OK'
            return $owner
        }
    }
    throw "Studio did not open $leaf within $TimeoutSeconds seconds."
}

# Fallback only: if other places' recovery files remain, send Tab+Enter (Ignore) to the recovery dialog.
function Dismiss-AutoRecoveryPopup {
    param(
        [Parameter(Mandatory)][int]$StudioPid,
        [int]$TimeoutSeconds = 12
    )

    $autoSaveDir = Join-Path $env:LOCALAPPDATA 'Roblox\RobloxStudio\AutoSaves'
    $recoveryFiles = Get-ChildItem -LiteralPath $autoSaveDir -Filter '*_AutoRecovery_*.rbxl*' -File -ErrorAction SilentlyContinue
    if (-not $recoveryFiles) { return $false }

    Add-Type -AssemblyName System.Windows.Forms
    $windowShell = New-Object -ComObject WScript.Shell

    # The lock is taken before the deferred startup dialogs mount; keys sent earlier land in the editor.
    Start-Sleep -Seconds 4

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        if (-not (Get-Process -Id $StudioPid -ErrorAction SilentlyContinue)) { return $false }
        try {
            if ($windowShell.AppActivate($StudioPid)) {
                Start-Sleep -Milliseconds 250
                [System.Windows.Forms.SendKeys]::SendWait('{TAB}{ENTER}')
                Write-StudioLog 'Auto-Recovery prompt dismissed with Ignore.' 'OK'
                return $true
            }
        } catch { }
        Start-Sleep -Milliseconds 500
    }

    Write-StudioLog 'Auto-Recovery files exist, but the Ignore prompt was not reachable.' 'WARN'
    return $false
}
