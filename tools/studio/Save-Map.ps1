# Write Workspace.Map from the saved place file into map/ (so the map is shared through git).
# Only the map is synced back: map.project.json covers Workspace.Map and nothing else, because a
# full syncback would overwrite src/ with Studio's copies of the scripts.
# Save the place in Studio first (Ctrl+S, or the MCP save_place tool), then run:
#   .\tools\studio\Save-Map.ps1 [-Place 'RockPaperScissors.rbxl']

[CmdletBinding()]
param([string]$Place = 'RockPaperScissors.rbxl')

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$projectPath = Join-Path $repo 'map.project.json'

# Syncback rewrites the project file it is given, so start from (and restore) a clean copy.
$clean = @'
{
  "name": "RockPaperScissorsMap",
  "tree": {
    "$className": "DataModel",
    "Workspace": {
      "$className": "Workspace",
      "$ignoreUnknownInstances": true,
      "Map": { "$path": "map" }
    }
  }
}
'@
$utf8 = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText($projectPath, $clean, $utf8)

Push-Location $repo
try {
    $placePath = Join-Path $repo $Place
    if (-not (Test-Path $placePath)) { throw "Place file not found: $placePath" }
    # rojo logs warnings on stderr; don't let PowerShell treat them as errors, check the exit code instead
    $ErrorActionPreference = 'Continue'
    & rojo syncback -y --input $placePath map.project.json 2>&1 |
        ForEach-Object { "$_" } |
        Where-Object { $_ -notmatch 'WARN|duplicate name|It will instead|^\s+\S+(, \S+)*\.$|NativeCommandError|CategoryInfo|At .*Save-Map|^\s*\+' } |
        ForEach-Object { Write-Host $_ }
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($code -ne 0) { throw "rojo syncback failed ($code)" }
} finally {
    [IO.File]::WriteAllText($projectPath, $clean, $utf8)
    Pop-Location
}
Write-Host "[OK] map/ updated from $Place"
