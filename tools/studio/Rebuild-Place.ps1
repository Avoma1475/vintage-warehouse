# Close the dev place, rojo build it, reopen it. Prints exactly one JSON line on stdout; logs go to stderr.
# The place is a gitignored build artifact: a dirty Studio is killed without saving. Save hand-built work to .rbxm first.
# Usage: .\tools\studio\Rebuild-Place.ps1 [-BuildOnly] [-NoLaunch] [-SkipBuild] [-Project default.project.json] [-Place 'RockPaperScissors.rbxl']

[CmdletBinding()]
param(
    [string]$Project = 'default.project.json',
    [string]$Place = 'RockPaperScissors.rbxl',
    [switch]$BuildOnly,
    [switch]$NoLaunch,
    [switch]$SkipBuild,
    [int]$GraceSeconds = 5,
    [int]$LaunchTimeoutSeconds = 180
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'Studio-Common.ps1')

$started = [System.Diagnostics.Stopwatch]::StartNew()
$result = [ordered]@{ ok = $false; closedPid = $null; openedPid = $null; buildMs = $null; totalMs = $null }
$placePath = $null

try {
    $placePath = Resolve-RepoPath $Place

    # -BuildOnly never touches Studio; Invoke-RojoBuild still refuses if the place is open.
    if (-not $BuildOnly) {
        $owner = Get-PlaceLockOwner -PlacePath $placePath
        if ($owner) {
            if (-not (Close-Place -PlacePath $placePath -GraceSeconds $GraceSeconds)) {
                throw "Could not close Studio PID $owner; refusing to build over a live lock."
            }
            $result.closedPid = [int]$owner
        }
    }

    if (-not $SkipBuild) {
        $buildTimer = [System.Diagnostics.Stopwatch]::StartNew()
        $null = Invoke-RojoBuild -ProjectFile $Project -OutFile $Place
        $result.buildMs = [int]$buildTimer.ElapsedMilliseconds
    }

    if (-not ($BuildOnly -or $NoLaunch)) {
        $studioPid = Start-Place -PlacePath $placePath -TimeoutSeconds $LaunchTimeoutSeconds
        $null = Dismiss-AutoRecoveryPopup -StudioPid $studioPid
        $result.openedPid = [int]$studioPid
    }

    $result.ok = $true
} catch {
    $result = [ordered]@{ ok = $false; error = $_.Exception.Message }
}

$elapsedMs = [int]$started.ElapsedMilliseconds
if ($result.ok) { $result.totalMs = $elapsedMs }

if ($placePath) {
    $script:StaleLockRemoved = $false
    $owner = $null
    try { $owner = Get-PlaceLockOwner -PlacePath $placePath } catch { }
    $open = $false
    if ($owner) { $open = $true }
    Write-PlaceStateCache -PlacePath $placePath -State ([ordered]@{ open = $open; pid = $owner; staleLockRemoved = $false })
}

[Console]::Out.WriteLine((ConvertTo-JsonLine $result))
if ($result.ok) { exit 0 }
exit 1
