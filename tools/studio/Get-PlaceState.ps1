# Is the dev place open? Stale-lock safe (checks the PID inside the lock). Prints {open,pid,staleLockRemoved} and always exits 0.
# Also caches the result in build/.place-state.json for the session-start hook. Exit 0 always: skill injections abort on non-zero.

[CmdletBinding()]
param(
    [string]$Place = 'RockPaperScissors.rbxl'
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$state = [ordered]@{ open = $false; pid = $null; staleLockRemoved = $false }

try {
    . (Join-Path $PSScriptRoot 'Studio-Common.ps1')
    $placePath = Resolve-RepoPath $Place
    $owner = Get-PlaceLockOwner -PlacePath $placePath
    if ($owner) {
        $state.open = $true
        $state.pid = [int]$owner
    }
    $state.staleLockRemoved = [bool]$script:StaleLockRemoved
    Write-PlaceStateCache -PlacePath $placePath -State $state
} catch {
    $state['error'] = $_.Exception.Message
}

[Console]::Out.WriteLine(($state | ConvertTo-Json -Compress))
exit 0
